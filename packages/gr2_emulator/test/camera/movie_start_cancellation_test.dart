import 'dart:async';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:gr2_emulator/src/camera/camera.dart';
import 'package:gr2_emulator/src/camera/capture.dart';
import 'package:gr2_emulator/src/camera/card.dart';
import 'package:gr2_emulator/src/camera/options.dart';
import 'package:gr2_emulator/src/camera/property.dart';
import 'package:test/test.dart';

// Test-only bytes; these tests exercise capture scheduling, not media encoding.
class _Recorder implements CaptureRecorder {
  final jobs = <CaptureJob>[];

  @override
  DcfMetadata metadata(CaptureJob job) {
    jobs.add(job);
    return const DcfMetadata();
  }

  @override
  DcfByteSource file(CaptureJob job, DcfFileKind kind, DcfMetadata metadata) =>
      MemoryByteSource(Uint8List.fromList([kind.bit, 42]));
}

const int _claimBytes = 3 * 1024 * 1024;
const _startDelay = Duration(seconds: 2);

Gr2Camera _camera(
  FakeAsync async,
  _Recorder recorder, {
  required bool movieScreenIsMovieMode,
}) {
  final camera = Gr2Camera(
    recorder: recorder,
    clock: async.getClock(DateTime(2020)).now,
    elapsedClock: () => async.elapsed,
    options: CameraOptions(
      shutterLag: _startDelay,
      movieScreenIsMovieMode: movieScreenIsMovieMode,
    ),
  );
  async.elapse(const Duration(seconds: 1));
  expect(camera.storages.databaseReady, isTrue);
  return camera;
}

void _startWaiting(Gr2Camera camera, FakeAsync async) {
  camera.setModeDial(ShootingMode.movie);
  expect(camera.capture.shootStart(afOn: false).accepted, isTrue);
  async.elapse(const Duration(milliseconds: 500));
  expect(camera.capture.recording, isFalse);
  expect(camera.storages.active.reservedBytes, _claimBytes);
  expect(camera.storages.database.latestFileId, 0);
}

void _showPlayback(Gr2Camera camera) {
  // Playback is offered only from the shooting screen. Under the
  // alternate movie-screen policy, turn the dial away to reach it.
  if (camera.inMovie) camera.setModeDial(ShootingMode.p);
  camera.power.showPlayback();
  camera.setModeDial(ShootingMode.movie);
}

void _expectNoMovie(Gr2Camera camera, _Recorder recorder) {
  expect(camera.capture.recording, isFalse);
  expect(camera.storages.database.latestFileId, 0);
  expect(camera.storages.database.count, 0);
  expect(camera.storages.active.reservedBytes, 0);
  expect(camera.storages.active.usedBytes, 0);
  expect(
    camera.storages.active.freeBytes,
    camera.storages.active.capacityBytes,
  );
  expect(recorder.jobs, isEmpty);
}

void _close(Gr2Camera camera, FakeAsync async) {
  unawaited(camera.dispose());
  async.flushMicrotasks();
  expect(async.pendingTimers, isEmpty);
}

