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

/// A camera whose empty internal memory has finished mounting.
Gr2Camera _camera(
  FakeAsync async,
  _Recorder recorder, {
  Map<Gr2Property, int> initial = const {},
}) {
  final camera = Gr2Camera(
    recorder: recorder,
    initial: initial,
    clock: async.getClock(DateTime(2020)).now,
    elapsedClock: () => async.elapsed,
  );
  async.elapse(const Duration(seconds: 1));
  expect(camera.storages.databaseReady, isTrue);
  return camera;
}

void _close(Gr2Camera camera, FakeAsync async) {
  unawaited(camera.dispose());
  async.flushMicrotasks();
  expect(async.pendingTimers, isEmpty);
}

/// Leaves [freeBytes] free on the internal memory.
void _leaveFree(Gr2Camera camera, int freeBytes) {
  final internal = camera.storages.internal;
  internal.usedBytes = internal.capacityBytes - freeBytes;
  camera.storages.refreshRemaining();
}

/// The focus flags a `camera` line shows: the web job reads them when it
/// writes the line (`FUN_a02a8978`; research/protocol/gr2-http-api.md §10).
(bool, bool) _focusOf(Gr2Camera camera) =>
    (camera.capture.focused, camera.capture.focusLocked);

/// A camera with the `camera` changes and the touch points written.
(Gr2Camera, List<(bool, bool)>, List<int>) _watched(FakeAsync async) {
  final camera = _camera(async, _Recorder());
  final changes = <(bool, bool)>[];
  final points = <int>[];
  camera.capture.events.listen((e) {
    if (e is CameraChange) changes.add(_focusOf(camera));
  });
  camera.properties.changes.listen((change) {
    if (change.id == Gr2Property.afTouchPos.id) points.add(change.newValue);
  });
  return (camera, changes, points);
}

const int _mib = 1024 * 1024;

