import 'dart:async';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:gr2_emulator/src/camera/camera.dart';
import 'package:gr2_emulator/src/camera/capture.dart';
import 'package:gr2_emulator/src/camera/card.dart';
import 'package:gr2_emulator/src/camera/change.dart';
import 'package:gr2_emulator/src/camera/options.dart';
import 'package:gr2_emulator/src/camera/property.dart';
import 'package:test/test.dart';

// Deliberately test-only bytes: production must supply generated media.
class _Recorder implements CaptureRecorder {
  new(this._elapsed);

  final Duration Function() _elapsed;
  final jobs = <CaptureJob>[];

  /// When each frame reached the store, on the fake clock.
  final stamps = <Duration>[];

  @override
  DcfMetadata metadata(CaptureJob job) {
    jobs.add(job);
    stamps.add(_elapsed());
    return const DcfMetadata();
  }

  @override
  DcfByteSource file(CaptureJob job, DcfFileKind kind, DcfMetadata metadata) =>
      MemoryByteSource(Uint8List.fromList([kind.bit, 42]));
}

/// A camera with the default 300 ms focus whose empty internal memory
/// has finished mounting, with its `camera` changes.
(Gr2Camera, _Recorder, List<(bool, bool)>) _camera(
  FakeAsync async, {
  CameraOptions options = const CameraOptions(),
  Map<Gr2Property, int> initial = const {},
}) {
  final recorder = _Recorder(() => async.elapsed);
  final camera = Gr2Camera(
    recorder: recorder,
    options: options,
    initial: initial,
    clock: async.getClock(DateTime(2020)).now,
    elapsedClock: () => async.elapsed,
  );
  async.elapse(const Duration(seconds: 1));
  expect(camera.storages.databaseReady, isTrue);
  final changes = <(bool, bool)>[];
  camera.capture.events.listen((event) {
    if (event is CameraChange) {
      changes.add((camera.capture.focused, camera.capture.focusLocked));
    }
  });
  return (camera, recorder, changes);
}

void _close(Gr2Camera camera, FakeAsync async) {
  unawaited(camera.dispose());
  async.flushMicrotasks();
  expect(async.pendingTimers, isEmpty);
}

void _expectIdle(Gr2Camera camera) {
  expect(camera.capture.busy, isFalse);
  expect(camera.capture.recording, isFalse);
  expect(
    camera.properties.get(Gr2Property.shootingSequence),
    ShootingSequence.normal,
  );
  expect(camera.storages.active.reservedBytes, 0);
}

const Map<Gr2Property, int> _bulb = {
  Gr2Property.shootingMode: ShootingMode.m,
  Gr2Property.tv: TvValue.bulb,
};