void main() {
  // Cancellation before recording is fake-camera policy [design], not a
  // claim about all firmware JobPrepRecMovie waits (HTTP API research §8.2).
  for (final movieScreenIsMovieMode in [false, true]) {
    group(
      'movie start cancellation (movie screen $movieScreenIsMovieMode)',
      () {
        test('playback remains selected past the cancelled start deadline', () {
          fakeAsync((async) {
            final recorder = _Recorder();
            final camera = _camera(
              async,
              recorder,
              movieScreenIsMovieMode: movieScreenIsMovieMode,
            );
            camera.capture.focusLock();
            async.elapse(const Duration(milliseconds: 300));
            expect(camera.capture.focusLocked, isTrue);
            _startWaiting(camera, async);
            _showPlayback(camera);
            expect(camera.systemMode, SystemMode.playback);
            async.elapse(const Duration(seconds: 3));

            expect(camera.systemMode, SystemMode.playback);
            expect(camera.capture.busy, isFalse);
            expect(camera.capture.focusLocked, isFalse);
            _expectNoMovie(camera, recorder);
            // A later finish cannot materialize the cancelled movie either.
            expect(camera.capture.shootFinish().accepted, isTrue);
            async.elapse(const Duration(seconds: 2));
            _expectNoMovie(camera, recorder);
            _close(camera, async);
          });
        });

        test('mode away and back does not revive the pending movie', () {
          fakeAsync((async) {
            final recorder = _Recorder();
            final camera = _camera(
              async,
              recorder,
              movieScreenIsMovieMode: movieScreenIsMovieMode,
            );
            _startWaiting(camera, async);
            _showPlayback(camera);
            camera.power.showShooting();
            camera.setModeDial(ShootingMode.movie);
            final restoredMode = camera.systemMode;
            async.elapse(const Duration(seconds: 3));

            expect(camera.capture.recording, isFalse);
            expect(camera.systemMode, restoredMode);
            _expectNoMovie(camera, recorder);
            _close(camera, async);
          });
        });

        test(
          'releases its entire claim for a fresh start with its own deadline',
          () {
            fakeAsync((async) {
              final recorder = _Recorder();
              final camera = _camera(
                async,
                recorder,
                movieScreenIsMovieMode: movieScreenIsMovieMode,
              );
              final medium = camera.storages.active;
              // Only one movie's initial claim fits: an orphan would refuse
              // the new capture, even if it never fired a delayed callback.
              medium.usedBytes = medium.capacityBytes - _claimBytes;
              camera.storages.refreshRemaining();
              _startWaiting(camera, async);
              expect(medium.freeBytes, 0);
              _showPlayback(camera);
              expect(medium.reservedBytes, 0);
              expect(medium.freeBytes, _claimBytes);
              camera.power.showShooting();
              camera.setModeDial(ShootingMode.movie);
              expect(camera.capture.shootStart(afOn: false).accepted, isTrue);
              async.elapse(Duration.zero);
              expect(medium.reservedBytes, _claimBytes);

              // The old start was due now; the fresh one still has 500 ms.
              async.elapse(const Duration(milliseconds: 1500));
              expect(camera.capture.recording, isFalse);
              expect(camera.storages.database.latestFileId, 0);
              async.elapse(const Duration(milliseconds: 500));
              expect(camera.capture.recording, isTrue);
              expect(camera.systemMode, SystemMode.movie);
              expect(camera.capture.busy, isTrue);
              expect(medium.reservedBytes, _claimBytes);
              async.elapse(const Duration(seconds: 1));
              expect(camera.capture.shootFinish().accepted, isTrue);
              async.elapse(const Duration(seconds: 2));

              expect(camera.capture.recording, isFalse);
              expect(recorder.jobs, hasLength(1));
              expect(recorder.jobs.single.kinds, [DcfFileKind.movie]);
              expect(recorder.jobs.single.fileId, (100 << 16) | 1);
              expect(recorder.jobs.single.exposure, const Duration(seconds: 1));
              expect(camera.storages.database.count, 1);
              expect(medium.reservedBytes, 0);
              expect(medium.usedBytes, medium.capacityBytes);
              _close(camera, async);
            });
          },
        );

        test('shoot finish cancels the start and leaves no reservation', () {
          fakeAsync((async) {
            final recorder = _Recorder();
            final camera = _camera(
              async,
              recorder,
              movieScreenIsMovieMode: movieScreenIsMovieMode,
            );
            _startWaiting(camera, async);
            final mode = camera.systemMode;
            expect(camera.capture.shootFinish().accepted, isTrue);
            async.elapse(Duration.zero);
            _expectNoMovie(camera, recorder);
            async.elapse(const Duration(seconds: 3));
            expect(camera.systemMode, mode);
            _expectNoMovie(camera, recorder);
            _close(camera, async);
          });
        });

        for (final powerOnAgain in [false, true]) {
          test('power off cancels the start (restart $powerOnAgain)', () {
            fakeAsync((async) {
              final recorder = _Recorder();
              final camera = _camera(
                async,
                recorder,
                movieScreenIsMovieMode: movieScreenIsMovieMode,
              );
              _startWaiting(camera, async);
              final medium = camera.storages.active;
              camera.power.powerOff();
              expect(medium.reservedBytes, 0);
              if (powerOnAgain) camera.power.powerOn();
              final mode = camera.systemMode;
              async.elapse(const Duration(seconds: 3));

              expect(camera.systemMode, mode);
              _expectNoMovie(camera, recorder);
              _close(camera, async);
            });
          });
        }
      },
    );
  }

  test('cancelling a movie inherited from a countdown ends that countdown', () {
    fakeAsync((async) {
      final recorder = _Recorder();
      final camera = _camera(async, recorder, movieScreenIsMovieMode: false);
      camera.properties
        ..set(Gr2Property.selfTimer, 3)
        ..set(Gr2Property.selfIntvl, 1)
        ..set(Gr2Property.selfNumPics, 2);
      expect(camera.capture.shoot().accepted, isTrue);
      async.elapse(const Duration(milliseconds: 500));
      expect(
        camera.properties.get(Gr2Property.shootingSequence),
        ShootingSequence.selfTimer,
      );
      // The default movie-screen policy changes no system mode here:
      // the first countdown release will start a delayed movie instead.
      camera.setModeDial(ShootingMode.movie);
      async.elapse(const Duration(milliseconds: 500));
      expect(camera.capture.recording, isFalse);
      expect(camera.storages.active.reservedBytes, _claimBytes);
      camera.power.showPlayback();
      expect(
        camera.properties.get(Gr2Property.shootingSequence),
        ShootingSequence.normal,
      );
      _expectNoMovie(camera, recorder);
      camera.power.showShooting();
      async.elapse(const Duration(seconds: 5));
      expect(camera.systemMode, SystemMode.shooting);
      _expectNoMovie(camera, recorder);
      _close(camera, async);
    });
  });
}