void main() {
  test('remaining frames follow the picture format', () {
    fakeAsync((async) {
      final camera = _camera(async, _Recorder());
      final properties = camera.properties
        ..set(Gr2Property.pictSize, PictSize.rawJpeg);
      final jpegAndDng = camera.storages.remainingFrames;
      expect(properties.get(Gr2Property.remainingFrame), jpegAndDng);

      properties.set(Gr2Property.pictSize, PictSize.large);
      final jpeg = camera.storages.remainingFrames;
      expect(jpeg, greaterThan(jpegAndDng));
      expect(properties.get(Gr2Property.remainingFrame), jpeg);
      _close(camera, async);
    });
  });

  group('movie admission', () {
    test('records with room for its claim but not for a still', () {
      fakeAsync((async) {
        final recorder = _Recorder();
        final camera = _camera(async, recorder);
        _leaveFree(camera, 4 * _mib);
        expect(camera.storages.refusal, StoreRefusal.full);
        camera.setModeDial(ShootingMode.movie);
        expect(camera.capture.shootStart().accepted, isTrue);
        async.elapse(const Duration(milliseconds: 500));
        expect(camera.capture.recording, isTrue);
        expect(camera.capture.shootFinish().accepted, isTrue);
        async.elapse(const Duration(seconds: 2));
        expect(camera.capture.recording, isFalse);
        expect(recorder.jobs.single.kinds, [DcfFileKind.movie]);
        expect(camera.storages.database.count, 1);
        _close(camera, async);
      });
    });

    test('is refused without room for its claim', () {
      fakeAsync((async) {
        final recorder = _Recorder();
        final camera = _camera(async, recorder);
        _leaveFree(camera, 2 * _mib);
        camera
          ..setModeDial(ShootingMode.movie)
          ..capture.shootStart();
        async.elapse(const Duration(milliseconds: 500));
        expect(camera.capture.recording, isFalse);
        expect(recorder.jobs, isEmpty);
        _close(camera, async);
      });
    });
  });

  group('physical shutter release', () {
    test('leaves a movie running; a second full press stops it', () {
      fakeAsync((async) {
        final recorder = _Recorder();
        final camera = _camera(async, recorder)
          ..setModeDial(ShootingMode.movie)
          ..capture.post(IntMessage.release)
          ..capture.shutterReleased();
        async.elapse(const Duration(milliseconds: 100));
        expect(camera.capture.recording, isTrue);
        camera.capture.shutterReleased();
        async.elapse(const Duration(milliseconds: 100));
        expect(camera.capture.recording, isTrue);
        camera.capture
          ..post(IntMessage.release)
          ..shutterReleased();
        async.elapse(const Duration(seconds: 2));
        expect(camera.capture.recording, isFalse);
        expect(recorder.jobs.single.kinds, [DcfFileKind.movie]);
        _close(camera, async);
      });
    });

    test('shoot/finish still stops a movie', () {
      fakeAsync((async) {
        final camera = _camera(async, _Recorder())
          ..setModeDial(ShootingMode.movie);
        camera.capture.shootStart();
        async.elapse(const Duration(milliseconds: 100));
        expect(camera.capture.recording, isTrue);
        camera.capture.shootFinish();
        async.elapse(Duration.zero);
        expect(camera.capture.recording, isFalse);
        _close(camera, async);
      });
    });

    test('ends a continuous burst', () {
      fakeAsync((async) {
        final recorder = _Recorder();
        final camera = _camera(
          async,
          recorder,
          initial: {Gr2Property.contMode: ContMode.continuous},
        );
        camera.capture.post(IntMessage.release);
        async.elapse(const Duration(milliseconds: 700));
        expect(camera.capture.busy, isTrue);
        camera.capture.shutterReleased();
        async.elapse(const Duration(seconds: 3));
        expect(camera.capture.busy, isFalse);
        final taken = recorder.jobs.length;
        expect(taken, greaterThan(0));
        async.elapse(const Duration(seconds: 3));
        expect(recorder.jobs, hasLength(taken));
        _close(camera, async);
      });
    });
  });

  group('bracket drive', () {
    test('takes the bracket frames as distinct captures', () {
      fakeAsync((async) {
        final recorder = _Recorder();
        final camera = _camera(
          async,
          recorder,
          initial: {Gr2Property.contMode: 9},
        );
        expect(camera.capture.singleFrame, isTrue);
        expect(camera.capture.shoot().accepted, isTrue);
        async.elapse(const Duration(seconds: 10));
        // Three frames per bracket (research/protocol/gr2-emulator.md §5).
        expect(recorder.jobs, hasLength(3));
        expect(recorder.jobs.map((job) => job.fileId).toSet(), hasLength(3));
        expect(camera.storages.database.count, 3);
        expect(camera.capture.busy, isFalse);
        _close(camera, async);
      });
    });

    test('ends early when the medium fills', () {
      fakeAsync((async) {
        final recorder = _Recorder();
        final camera = _camera(
          async,
          recorder,
          initial: {Gr2Property.contMode: 9},
        );
        _leaveFree(camera, 2 * const CameraOptions().jpegFrameBytes);
        camera.capture.shoot();
        async.elapse(const Duration(seconds: 10));
        expect(recorder.jobs, hasLength(2));
        expect(camera.storages.database.count, 2);
        expect(camera.capture.busy, isFalse);
        _close(camera, async);
      });
    });

    test('lifting the shutter does not cut the bracket short', () {
      fakeAsync((async) {
        final recorder = _Recorder();
        final camera = _camera(
          async,
          recorder,
          initial: {Gr2Property.contMode: 9},
        );
        camera.capture.post(IntMessage.release);
        async.elapse(const Duration(milliseconds: 650));
        camera.capture.shutterReleased();
        async.elapse(const Duration(seconds: 10));
        expect(recorder.jobs, hasLength(3));
        _close(camera, async);
      });
    });
  });

  group('the saved touch focus', () {
    /// Whether a lock held now survives a trip to playback and back,
    /// which drops it only while a touch focus is saved.
    bool lockSurvivesScreenChange(Gr2Camera camera, FakeAsync async) {
      expect(camera.capture.focusLocked, isTrue);
      camera.power
        ..showPlayback()
        ..showShooting();
      async.elapse(Duration.zero);
      return camera.capture.focusLocked;
    }

    test('a system mode change drops a held touch lock, not a plain one', () {
      fakeAsync((async) {
        for (final touchPos in [0x0014000a, null]) {
          final camera = _camera(async, _Recorder());
          camera.capture.focusLock(pos: touchPos);
          async.elapse(const Duration(seconds: 1));
          expect(camera.capture.focused, isTrue);
          expect(lockSurvivesScreenChange(camera, async), touchPos == null);
          expect(camera.properties.get(Gr2Property.afTouchPos), -1);
          _close(camera, async);
        }
      });
    });

    // research/protocol/gr2-http-api.md §8.4: in exposure mode MOVIE,
    // command case 10 of FUN_a015b750 turns a touch focus into a plain lock
    // (FUN_a015e7f2), so no point is saved and the lock survives the start
    // of a recording.
    test('a touch focus in exposure mode movie is a plain lock', () {
      fakeAsync((async) {
        final camera = _camera(async, _Recorder())
          ..setModeDial(ShootingMode.movie);
        async.elapse(const Duration(seconds: 1));
        expect(camera.capture.focusLock(pos: 0x0014000a).accepted, isTrue);
        async.elapse(const Duration(seconds: 1));
        expect(camera.capture.focusLocked, isTrue);
        expect(camera.properties.get(Gr2Property.afTouchPos), -1);
        expect(camera.capture.shootStart(afOn: false).accepted, isTrue);
        async.elapse(const Duration(seconds: 2));
        expect(camera.capture.recording, isTrue);
        expect(camera.capture.focusLocked, isTrue);
        camera.capture.shootFinish();
        async.elapse(const Duration(seconds: 2));
        _close(camera, async);
      });
    });

    test('a shooting setting change drops a held touch lock, not a plain '
        'one', () {
      fakeAsync((async) {
        for (final touchPos in [0x0014000a, null]) {
          final camera = _camera(async, _Recorder());
          camera.capture.focusLock(pos: touchPos);
          async.elapse(const Duration(seconds: 1));
          expect(camera.capture.focused, isTrue);
          camera.properties.set(Gr2Property.pictSize, PictSize.medium);
          async.elapse(const Duration(seconds: 1));
          expect(camera.capture.focusLocked, touchPos == null);
          expect(camera.properties.get(Gr2Property.afTouchPos), -1);
          _close(camera, async);
        }
      });
    });

    test('a plain lock after a held touch lock forgets the touch focus', () {
      fakeAsync((async) {
        final camera = _camera(async, _Recorder());
        camera.capture.focusLock(pos: 0x0014000a);
        async.elapse(const Duration(seconds: 1));
        camera.capture.focusLock();
        async.elapse(const Duration(seconds: 1));
        expect(camera.properties.get(Gr2Property.afTouchPos), -1);
        expect(lockSurvivesScreenChange(camera, async), isTrue);
        _close(camera, async);
      });
    });

    test('a physical half-press forgets the saved touch focus and locks '
        'again', () {
      fakeAsync((async) {
        final camera = _camera(async, _Recorder());
        camera.capture.focusLock(pos: 0x0014000a);
        async.elapse(const Duration(seconds: 1));
        camera.capture.shutterHalfPressed();
        async.elapse(const Duration(seconds: 1));
        expect(camera.properties.get(Gr2Property.afTouchPos), -1);
        expect(lockSurvivesScreenChange(camera, async), isTrue);
        _close(camera, async);
      });
    });

    test('a physical full press forgets the saved touch focus', () {
      fakeAsync((async) {
        final camera = _camera(async, _Recorder());
        camera.capture.focusLock(pos: 0x0014000a);
        async.elapse(const Duration(seconds: 1));
        // With no room the press takes no picture, whose frame would
        // forget the touch focus too, and the lock stays.
        _leaveFree(camera, 0);
        camera.capture.shutterFullPressed();
        async.elapse(const Duration(seconds: 3));
        expect(camera.storages.database.count, 0);
        expect(camera.properties.get(Gr2Property.afTouchPos), -1);
        expect(lockSurvivesScreenChange(camera, async), isTrue);
        _close(camera, async);
      });
    });

    test('a physical release drops a held touch lock', () {
      fakeAsync((async) {
        final camera = _camera(async, _Recorder());
        camera.capture.focusLock(pos: 0x0014000a);
        async.elapse(const Duration(seconds: 1));
        camera.capture.shutterReleased();
        async.elapse(const Duration(seconds: 1));
        expect(camera.capture.focusLocked, isFalse);
        expect(camera.properties.get(Gr2Property.afTouchPos), -1);
        _close(camera, async);
      });
    });

    /// Touch-locks, runs a long exposure released as the shutter button
    /// does, stopped at [finishAt], then takes a plain lock, which keeps
    /// a touch focus still saved: the touch point reads -1 after the
    /// capture dropped the lock.
    Gr2Camera longExposureThenLock(
      FakeAsync async,
      int tv, {
      required Duration finishAt,
    }) {
      final camera = _camera(async, _Recorder())..setModeDial(ShootingMode.m);
      camera.properties.set(Gr2Property.tv, tv);
      camera.capture.focusLock(pos: 0x0014000a);
      async.elapse(const Duration(seconds: 1));
      expect(camera.capture.shootStart(afOn: false).accepted, isTrue);
      async.elapse(finishAt);
      expect(camera.capture.shootFinish().accepted, isTrue);
      async.elapse(const Duration(seconds: 2));
      expect(camera.capture.focusLocked, isFalse);
      camera.capture.focusLock();
      async.elapse(const Duration(seconds: 1));
      return camera;
    }

    for (final (name, tv) in [('bulb', TvValue.bulb), ('time', TvValue.time)]) {
      test('a stored $name picture forgets the saved touch focus', () {
        fakeAsync((async) {
          final camera = longExposureThenLock(
            async,
            tv,
            finishAt: const Duration(seconds: 1),
          );
          expect(camera.storages.database.count, 1);
          expect(lockSurvivesScreenChange(camera, async), isTrue);
          _close(camera, async);
        });
      });

      test('a $name stopped before its exposure keeps the saved touch '
          'focus', () {
        fakeAsync((async) {
          final camera = longExposureThenLock(
            async,
            tv,
            finishAt: Duration.zero,
          );
          expect(camera.storages.database.count, 0);
          expect(lockSurvivesScreenChange(camera, async), isFalse);
          _close(camera, async);
        });
      });
    }

    test('a still capture forgets the saved touch focus', () {
      fakeAsync((async) {
        final camera = _camera(async, _Recorder());
        camera.capture.focusLock(pos: 0x0014000a);
        async.elapse(const Duration(seconds: 1));
        expect(camera.capture.shoot(afOn: false).accepted, isTrue);
        async.elapse(const Duration(seconds: 5));
        expect(camera.storages.database.count, 1);
        camera.capture.focusLock();
        async.elapse(const Duration(seconds: 1));
        expect(lockSurvivesScreenChange(camera, async), isTrue);
        _close(camera, async);
      });
    });

    test('a power cycle forgets the saved touch focus', () {
      fakeAsync((async) {
        final camera = _camera(async, _Recorder());
        camera.capture.focusLock(pos: 0x0014000a);
        async.elapse(const Duration(seconds: 1));
        camera.power
          ..powerOff()
          ..powerOn();
        async.elapse(const Duration(seconds: 1));
        camera.properties.set(Gr2Property.afTouchPos, -1);
        camera.capture.focusLock();
        async.elapse(const Duration(seconds: 1));
        expect(lockSurvivesScreenChange(camera, async), isTrue);
        _close(camera, async);
      });
    });

    test('a power-on clears a plain lock and a touch point', () {
      // research/protocol/gr2-http-api.md §8.6: no saved touch focus is a
      // touch point of -1. A boot starts from the table defaults,
      // PROPID_3A_STATUS 0 (0xa0123fb4) and PROPID_AF_TOUCH_POS -1
      // (0xa0124044). A plain lock outlives the power-off, and the
      // control port's `property` action can write a touch point, and the
      // shooting screen so that power-on changes no mode, while the
      // camera is off.
      fakeAsync((async) {
        final camera = _camera(async, _Recorder());
        camera.capture.focusLock();
        async.elapse(const Duration(seconds: 1));
        expect(camera.capture.focusLocked, isTrue);
        camera.power.powerOff();
        expect(camera.capture.focusLocked, isTrue);
        camera.properties
          ..set(Gr2Property.systemMode, SystemMode.shooting)
          ..set(Gr2Property.afTouchPos, 0x0014000a);
        camera.power.powerOn();
        async.elapse(const Duration(seconds: 1));
        expect(camera.capture.focusLocked, isFalse);
        expect(camera.properties.get(Gr2Property.afTouchPos), -1);
        _close(camera, async);
      });
    });

    test('a power-on resets the sequence and capture status', () {
      // A boot starts from the table defaults: PROPID_SHOOTING_SEQUENCE 0
      // (0xa0124074) and PROPID_CAPTURE_STATUS 0 (0xa012410c). The
      // control port's `property` action can write both, and the shooting
      // screen so that power-on changes no mode, while the camera is off.
      fakeAsync((async) {
        final camera = _camera(async, _Recorder());
        camera.power.powerOff();
        camera.properties
          ..set(Gr2Property.systemMode, SystemMode.shooting)
          ..set(
            Gr2Property.shootingSequence,
            ShootingSequence.intervalComposite,
          )
          ..set(Gr2Property.captureStatus, 1);
        camera.power.powerOn();
        async.elapse(const Duration(seconds: 1));
        expect(
          camera.properties.get(Gr2Property.shootingSequence),
          ShootingSequence.normal,
        );
        expect(camera.properties.get(Gr2Property.captureStatus), 0);
        expect(camera.capture.shoot().accepted, isTrue);
        async.elapse(const Duration(seconds: 5));
        expect(camera.storages.database.count, 1);
        _close(camera, async);
      });
    });
  });

  group('touch capture with a held lock', () {
    /// Takes a plain lock and sets `PROPID_AF_RESULT` to 1 while it is
    /// held, so a new autofocus (result 0) is visible.
    (Gr2Camera, List<(bool, bool)>) lockedCamera(FakeAsync async) {
      final camera = _camera(async, _Recorder());
      final changes = <(bool, bool)>[];
      camera.capture.events.listen((e) {
        if (e is CameraChange) changes.add(_focusOf(camera));
      });
      camera.capture.focusLock();
      async.elapse(const Duration(seconds: 1));
      camera.properties.set(Gr2Property.afResult, 1);
      async.elapse(Duration.zero);
      expect(camera.capture.focusLocked, isTrue);
      expect(camera.capture.focused, isFalse);
      changes.clear();
      return (camera, changes);
    }

    test('af=on with pos focuses at the new point before release', () {
      fakeAsync((async) {
        const touchPos = 0x0014000a;
        final (camera, changes) = lockedCamera(async);
        expect(camera.capture.shoot(pos: touchPos).accepted, isTrue);
        async.elapse(Duration.zero);
        expect(camera.capture.focusLocked, isFalse);
        expect(camera.capture.busy, isFalse);
        async.elapse(const Duration(milliseconds: 300));
        expect(camera.properties.get(Gr2Property.afTouchPos), touchPos);
        expect(camera.capture.focusLocked, isTrue);
        expect(camera.capture.focused, isTrue);
        async.elapse(const Duration(milliseconds: 100));
        expect(camera.capture.busy, isTrue);
        async.elapse(const Duration(seconds: 2));
        expect(camera.storages.database.count, 1);
        expect(changes, [(false, false), (true, true), (false, false)]);
        _close(camera, async);
      });
    });

    test('af=on with pos sent while a lock still focuses waits for it, then '
        'focuses at its own point', () {
      // research/protocol/gr2-http-api.md §8.2: the release is neither
      // refused nor cancels the running focus; it waits behind it.
      fakeAsync((async) {
        const lockPos = 0x00500046;
        const shootPos = 0x0014000a;
        final recorder = _Recorder();
        final camera = _camera(async, recorder);
        final points = <int>[];
        camera.properties.changes.listen((change) {
          if (change.id == Gr2Property.afTouchPos.id && change.newValue != -1) {
            points.add(change.newValue);
          }
        });
        expect(camera.capture.focusLock(pos: lockPos).accepted, isTrue);
        async.elapse(const Duration(milliseconds: 100));
        expect(camera.capture.focusLocked, isFalse);
        expect(camera.capture.shoot(pos: shootPos).accepted, isTrue);
        async.elapse(const Duration(seconds: 3));
        // The lock's focus completes at its point, then the shoot's.
        expect(points, [lockPos, shootPos]);
        expect(recorder.jobs, hasLength(1));
        expect(camera.storages.database.count, 1);
        _close(camera, async);
      });
    });

    test('a setting change during a touch capture runs its mode change '
        'after the capture', () {
      // research/protocol/gr2-connection.md §2.2: the gate FUN_a00c7640
      // holds the 0x10c an effect change posts while +0x220 is set, so the
      // touch capture's lock stays until the still ends.
      fakeAsync((async) {
        final recorder = _Recorder();
        final camera = _camera(async, recorder);
        expect(camera.capture.shoot(pos: 0x0014000a).accepted, isTrue);
        var waited = 0;
        while (camera.properties.get(Gr2Property.captureStatus) != 1) {
          async.elapse(const Duration(milliseconds: 10));
          expect(waited++, lessThan(1000));
        }
        expect(camera.capture.focusLocked, isTrue);
        camera.properties.set(Gr2Property.effect, 3);
        async.elapse(Duration.zero);
        expect(camera.capture.focusLocked, isTrue);
        async.elapse(const Duration(seconds: 10));
        expect(camera.capture.focusLocked, isFalse);
        expect(recorder.jobs, hasLength(1));
        _close(camera, async);
      });
    });

    test('af=camera ignores pos and releases with the held lock', () {
      fakeAsync((async) {
        final (camera, changes) = lockedCamera(async);
        expect(
          camera.capture.shoot(afOn: false, pos: 0x0014000a).accepted,
          isTrue,
        );
        async.elapse(const Duration(milliseconds: 100));
        expect(camera.capture.busy, isTrue);
        expect(camera.capture.focusLocked, isTrue);
        expect(camera.capture.focused, isFalse);
        expect(camera.properties.get(Gr2Property.afTouchPos), -1);
        async.elapse(const Duration(seconds: 2));
        expect(camera.storages.database.count, 1);
        expect(changes, [(false, false)]);
        _close(camera, async);
      });
    });
  });

  group('af=on with a held lock', () {
    test('drops the lock and focuses again before release', () {
      fakeAsync((async) {
        final camera = Gr2Camera(
          recorder: _Recorder(),
          options: const CameraOptions(releaseOnFocusFailure: false),
          clock: async.getClock(DateTime(2020)).now,
          elapsedClock: () => async.elapsed,
        );
        async.elapse(const Duration(seconds: 1));
        final changes = <(bool, bool)>[];
        camera.capture.events.listen((e) {
          if (e is CameraChange) changes.add(_focusOf(camera));
        });
        camera.capture.focusLock();
        async.elapse(const Duration(seconds: 1));
        // The held lock's result becomes a failure; the new autofocus
        // succeeds, so the picture is taken.
        camera.properties.set(Gr2Property.afResult, 1);
        changes.clear();
        expect(camera.capture.shoot().accepted, isTrue);
        async.elapse(Duration.zero);
        expect(changes, [(false, false)]);
        async.elapse(const Duration(milliseconds: 300));
        expect(camera.capture.focused, isTrue);
        async.elapse(const Duration(seconds: 2));
        expect(camera.storages.database.count, 1);
        expect(changes, [(false, false), (true, true), (false, false)]);
        _close(camera, async);
      });
    });
  });

  group('releases received during a capture', () {
    const pointB = 0x00500046;

    test('a second af=on is queued and takes its own picture', () {
      fakeAsync((async) {
        final (camera, changes, _) = _watched(async);
        expect(camera.capture.shoot().accepted, isTrue);
        async.elapse(const Duration(milliseconds: 100));
        expect(camera.capture.shoot().accepted, isTrue);
        async.elapse(const Duration(seconds: 5));
        expect(camera.storages.database.count, 2);
        expect(changes, [
          (true, true),
          (false, false),
          (true, true),
          (false, false),
        ]);
        _close(camera, async);
      });
    });

    test('a touch lock during the exposure focuses at its point after the '
        'picture', () {
      fakeAsync((async) {
        final (camera, changes, points) = _watched(async);
        expect(camera.capture.shoot().accepted, isTrue);
        async.elapse(const Duration(milliseconds: 400));
        expect(camera.capture.busy, isTrue);
        expect(camera.capture.focusLock(pos: pointB).accepted, isTrue);
        async.elapse(const Duration(seconds: 3));
        expect(camera.storages.database.count, 1);
        expect(points, [pointB]);
        expect(changes, [(true, true), (false, false), (true, true)]);
        expect(camera.capture.focusLocked, isTrue);
        _close(camera, async);
      });
    });

    test('self-timer 1 and 2 take one picture after 10 s and 2 s', () {
      fakeAsync((async) {
        for (final (value, seconds) in [(1, 10), (2, 2)]) {
          final recorder = _Recorder();
          final camera = _camera(async, recorder);
          camera.properties.set(Gr2Property.selfTimer, value);
          expect(camera.capture.shoot().accepted, isTrue);
          async.elapse(Duration(seconds: seconds, milliseconds: -100));
          expect(recorder.jobs, isEmpty);
          async.elapse(const Duration(milliseconds: 600));
          expect(recorder.jobs, hasLength(1));
          async.elapse(const Duration(seconds: 15));
          expect(camera.storages.database.count, 1);
          expect(
            camera.properties.get(Gr2Property.shootingSequence),
            ShootingSequence.normal,
          );
          _close(camera, async);
        }
      });
    });

    test('the custom self-timer takes SELF_NUM_PICS pictures SELF_INTVL '
        'apart', () {
      fakeAsync((async) {
        final recorder = _Recorder();
        final camera = _camera(async, recorder);
        camera.properties
          ..set(Gr2Property.selfTimer, 3)
          ..set(Gr2Property.selfNumPics, 2)
          ..set(Gr2Property.selfIntvl, 3);
        expect(camera.capture.shoot().accepted, isTrue);
        async.elapse(const Duration(milliseconds: 2900));
        expect(recorder.jobs, isEmpty);
        async.elapse(const Duration(milliseconds: 600));
        expect(recorder.jobs, hasLength(1));
        async.elapse(const Duration(milliseconds: 2700));
        expect(recorder.jobs, hasLength(1));
        async.elapse(const Duration(milliseconds: 600));
        expect(recorder.jobs, hasLength(2));
        async.elapse(const Duration(seconds: 10));
        expect(camera.storages.database.count, 2);
        expect(
          camera.properties.get(Gr2Property.shootingSequence),
          ShootingSequence.normal,
        );
        _close(camera, async);
      });
    });

    test('a shoot during a countdown stops it and focuses again before its '
        'picture', () {
      // research/protocol/gr2-http-api.md §8.2: the control task queues
      // JOBID_SELF_TIMER_STOP (FUN_a00ea9ea), which sets the sequence back
      // to 0, and the release then takes case 0 of FUN_a01638a8: the lock
      // the countdown took is dropped and the camera focuses again, and a
      // touch capture focuses at its own point first (FUN_a0163bb0).
      const point = 0x00500046;
      for (final pos in [null, point]) {
        fakeAsync((async) {
          final recorder = _Recorder();
          final camera = _camera(async, recorder);
          final changes = <(bool, bool)>[];
          camera
            ..properties.set(Gr2Property.selfTimer, 3)
            ..properties.set(Gr2Property.selfNumPics, 2)
            ..properties.set(Gr2Property.selfIntvl, 3)
            ..capture.events.listen((e) {
              if (e is CameraChange) changes.add(_focusOf(camera));
            });
          expect(camera.capture.shoot().accepted, isTrue);
          async.elapse(const Duration(seconds: 1));
          expect(camera.capture.focusLocked, isTrue);
          changes.clear();
          expect(camera.capture.shoot(pos: pos).accepted, isTrue);
          async.elapse(const Duration(seconds: 1));
          // Dropped, focused again, and dropped after the picture as any
          // single release's lock is.
          expect(changes, [
            (false, false),
            (true, true),
            (false, false),
          ], reason: 'pos=$pos');
          async.elapse(const Duration(seconds: 10));
          expect(recorder.jobs, hasLength(1), reason: 'pos=$pos');
          expect(camera.storages.database.count, 1);
          expect(
            camera.properties.get(Gr2Property.shootingSequence),
            ShootingSequence.normal,
          );
          _close(camera, async);
        });
      }
    });

    test('af=camera during a countdown stops it and releases with the lock '
        'the countdown took', () {
      // research/protocol/gr2-http-api.md §8.2, §8.4: after
      // JOBID_SELF_TIMER_STOP the release takes case 0 of FUN_a01638a8,
      // where af=camera keeps a held lock.
      fakeAsync((async) {
        final recorder = _Recorder();
        final camera = _camera(async, recorder);
        final changes = <(bool, bool)>[];
        camera
          ..properties.set(Gr2Property.selfTimer, 3)
          ..properties.set(Gr2Property.selfNumPics, 2)
          ..properties.set(Gr2Property.selfIntvl, 3)
          ..capture.events.listen((e) {
            if (e is CameraChange) changes.add(_focusOf(camera));
          });
        expect(camera.capture.shoot().accepted, isTrue);
        async.elapse(const Duration(seconds: 1));
        expect(camera.capture.focusLocked, isTrue);
        changes.clear();
        expect(camera.capture.shoot(afOn: false).accepted, isTrue);
        async.elapse(const Duration(seconds: 10));
        // No drop and no new focus: only the lock's drop after the picture.
        expect(changes, [(false, false)]);
        expect(recorder.jobs, hasLength(1));
        expect(
          camera.properties.get(Gr2Property.shootingSequence),
          ShootingSequence.normal,
        );
        _close(camera, async);
      });
    });

    test('a shoot while a countdown picture is captured waits for it, then '
        'stops the countdown and focuses again', () {
      // research/protocol/gr2-http-api.md §8.1, §8.4: the precheck
      // FUN_a00c7640 holds a release while +0x220 is set; after the
      // capture JOBID_SELF_TIMER_STOP finds no capture and sets the
      // sequence to 0, so the release takes case 0 of FUN_a01638a8. The
      // emulator drops the lock when each countdown picture ends, so
      // af=camera focuses first too \[design\].
      for (final afOn in [true, false]) {
        fakeAsync((async) {
          final recorder = _Recorder();
          final camera = _camera(async, recorder);
          final changes = <(bool, bool)>[];
          camera
            ..properties.set(Gr2Property.selfTimer, 3)
            ..properties.set(Gr2Property.selfNumPics, 3)
            ..properties.set(Gr2Property.selfIntvl, 3)
            ..capture.events.listen((e) {
              if (e is CameraChange) changes.add(_focusOf(camera));
            });
          expect(camera.capture.shoot().accepted, isTrue);
          var waited = 0;
          while (camera.properties.get(Gr2Property.captureStatus) != 1) {
            async.elapse(const Duration(milliseconds: 10));
            expect(waited++, lessThan(1000));
          }
          expect(camera.capture.focusLocked, isTrue);
          changes.clear();
          expect(camera.capture.shoot(afOn: afOn).accepted, isTrue);
          async.elapse(const Duration(seconds: 10));
          // Dropped, focused again, and dropped after the second picture.
          expect(changes, [
            (false, false),
            (true, true),
            (false, false),
          ], reason: 'afOn=$afOn');
          expect(recorder.jobs, hasLength(2));
          expect(
            camera.properties.get(Gr2Property.shootingSequence),
            ShootingSequence.normal,
          );
          _close(camera, async);
        });
      }
    });

    test('a lock and an unlock sent during a capture leave no lock', () {
      // research/protocol/gr2-http-api.md §8.1: the precheck holds 0x35d
      // and 0x35e alike while +0x220 is set and passes them on in order.
      fakeAsync((async) {
        final camera = _camera(async, _Recorder());
        expect(camera.capture.shoot().accepted, isTrue);
        var waited = 0;
        while (camera.properties.get(Gr2Property.captureStatus) != 1) {
          async.elapse(const Duration(milliseconds: 10));
          expect(waited++, lessThan(1000));
        }
        expect(camera.capture.focusLock().accepted, isTrue);
        expect(camera.capture.focusUnlock().accepted, isTrue);
        async.elapse(const Duration(seconds: 10));
        expect(camera.properties.get(Gr2Property.captureStatus), 0);
        expect(camera.capture.focusLocked, isFalse);
        _close(camera, async);
      });
    });

    test('a focus lock sent during a capture is carried out after it', () {
      // research/protocol/gr2-http-api.md §8.1: the precheck FUN_a00c7640
      // holds 0x35d while +0x220 is set, so the lock waits for the
      // capture instead of being dropped.
      fakeAsync((async) {
        final camera = _camera(async, _Recorder());
        expect(camera.capture.shoot().accepted, isTrue);
        var waited = 0;
        while (camera.properties.get(Gr2Property.captureStatus) != 1) {
          async.elapse(const Duration(milliseconds: 10));
          expect(waited++, lessThan(1000));
        }
        expect(camera.capture.focusLock().accepted, isTrue);
        async.elapse(const Duration(seconds: 10));
        expect(camera.properties.get(Gr2Property.captureStatus), 0);
        expect(camera.capture.focusLocked, isTrue);
        _close(camera, async);
      });
    });

    test('commands held during a countdown picture run in arrival order', () {
      // research/protocol/gr2-http-api.md §8.1: the held lane is released
      // in arrival order and the control task's job queue appends at its
      // tail (FUN_a0038328), so a shoot sent before a touch lock takes its
      // picture before the lock focuses at its point.
      fakeAsync((async) {
        const point = 0x00500046;
        final recorder = _Recorder();
        final camera = _camera(async, recorder)
          ..properties.set(Gr2Property.selfTimer, 3)
          ..properties.set(Gr2Property.selfNumPics, 3)
          ..properties.set(Gr2Property.selfIntvl, 3);
        expect(camera.capture.shoot().accepted, isTrue);
        var waited = 0;
        while (camera.properties.get(Gr2Property.captureStatus) != 1) {
          async.elapse(const Duration(milliseconds: 10));
          expect(waited++, lessThan(1000));
        }
        expect(camera.capture.shoot().accepted, isTrue);
        expect(camera.capture.focusLock(pos: point).accepted, isTrue);
        async.elapse(const Duration(seconds: 10));
        expect(recorder.jobs, hasLength(2));
        expect(camera.capture.focusLocked, isTrue);
        expect(camera.properties.get(Gr2Property.afTouchPos), point);
        _close(camera, async);
      });
    });

    test('a self-timer counts down again only after the shutter comes up '
        'or the screen changes with it up', () {
      fakeAsync((async) {
        final camera = _camera(async, _Recorder());
        int sequenceAfterShoot() {
          expect(camera.capture.shoot().accepted, isTrue);
          async.elapse(const Duration(milliseconds: 500));
          final sequence = camera.properties.get(Gr2Property.shootingSequence);
          async.elapse(const Duration(seconds: 3));
          return sequence;
        }

        camera.properties.set(Gr2Property.selfTimer, 2);
        expect(sequenceAfterShoot(), ShootingSequence.selfTimer);
        expect(sequenceAfterShoot(), ShootingSequence.normal);
        expect(camera.storages.database.count, 2);
        camera.capture
          ..shutterHalfPressed()
          ..shutterReleased();
        async.elapse(const Duration(seconds: 1));
        expect(sequenceAfterShoot(), ShootingSequence.selfTimer);
        camera.power
          ..showPlayback()
          ..showShooting();
        expect(sequenceAfterShoot(), ShootingSequence.selfTimer);
        expect(camera.storages.database.count, 4);
        // research/protocol/gr2-http-api.md §8.4 (0xa00e982a): a mode
        // change with the lever down sets the countdown word again.
        camera.capture.shutterHalfPressed();
        async.elapse(const Duration(seconds: 1));
        camera.power
          ..showPlayback()
          ..showShooting();
        expect(sequenceAfterShoot(), ShootingSequence.normal);
        camera.capture.shutterReleased();
        async.elapse(const Duration(seconds: 1));
        expect(camera.storages.database.count, 5);
        _close(camera, async);
      });
    });

    test('a station joining or leaving lets the self-timer count down '
        'again', () {
      // research/protocol/gr2-connection.md §2.2: FUN_a00e7e3e posts 0x10c
      // with the current mode, and JOBID_MODE_CHANGE clears +0x24c.
      fakeAsync((async) {
        final camera = _camera(async, _Recorder());
        int sequenceAfterShoot() {
          expect(camera.capture.shoot().accepted, isTrue);
          async.elapse(const Duration(milliseconds: 500));
          final sequence = camera.properties.get(Gr2Property.shootingSequence);
          async.elapse(const Duration(seconds: 3));
          return sequence;
        }

        camera.power.setWifiFromMenu(on: true);
        async.elapse(const Duration(seconds: 3));
        camera.properties.set(Gr2Property.selfTimer, 2);
        expect(sequenceAfterShoot(), ShootingSequence.selfTimer);
        expect(camera.power.stationJoined('00:00:5E:00:53:02'), isTrue);
        expect(sequenceAfterShoot(), ShootingSequence.selfTimer);
        expect(sequenceAfterShoot(), ShootingSequence.normal);
        expect(camera.power.stationLeft('00:00:5E:00:53:02'), isTrue);
        expect(sequenceAfterShoot(), ShootingSequence.selfTimer);
        _close(camera, async);
      });
    });

    test('a second station joining or a non-last one leaving also lets the '
        'self-timer count down again', () {
      // research/protocol/gr2-connection.md §3.6: FUN_a00e86ae keeps no
      // previous count, so every accepted event reaches FUN_a00e7e3e,
      // whether or not the association flag changes.
      fakeAsync((async) {
        final camera = _camera(async, _Recorder());
        int sequenceAfterShoot() {
          expect(camera.capture.shoot().accepted, isTrue);
          async.elapse(const Duration(milliseconds: 500));
          final sequence = camera.properties.get(Gr2Property.shootingSequence);
          async.elapse(const Duration(seconds: 3));
          return sequence;
        }

        camera.power.setWifiFromMenu(on: true);
        async.elapse(const Duration(seconds: 3));
        camera.properties.set(Gr2Property.selfTimer, 2);
        expect(camera.power.stationJoined('00:00:5E:00:53:02'), isTrue);
        expect(sequenceAfterShoot(), ShootingSequence.selfTimer);
        expect(sequenceAfterShoot(), ShootingSequence.normal);
        expect(camera.power.stationJoined('00:00:5E:00:53:03'), isTrue);
        expect(sequenceAfterShoot(), ShootingSequence.selfTimer);
        expect(sequenceAfterShoot(), ShootingSequence.normal);
        expect(camera.power.stationLeft('00:00:5E:00:53:03'), isTrue);
        expect(camera.power.stations, hasLength(1));
        expect(sequenceAfterShoot(), ShootingSequence.selfTimer);
        _close(camera, async);
      });
    });

    test('a shooting setting change stops a countdown, and the next shoot '
        'counts down again', () {
      // research/protocol/gr2-connection.md §2.2: FUN_a00e7e3e re-runs the
      // mode change for message 0x201, which stops the countdown and
      // clears +0x24c.
      fakeAsync((async) {
        final camera = _camera(async, _Recorder());
        camera.properties.set(Gr2Property.selfTimer, 2);
        expect(camera.capture.shoot().accepted, isTrue);
        async.elapse(const Duration(milliseconds: 500));
        camera.properties.set(Gr2Property.effect, 3);
        async.elapse(const Duration(seconds: 3));
        expect(camera.storages.database.count, 0);
        expect(camera.capture.shoot().accepted, isTrue);
        async.elapse(const Duration(milliseconds: 500));
        expect(
          camera.properties.get(Gr2Property.shootingSequence),
          ShootingSequence.selfTimer,
        );
        _close(camera, async);
      });
    });

    test('a shooting setting change leaves an interval run that has taken '
        'its first frame running', () {
      // research/protocol/gr2-connection.md §2.2: the emulator re-runs the
      // mode change at once, or after the frame being exposed, which does
      // not end an interval run past its first frame \[design\].
      fakeAsync((async) {
        final camera = _camera(
          async,
          _Recorder(),
          initial: {
            Gr2Property.contMode: ContMode.interval,
            Gr2Property.intvlShSec: 5,
          },
        );
        expect(camera.capture.shootStart().accepted, isTrue);
        async.elapse(const Duration(seconds: 3));
        expect(camera.storages.database.count, 1);
        camera.properties.set(Gr2Property.effect, 3);
        async.elapse(const Duration(seconds: 5));
        expect(
          camera.properties.get(Gr2Property.shootingSequence),
          ShootingSequence.intervalShot,
        );
        expect(camera.storages.database.count, 2);
        expect(camera.capture.shootFinish().accepted, isTrue);
        async.elapse(const Duration(seconds: 3));
        _close(camera, async);
      });
    });

    test('an unchanged shooting setting write leaves a countdown '
        'running', () {
      // research/protocol/gr2-connection.md §2.2: FUN_a003759e posts
      // 0x201 only for a value that differs, so the mode change does not
      // re-run.
      fakeAsync((async) {
        final camera = _camera(async, _Recorder());
        camera.properties.set(Gr2Property.selfTimer, 2);
        expect(camera.capture.shoot().accepted, isTrue);
        async.elapse(const Duration(milliseconds: 500));
        camera.properties.set(
          Gr2Property.effect,
          camera.properties.getRaw(Gr2Property.effect.id),
        );
        expect(
          camera.properties.get(Gr2Property.shootingSequence),
          ShootingSequence.selfTimer,
        );
        async.elapse(const Duration(seconds: 3));
        expect(camera.storages.database.count, 1);
        _close(camera, async);
      });
    });

    test('a station joining during a countdown leaves the next shoot '
        'immediate', () {
      // research/protocol/gr2-connection.md §2.2: FUN_a00e7e3e posts no
      // 0x10c during a sequence, and nothing posts it when it ends.
      fakeAsync((async) {
        final camera = _camera(async, _Recorder());
        camera.power.setWifiFromMenu(on: true);
        async.elapse(const Duration(seconds: 3));
        camera.properties.set(Gr2Property.selfTimer, 2);
        expect(camera.capture.shoot().accepted, isTrue);
        async.elapse(const Duration(milliseconds: 500));
        expect(camera.power.stationJoined('00:00:5E:00:53:02'), isTrue);
        async.elapse(const Duration(seconds: 3));
        expect(camera.storages.database.count, 1);
        expect(camera.capture.shoot().accepted, isTrue);
        async.elapse(const Duration(milliseconds: 500));
        expect(
          camera.properties.get(Gr2Property.shootingSequence),
          ShootingSequence.normal,
        );
        async.elapse(const Duration(seconds: 3));
        expect(camera.storages.database.count, 2);
        _close(camera, async);
      });
    });

    test('a station joining during a burst frame starts the web service '
        'when that frame ends', () {
      // research/protocol/gr2-connection.md §2.2: the gate FUN_a00c7640
      // holds the posted 0x10c until JOBID_CAPTURE_COMPLETED clears +0x220,
      // which is per picture, so the change does not wait for the burst.
      fakeAsync((async) {
        final camera = _camera(
          async,
          _Recorder(),
          initial: {Gr2Property.contMode: ContMode.continuous},
        );
        camera.power.setWifiFromMenu(on: true);
        async.elapse(const Duration(seconds: 3));
        expect(camera.power.webServiceRunning, isFalse);
        expect(camera.capture.shootStart().accepted, isTrue);
        var waited = 0;
        while (camera.properties.get(Gr2Property.captureStatus) != 1) {
          async.elapse(const Duration(milliseconds: 10));
          expect(waited++, lessThan(1000));
        }
        expect(camera.power.stationJoined('00:00:5E:00:53:02'), isTrue);
        expect(camera.power.webServiceRunning, isFalse);
        async.elapse(const Duration(milliseconds: 220));
        expect(camera.capture.busy, isTrue);
        expect(camera.power.webServiceRunning, isTrue);
        expect(camera.capture.shootFinish().accepted, isTrue);
        async.elapse(const Duration(seconds: 3));
        _close(camera, async);
      });
    });

    test('a card leaving during a capture lets a held station change '
        'run', () {
      // research/protocol/gr2-connection.md §2.2: the capture ends, so the
      // gate passes the held 0x10c; only held commands are dropped
      // \[design\].
      fakeAsync((async) {
        final camera = _camera(async, _Recorder());
        camera.storages.insertCard(StorageMedium(capacityBytes: 1 << 30));
        camera.power.setWifiFromMenu(on: true);
        async.elapse(const Duration(seconds: 3));
        expect(camera.capture.shoot().accepted, isTrue);
        var waited = 0;
        while (camera.properties.get(Gr2Property.captureStatus) != 1) {
          async.elapse(const Duration(milliseconds: 10));
          expect(waited++, lessThan(1000));
        }
        expect(camera.power.stationJoined('00:00:5E:00:53:02'), isTrue);
        expect(camera.power.webServiceRunning, isFalse);
        camera.storages.removeCard();
        async.elapse(Duration.zero);
        expect(camera.power.webServiceRunning, isTrue);
        _close(camera, async);
      });
    });
  });

  group('a system mode change', () {
    test('ends a queued capture before its exposure, with no picture', () {
      fakeAsync((async) {
        final (camera, changes, _) = _watched(async);
        expect(camera.capture.shoot(pos: 0x00500046).accepted, isTrue);
        async.elapse(const Duration(milliseconds: 200));
        camera.power.showPlayback();
        async.elapse(const Duration(seconds: 3));
        expect(changes, isEmpty);
        expect(camera.capture.focusLocked, isFalse);
        expect(camera.storages.database.count, 0);
        expect(camera.storages.internal.reservedBytes, 0);

        camera.power.showShooting();
        expect(camera.capture.shoot().accepted, isTrue);
        async.elapse(const Duration(seconds: 3));
        expect(camera.storages.database.count, 1);
        _close(camera, async);
      });
    });

    test('during a self-timer countdown stops it', () {
      fakeAsync((async) {
        const point = 0x00500046;
        final camera = _camera(async, _Recorder());
        final changes = <(bool, bool)>[];
        camera
          ..properties.set(Gr2Property.selfTimer, 2)
          ..capture.events.listen((e) {
            if (e is CameraChange) changes.add(_focusOf(camera));
          });
        expect(camera.capture.shoot(pos: point).accepted, isTrue);
        async.elapse(const Duration(milliseconds: 100));
        expect(
          camera.properties.get(Gr2Property.shootingSequence),
          ShootingSequence.selfTimer,
        );
        camera.power.showPlayback();
        expect(
          camera.properties.get(Gr2Property.shootingSequence),
          ShootingSequence.normal,
        );
        async.elapse(const Duration(seconds: 5));
        expect(changes, isEmpty);
        expect(camera.capture.focusLocked, isFalse);
        expect(camera.storages.database.count, 0);
        expect(camera.storages.internal.reservedBytes, 0);

        camera.power.showShooting();
        expect(camera.capture.shoot(pos: point).accepted, isTrue);
        async.elapse(const Duration(seconds: 5));
        expect(camera.storages.database.count, 1);
        expect(changes, [(true, true), (false, false)]);
        expect(
          camera.properties.get(Gr2Property.shootingSequence),
          ShootingSequence.normal,
        );
        _close(camera, async);
      });
    });
  });

  group('physical shutter keys', () {
    test('a half-press locks and letting go unlocks', () {
      fakeAsync((async) {
        final camera = _camera(async, _Recorder());
        camera.capture.shutterHalfPressed();
        async.elapse(const Duration(seconds: 1));
        expect(camera.capture.focused, isTrue);
        camera.capture.shutterReleased();
        async.elapse(Duration.zero);
        expect(camera.capture.focusLocked, isFalse);
        _close(camera, async);
      });
    });

    test('a full press takes a picture with the held lock', () {
      fakeAsync((async) {
        final (camera, changes, _) = _watched(async);
        camera.capture.shutterHalfPressed();
        async.elapse(const Duration(seconds: 1));
        camera.capture.shutterFullPressed();
        async.elapse(const Duration(seconds: 3));
        expect(camera.storages.database.count, 1);
        expect(changes, [(true, true), (false, false)]);
        _close(camera, async);
      });
    });
  });

  group('web commands in playback', () {
    test('a shoot switches to the shooting screen and takes its picture', () {
      fakeAsync((async) {
        final camera = _camera(async, _Recorder());
        camera.power.showPlayback();
        expect(camera.inPlayback, isTrue);
        expect(camera.capture.shoot().accepted, isTrue);
        async.elapse(const Duration(seconds: 3));
        expect(camera.systemMode, SystemMode.shooting);
        expect(camera.storages.database.count, 1);
        _close(camera, async);
      });
    });

    test('a lock switches to the shooting screen and locks', () {
      fakeAsync((async) {
        final camera = _camera(async, _Recorder());
        camera.power.showPlayback();
        expect(camera.capture.focusLock().accepted, isTrue);
        async.elapse(const Duration(seconds: 3));
        expect(camera.systemMode, SystemMode.shooting);
        expect(camera.properties.get(Gr2Property.threeAStatus), 1);
        _close(camera, async);
      });
    });

    test('a stop does not switch to the shooting screen', () {
      fakeAsync((async) {
        final camera = _camera(async, _Recorder());
        camera.power.showPlayback();
        camera.capture.post(IntMessage.captureStop);
        async.elapse(const Duration(seconds: 1));
        expect(camera.inPlayback, isTrue);
        _close(camera, async);
      });
    });

    test('an unlock in playback leaves a held lock', () {
      fakeAsync((async) {
        final camera = _camera(async, _Recorder());
        expect(camera.capture.focusLock().accepted, isTrue);
        async.elapse(const Duration(seconds: 1));
        expect(camera.capture.focusLocked, isTrue);
        camera.power.showPlayback();
        camera.capture.post(IntMessage.focusUnlock);
        async.elapse(const Duration(seconds: 1));
        expect(camera.inPlayback, isTrue);
        expect(camera.capture.focusLocked, isTrue);
        _close(camera, async);
      });
    });
  });
}