void main() {
  group('a stop sent while the start still focuses', () {
    for (final (name, initial) in [
      ('burst', {Gr2Property.contMode: ContMode.continuous}),
      (
        'interval run',
        {Gr2Property.contMode: ContMode.interval, Gr2Property.intvlShSec: 1},
      ),
      ('bulb exposure', _bulb),
    ]) {
      test('ends the $name at its first frame', () {
        fakeAsync((async) {
          final (camera, recorder, _) = _camera(async, initial: initial);
          expect(camera.capture.shootStart().accepted, isTrue);
          async.elapse(const Duration(milliseconds: 100));
          expect(camera.capture.focusLocked, isFalse);
          expect(camera.capture.shootFinish().accepted, isTrue);
          async.elapse(const Duration(seconds: 5));
          expect(recorder.jobs, hasLength(1));
          expect(camera.storages.database.count, 1);
          _expectIdle(camera);
          _close(camera, async);
        });
      });
    }

    test('as the shutter button coming up', () {
      fakeAsync((async) {
        final (camera, recorder, _) = _camera(
          async,
          initial: {Gr2Property.contMode: ContMode.continuous},
        );
        camera.capture.shutterFullPressed();
        async.elapse(const Duration(milliseconds: 100));
        camera.capture.shutterReleased();
        async.elapse(const Duration(seconds: 5));
        expect(recorder.jobs, hasLength(1));
        _expectIdle(camera);
        _close(camera, async);
      });
    });

    test('cancels a movie start queued behind a focus', () {
      fakeAsync((async) {
        final (camera, recorder, _) = _camera(async)
          ..$1.setModeDial(ShootingMode.movie);
        expect(camera.capture.focusLock().accepted, isTrue);
        expect(camera.capture.shootStart().accepted, isTrue);
        expect(camera.capture.shootFinish().accepted, isTrue);
        async.elapse(const Duration(seconds: 3));
        expect(recorder.jobs, isEmpty);
        expect(camera.storages.database.count, 0);
        _expectIdle(camera);
        _close(camera, async);
      });
    });

    test('but a quick click of the shutter still starts a movie', () {
      fakeAsync((async) {
        final (camera, _, _) = _camera(async)
          ..$1.setModeDial(ShootingMode.movie);
        camera.capture
          ..shutterHalfPressed()
          ..shutterFullPressed();
        async.elapse(const Duration(milliseconds: 100));
        camera.capture.shutterReleased();
        async.elapse(const Duration(seconds: 2));
        expect(camera.capture.recording, isTrue);
        expect(camera.capture.shootFinish().accepted, isTrue);
        async.elapse(const Duration(seconds: 3));
        expect(camera.storages.database.count, 1);
        _expectIdle(camera);
        _close(camera, async);
      });
    });
  });

  test('a stop with no release waiting is dropped', () {
    fakeAsync((async) {
      final (camera, recorder, _) = _camera(
        async,
        initial: {Gr2Property.contMode: ContMode.continuous},
      );
      expect(camera.capture.shootFinish().accepted, isTrue);
      async.elapse(const Duration(seconds: 1));
      expect(camera.capture.shootStart().accepted, isTrue);
      async.elapse(const Duration(seconds: 1));
      expect(recorder.jobs.length, greaterThan(1));
      expect(camera.capture.busy, isTrue);
      camera.capture.shootFinish();
      async.elapse(const Duration(seconds: 2));
      _expectIdle(camera);
      _close(camera, async);
    });
  });

  test('a stop sent during a still capture is kept for a held start', () {
    // research/protocol/gr2-http-api.md §8.1-§8.2: the precheck holds the
    // start through the capture and lets the stop through; the emulator
    // keeps that stop for the held start, which ends at its first frame
    // \[design\].
    fakeAsync((async) {
      final (camera, recorder, _) = _camera(async);
      expect(camera.capture.shoot().accepted, isTrue);
      var waited = 0;
      while (camera.properties.get(Gr2Property.captureStatus) != 1) {
        async.elapse(const Duration(milliseconds: 10));
        expect(waited++, lessThan(1000));
      }
      camera.properties.set(Gr2Property.contMode, ContMode.continuous);
      expect(camera.capture.shootStart().accepted, isTrue);
      expect(camera.capture.shootFinish().accepted, isTrue);
      async.elapse(const Duration(seconds: 10));
      expect(recorder.jobs, hasLength(2));
      _expectIdle(camera);
      _close(camera, async);
    });
  });

  test('a setting change during a still capture keeps the stop for a held '
      'start', () {
    // research/protocol/gr2-connection.md §2.2: the gate FUN_a00c7640
    // holds the 0x10c an effect change posts while +0x220 is set, so the
    // mode change runs after the capture with the held start, in arrival
    // order \[design\]. Posted before the start, it does not cancel the
    // stop kept for it, which ends the start at its first frame; posted
    // after it, its 0x4101 ends the start's focus, so no picture follows.
    for (final putAfterStop in [false, true]) {
      fakeAsync((async) {
        final (camera, recorder, _) = _camera(async);
        expect(camera.capture.shoot().accepted, isTrue);
        var waited = 0;
        while (camera.properties.get(Gr2Property.captureStatus) != 1) {
          async.elapse(const Duration(milliseconds: 10));
          expect(waited++, lessThan(1000));
        }
        camera.properties.set(Gr2Property.contMode, ContMode.continuous);
        expect(camera.capture.shootStart().accepted, isTrue);
        expect(camera.capture.shootFinish().accepted, isTrue);
        if (putAfterStop) async.elapse(Duration.zero);
        camera.properties.set(Gr2Property.effect, 3);
        async.elapse(const Duration(seconds: 10));
        expect(
          recorder.jobs,
          hasLength(putAfterStop ? 1 : 2),
          reason: 'putAfterStop=$putAfterStop',
        );
        _expectIdle(camera);
        _close(camera, async);
      });
    }
  });

  test('a stop during a burst or bulb ends that one only, and a start held '
      'behind it runs until the next stop', () {
    // research/protocol/gr2-http-api.md §8.2: behind a burst, interval run
    // or bulb/time exposure the stop ends the running one and the held
    // release runs until the next stop \[design\].
    for (final (name, initial) in [
      ('burst', {Gr2Property.contMode: ContMode.continuous}),
      ('bulb exposure', _bulb),
    ]) {
      fakeAsync((async) {
        final (camera, recorder, _) = _camera(async, initial: initial);
        expect(camera.capture.shootStart().accepted, isTrue);
        var waited = 0;
        while (camera.properties.get(Gr2Property.captureStatus) != 1) {
          async.elapse(const Duration(milliseconds: 10));
          expect(waited++, lessThan(1000));
        }
        expect(camera.capture.shootStart().accepted, isTrue);
        expect(camera.capture.shootFinish().accepted, isTrue);
        // Short waits: the internal memory holds only a few frames.
        async.elapse(const Duration(seconds: 1));
        expect(camera.capture.busy, isTrue, reason: name);
        final taken = recorder.jobs.length;
        async.elapse(const Duration(milliseconds: 500));
        expect(camera.capture.busy, isTrue, reason: name);
        if (name == 'burst') {
          expect(recorder.jobs.length, greaterThan(taken));
        }
        expect(camera.capture.shootFinish().accepted, isTrue);
        async.elapse(const Duration(seconds: 3));
        _expectIdle(camera);
        if (name == 'bulb exposure') expect(recorder.jobs, hasLength(2));
        _close(camera, async);
      });
    }
  });

  test('a stop handled as the still ends, before the held start replays, '
      'is kept for it', () {
    fakeAsync((async) {
      // When the still's capture ends, measured on an identical camera.
      final (probe, _, _) = _camera(async);
      final shotAt = async.elapsed;
      Duration? endsAfter;
      probe.properties.changes.listen((change) {
        if (change.id == Gr2Property.captureStatus.id &&
            change.newValue == 0 &&
            endsAfter == null) {
          endsAfter = async.elapsed - shotAt;
        }
      });
      expect(probe.capture.shoot().accepted, isTrue);
      async.elapse(const Duration(seconds: 5));
      _close(probe, async);

      final (camera, recorder, _) = _camera(async);
      // Created before the capture's own end timer, so it runs first and
      // the stop's turn comes before the replay of the held start.
      Timer(endsAfter!, () => camera.capture.shootFinish());
      expect(camera.capture.shoot().accepted, isTrue);
      var waited = 0;
      while (camera.properties.get(Gr2Property.captureStatus) != 1) {
        async.elapse(const Duration(milliseconds: 1));
        expect(waited++, lessThan(5000));
      }
      camera.properties.set(Gr2Property.contMode, ContMode.continuous);
      expect(camera.capture.shootStart().accepted, isTrue);
      async.elapse(const Duration(seconds: 10));
      expect(recorder.jobs, hasLength(2));
      _expectIdle(camera);
      _close(camera, async);
    });
  });

  test('a continuous burst stores a frame every continuous interval until '
      'the stop', () {
    fakeAsync((async) {
      final (camera, recorder, _) = _camera(
        async,
        initial: {Gr2Property.contMode: ContMode.continuous},
      );
      camera.capture.shutterFullPressed();
      async.elapse(const Duration(milliseconds: 1060));
      expect(recorder.stamps, hasLength(3));
      expect(
        [
          for (var i = 1; i < recorder.stamps.length; i++)
            recorder.stamps[i] - recorder.stamps[i - 1],
        ],
        [
          const CameraOptions().continuousInterval,
          const CameraOptions().continuousInterval,
        ],
      );
      expect(recorder.jobs.map((job) => job.fileId), [
        100 << 16 | 1,
        100 << 16 | 2,
        100 << 16 | 3,
      ]);
      camera.capture.shutterReleased();
      async.elapse(const Duration(seconds: 3));
      expect(camera.storages.database.count, 3);
      _expectIdle(camera);
      _close(camera, async);
    });
  });

  test('lens/focus/lock is refused while a movie records', () {
    fakeAsync((async) {
      final (camera, _, _) = _camera(async)..$1.setModeDial(ShootingMode.movie);
      expect(camera.capture.shootStart().accepted, isTrue);
      async.elapse(const Duration(milliseconds: 500));
      expect(camera.capture.recording, isTrue);
      expect(camera.capture.focusLock().accepted, isFalse);
      expect(camera.capture.focusLock(pos: 0x00140014).accepted, isFalse);
      camera.capture.shootFinish();
      async.elapse(const Duration(seconds: 2));
      expect(camera.capture.recording, isFalse);
      expect(camera.capture.focusLock().accepted, isTrue);
      async.elapse(const Duration(seconds: 1));
      _close(camera, async);
    });
  });

  group('a held focus lock stays while a capture runs', () {
    for (final (name, initial) in [
      ('burst', {Gr2Property.contMode: ContMode.continuous}),
      ('bulb exposure', _bulb),
    ]) {
      test('through lens/focus/unlock until the $name ends', () {
        fakeAsync((async) {
          final (camera, _, _) = _camera(async, initial: initial);
          expect(camera.capture.focusLock().accepted, isTrue);
          async.elapse(const Duration(milliseconds: 400));
          expect(camera.capture.focusLocked, isTrue);
          expect(camera.capture.shootStart(afOn: false).accepted, isTrue);
          async.elapse(const Duration(milliseconds: 600));
          expect(camera.capture.busy, isTrue);
          expect(camera.capture.focusUnlock().accepted, isTrue);
          async.elapse(const Duration(milliseconds: 600));
          expect(camera.capture.busy, isTrue);
          expect(camera.capture.focusLocked, isTrue);
          expect(camera.capture.shootFinish().accepted, isTrue);
          async.elapse(const Duration(seconds: 2));
          expect(camera.capture.focusLocked, isFalse);
          _expectIdle(camera);
          _close(camera, async);
        });
      });
    }

    test('through the shutter coming up until the burst frame being '
        'exposed ends', () {
      fakeAsync((async) {
        final (camera, _, _) = _camera(
          async,
          initial: {Gr2Property.contMode: ContMode.continuous},
        );
        camera.capture.shutterHalfPressed();
        async.elapse(const Duration(milliseconds: 400));
        expect(camera.capture.focusLocked, isTrue);
        // Lag 50 ms, then frames expose 200 ms every 250 ms: the second
        // frame is exposing from 300 to 500 ms after the full press.
        camera.capture.shutterFullPressed();
        async.elapse(const Duration(milliseconds: 350));
        camera.capture.shutterReleased();
        async.elapse(const Duration(milliseconds: 100));
        expect(camera.capture.busy, isTrue);
        expect(camera.capture.focusLocked, isTrue);
        async.elapse(const Duration(milliseconds: 100));
        expect(camera.capture.focusLocked, isFalse);
        async.elapse(const Duration(seconds: 2));
        expect(camera.storages.database.count, 2);
        _expectIdle(camera);
        _close(camera, async);
      });
    });

    test('through lens/focus/unlock while a movie records, and after it '
        'until the next unlock', () {
      fakeAsync((async) {
        final (camera, _, _) = _camera(async)
          ..$1.setModeDial(ShootingMode.movie);
        expect(camera.capture.focusLock().accepted, isTrue);
        async.elapse(const Duration(milliseconds: 400));
        expect(camera.capture.focusLocked, isTrue);
        expect(camera.capture.shootStart().accepted, isTrue);
        async.elapse(const Duration(milliseconds: 500));
        expect(camera.capture.recording, isTrue);
        expect(camera.capture.focusUnlock().accepted, isTrue);
        async.elapse(const Duration(milliseconds: 500));
        expect(camera.capture.recording, isTrue);
        expect(camera.capture.focusLocked, isTrue);
        expect(camera.capture.shootFinish().accepted, isTrue);
        async.elapse(const Duration(seconds: 2));
        expect(camera.capture.recording, isFalse);
        expect(camera.capture.focusLocked, isTrue);
        expect(camera.capture.focusUnlock().accepted, isTrue);
        async.elapse(const Duration(milliseconds: 10));
        expect(camera.capture.focusLocked, isFalse);
        expect(camera.storages.database.count, 1);
        _expectIdle(camera);
        _close(camera, async);
      });
    });

    test('through the shutter coming up while a movie waits to start and '
        'records, until it comes up after the movie ends', () {
      fakeAsync((async) {
        final (camera, _, _) = _camera(async)
          ..$1.setModeDial(ShootingMode.movie);
        camera.capture.shutterHalfPressed();
        async.elapse(const Duration(milliseconds: 400));
        expect(camera.capture.focusLocked, isTrue);
        camera.capture.shutterFullPressed();
        async.elapse(const Duration(milliseconds: 10));
        camera.capture.shutterReleased();
        async.elapse(const Duration(milliseconds: 10));
        expect(camera.capture.recording, isFalse);
        expect(camera.capture.focusLocked, isTrue);
        async.elapse(const Duration(milliseconds: 500));
        expect(camera.capture.recording, isTrue);
        expect(camera.capture.focusLocked, isTrue);
        camera.capture.shutterReleased();
        async.elapse(const Duration(milliseconds: 10));
        expect(camera.capture.recording, isTrue);
        expect(camera.capture.focusLocked, isTrue);
        camera.capture.shutterFullPressed();
        async.elapse(const Duration(milliseconds: 10));
        expect(camera.capture.recording, isFalse);
        expect(camera.capture.focusLocked, isTrue);
        camera.capture.shutterReleased();
        async.elapse(const Duration(milliseconds: 10));
        expect(camera.capture.focusLocked, isFalse);
        async.elapse(const Duration(seconds: 2));
        expect(camera.storages.database.count, 1);
        _expectIdle(camera);
        _close(camera, async);
      });
    });
  });

  group('options', () {
    test('releaseCommandFocuses decides whether af=camera focuses first', () {
      for (final focuses in [true, false]) {
        fakeAsync((async) {
          final (camera, _, changes) = _camera(
            async,
            options: CameraOptions(releaseCommandFocuses: focuses),
          );
          expect(camera.capture.shoot(afOn: false).accepted, isTrue);
          async.elapse(const Duration(seconds: 3));
          expect(camera.storages.database.count, 1);
          expect(
            changes,
            focuses ? [(true, true), (false, false)] : isEmpty,
            reason: 'releaseCommandFocuses $focuses',
          );
          _close(camera, async);
        });
      }
    });

    test('focusLockHold drops a held lock after its time; null keeps it', () {
      for (final hold in [const Duration(seconds: 2), null]) {
        fakeAsync((async) {
          final (camera, _, changes) = _camera(
            async,
            options: CameraOptions(focusLockHold: hold),
          );
          expect(camera.capture.focusLock().accepted, isTrue);
          async.elapse(const Duration(milliseconds: 2200));
          expect(camera.capture.focusLocked, isTrue);
          async.elapse(const Duration(milliseconds: 200));
          expect(camera.capture.focusLocked, hold == null, reason: '$hold');
          async.elapse(const Duration(seconds: 10));
          expect(changes, [(true, true), if (hold != null) (false, false)]);
          _close(camera, async);
        });
      }
    });

    test('releaseWhileRecordingStops decides whether shoot/start stops a '
        'recording', () {
      for (final stops in [true, false]) {
        fakeAsync((async) {
          final (camera, recorder, _) = _camera(
            async,
            options: CameraOptions(releaseWhileRecordingStops: stops),
          )..$1.setModeDial(ShootingMode.movie);
          expect(camera.capture.shootStart().accepted, isTrue);
          async.elapse(const Duration(milliseconds: 500));
          expect(camera.capture.recording, isTrue);
          expect(camera.capture.shootStart().accepted, isTrue);
          async.elapse(const Duration(milliseconds: 100));
          expect(camera.capture.recording, !stops, reason: '$stops');
          if (!stops) {
            camera.capture.shootFinish();
            async.elapse(const Duration(milliseconds: 100));
          }
          async.elapse(const Duration(seconds: 2));
          expect(recorder.jobs.single.kinds, [DcfFileKind.movie]);
          _close(camera, async);
        });
      }
    });

    test('meteredAv and meteredTv are what the lock and the picture show '
        'where the mode leaves them to the camera', () {
      fakeAsync((async) {
        final (camera, recorder, _) = _camera(
          async,
          options: const CameraOptions(meteredAv: 0xa0, meteredTv: 0x150),
        );
        expect(camera.capture.focusLock().accepted, isTrue);
        async.elapse(const Duration(milliseconds: 400));
        expect(camera.properties.get(Gr2Property.avEval), 0xa0);
        expect(camera.properties.get(Gr2Property.tvEval), 0x150);
        camera.capture.focusUnlock();
        camera.setModeDial(ShootingMode.av);
        camera.properties.set(Gr2Property.av, 0xb0);
        expect(camera.capture.focusLock().accepted, isTrue);
        async.elapse(const Duration(milliseconds: 400));
        expect(camera.properties.get(Gr2Property.avEval), 0xb0);
        expect(camera.properties.get(Gr2Property.tvEval), 0x150);
        expect(camera.capture.shoot().accepted, isTrue);
        async.elapse(const Duration(seconds: 3));
        expect(recorder.jobs.single.av, 0xb0);
        expect(recorder.jobs.single.tv, 0x150);
        _close(camera, async);
      });
    });
  });

  test('a still takes its size, orientation, ISO and compensation from '
      'the settings', () {
    // research/protocol/gr2-http-api.md §6.5: `/info` prints the picture's
    // orientation, `sv` and `xv`; the pixel size comes from the size table
    // at 0xa02aac04 by picture size and aspect.
    fakeAsync((async) {
      final (camera, recorder, _) = _camera(
        async,
        initial: const {
          Gr2Property.pictSize: PictSize.medium,
          Gr2Property.pictAspect: PictAspect.fourThree,
          Gr2Property.orientation: Orientation.rotated8,
          Gr2Property.sv: 384,
          Gr2Property.expComp: -96,
        },
      );
      expect(camera.capture.shoot().accepted, isTrue);
      async.elapse(const Duration(seconds: 3));
      final job = recorder.jobs.single;
      expect((job.width, job.height), (3488, 2608));
      expect(job.orientation, 8);
      expect(job.sv, 384);
      expect(job.expComp, -96);
      _close(camera, async);
    });
  });
}
