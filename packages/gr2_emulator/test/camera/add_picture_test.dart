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

/// A camera whose empty internal memory has finished mounting, with the
/// `storage` changes it posts.
(Gr2Camera, _Recorder, List<StorageChange>) _camera(
  FakeAsync async, {
  CameraOptions options = const CameraOptions(),
  Map<Gr2Property, int> initial = const {},
  bool poweredOn = true,
}) {
  final recorder = _Recorder();
  final camera = Gr2Camera(
    recorder: recorder,
    options: options,
    initial: initial,
    poweredOn: poweredOn,
    clock: async.getClock(DateTime(2020)).now,
    elapsedClock: () => async.elapsed,
  );
  async.elapse(const Duration(seconds: 1));
  expect(camera.storages.databaseReady, isTrue);
  final stored = <StorageChange>[];
  camera.changes.listen((event) {
    if (event is StorageChange) stored.add(event);
  });
  return (camera, recorder, stored);
}

void _close(Gr2Camera camera, FakeAsync async) {
  unawaited(camera.dispose());
  async.flushMicrotasks();
  expect(async.pendingTimers, isEmpty);
}

void main() {
  test('stores one picture at once under the next name, with its storage '
      'change', () {
    fakeAsync((async) {
      final (camera, recorder, stored) = _camera(async);
      expect(camera.capture.addPicture(), isNull);
      final first = camera.storages.database.latest!;
      expect(first.dirName, '100RICOH');
      expect(first.fileName(DcfFileKind.jpeg), 'R0010001.JPG');
      expect(first.files[DcfFileKind.jpeg]!.read(0, 2), [1, 42]);
      expect(stored, hasLength(1));
      expect(recorder.jobs.single.kinds, [DcfFileKind.jpeg]);
      expect(recorder.jobs.single.time, DateTime.utc(2020, 1, 1, 0, 0, 1));
      expect(camera.storages.upperBound, 100 << 16 | 2);
      // 54 MB of internal memory in 8 MB frames: six, then five.
      expect(camera.properties.get(Gr2Property.remainingFrame), 5);
      expect(camera.capture.busy, isFalse);
      _close(camera, async);
    });
  });

  // research/protocol/gr2-http-api.md §6.1: only a stored picture writes
  // the list bound U (FUN_a02a4728); a mount keeps it and a power cycle
  // clears it.
  test('a card inserted after an internal picture lists files below U '
      'until a power cycle', () {
    fakeAsync((async) {
      final (camera, _, _) = _camera(async);
      expect(camera.capture.addPicture(), isNull);
      const below = 100 << 16 | 1;
      const above = 101 << 16 | 5;
      final card = StorageMedium(capacityBytes: 1 << 30);
      for (final id in [below, above]) {
        card.database.add(
          DcfObject(fileId: id, dirSuffix: 'RICOH', prefix: 'R001', imgs: 1),
        );
      }
      camera.storages.insertCard(card);
      async.elapse(const Duration(seconds: 1));
      expect(camera.storages.databaseReady, isTrue);
      expect(camera.storages.upperBound, 100 << 16 | 2);
      expect(camera.storages.list().map((o) => o.fileId), [below]);

      camera.power.powerOff();
      async.elapse(const Duration(seconds: 3));
      camera.power.powerOn();
      async.elapse(const Duration(seconds: 3));
      expect(camera.storages.upperBound, 0);
      expect(camera.storages.list().map((o) => o.fileId), [below, above]);
      _close(camera, async);
    });
  });

  test('two quick calls store two pictures', () {
    fakeAsync((async) {
      final (camera, _, stored) = _camera(async);
      expect(camera.capture.addPicture(), isNull);
      expect(camera.capture.addPicture(), isNull);
      expect(
        [
          for (final row in camera.storages.list())
            row.fileName(DcfFileKind.jpeg),
        ],
        ['R0010001.JPG', 'R0010002.JPG'],
      );
      expect(stored, hasLength(2));
      _close(camera, async);
    });
  });

  test('a RAW+JPEG format stores the pair under one number', () {
    for (final perFile in [false, true]) {
      fakeAsync((async) {
        final (camera, recorder, stored) = _camera(
          async,
          options: CameraOptions(storageEventPerFile: perFile),
          initial: {Gr2Property.pictSize: PictSize.rawJpeg},
        );
        expect(camera.capture.addPicture(), isNull);
        expect(camera.storages.database.count, 1);
        expect(camera.storages.database.latest!.imgs, 5);
        expect(recorder.jobs.single.kinds, [DcfFileKind.jpeg, DcfFileKind.dng]);
        expect(stored, hasLength(perFile ? 2 : 1), reason: 'per file $perFile');
        _close(camera, async);
      });
    }
  });

  test('works in playback and leaves the screen alone', () {
    fakeAsync((async) {
      final (camera, _, stored) = _camera(async);
      camera.power.showPlayback();
      expect(camera.capture.addPicture(), isNull);
      expect(camera.inPlayback, isTrue);
      expect(camera.storages.database.count, 1);
      expect(stored, hasLength(1));
      _close(camera, async);
    });
  });

  test('works in the movie screen and leaves the screen alone', () {
    fakeAsync((async) {
      final (camera, _, stored) = _camera(
        async,
        options: const CameraOptions(movieScreenIsMovieMode: true),
      );
      camera.setModeDial(ShootingMode.movie);
      expect(camera.properties.get(Gr2Property.systemMode), SystemMode.movie);
      expect(camera.capture.addPicture(), isNull);
      expect(camera.properties.get(Gr2Property.systemMode), SystemMode.movie);
      expect(camera.storages.database.count, 1);
      expect(stored, hasLength(1));
      _close(camera, async);
    });
  });

  test('leaves the shutter alone: the next self-timer shoot counts down', () {
    for (final screenTrip in [false, true]) {
      fakeAsync((async) {
        final (camera, _, _) = _camera(async);
        expect(camera.capture.addPicture(), isNull);
        // A lever left down would arm the self-timer at a mode change.
        if (screenTrip) {
          camera.power
            ..showPlayback()
            ..showShooting();
        }
        camera.properties.set(Gr2Property.selfTimer, 2);
        expect(camera.capture.shoot().accepted, isTrue);
        async.elapse(const Duration(milliseconds: 500));
        expect(
          camera.properties.get(Gr2Property.shootingSequence),
          ShootingSequence.selfTimer,
          reason: 'screen trip $screenTrip',
        );
        expect(camera.storages.database.count, 1);
        async.elapse(const Duration(seconds: 5));
        expect(camera.storages.database.count, 2);
        _close(camera, async);
      });
    }
  });

  test('is refused until a running capture has stored its files, then '
      'lists after it', () {
    fakeAsync((async) {
      final (camera, _, stored) = _camera(
        async,
        initial: {
          Gr2Property.shootingMode: ShootingMode.m,
          Gr2Property.tv: TvValue.bulb,
        },
      );
      expect(camera.capture.shootStart().accepted, isTrue);
      async.elapse(const Duration(seconds: 1));
      expect(camera.capture.busy, isTrue);
      expect(camera.capture.addPicture(), StoreRefusal.capturing);
      expect(camera.capture.busy, isTrue);
      expect(camera.capture.shootFinish().accepted, isTrue);
      async.elapse(const Duration(milliseconds: 100));
      expect(camera.capture.busy, isFalse);
      expect(camera.capture.addPicture(), StoreRefusal.capturing);
      expect(stored, isEmpty);
      async.elapse(const Duration(seconds: 1));
      expect(stored, hasLength(1));
      expect(camera.capture.addPicture(), isNull);
      expect(
        [for (final row in camera.storages.list()) row.fileId],
        [100 << 16 | 1, 100 << 16 | 2],
      );
      _close(camera, async);
    });
  });

  group('refuses and stores nothing', () {
    void expectRefused(
      Gr2Camera camera,
      List<StorageChange> stored,
      StoreRefusal refusal,
    ) {
      final latest = camera.storages.database.latestFileId;
      final count = camera.storages.database.count;
      expect(camera.capture.addPicture(), refusal);
      expect(camera.storages.database.latestFileId, latest);
      expect(camera.storages.database.count, count);
      expect(stored, isEmpty);
    }

    test('when the camera was switched off', () {
      fakeAsync((async) {
        final (camera, _, stored) = _camera(async);
        camera.power.powerOff();
        expectRefused(camera, stored, StoreRefusal.cameraOff);
        _close(camera, async);
      });
    });

    test('when the camera was never switched on', () {
      fakeAsync((async) {
        final (camera, _, stored) = _camera(async, poweredOn: false);
        expectRefused(camera, stored, StoreRefusal.cameraOff);
        _close(camera, async);
      });
    });

    test('while a card mounts', () {
      fakeAsync((async) {
        final (camera, _, stored) = _camera(async);
        camera.storages.insertCard(StorageMedium(capacityBytes: 1 << 30));
        expectRefused(camera, stored, StoreRefusal.notReady);
        _close(camera, async);
      });
    });

    test('on a write-protected card', () {
      fakeAsync((async) {
        final (camera, _, stored) = _camera(async);
        camera.storages.insertCard(
          StorageMedium(capacityBytes: 1 << 30)..writeProtected = true,
        );
        async.elapse(const Duration(seconds: 1));
        expectRefused(camera, stored, StoreRefusal.writeProtected);
        _close(camera, async);
      });
    });

    test('on a full medium', () {
      fakeAsync((async) {
        final (camera, _, stored) = _camera(async);
        final internal = camera.storages.internal;
        internal.usedBytes =
            internal.capacityBytes - const CameraOptions().jpegFrameBytes + 1;
        expectRefused(camera, stored, StoreRefusal.full);
        _close(camera, async);
      });
    });

    test('when the file numbers are used up', () {
      fakeAsync((async) {
        final (camera, _, stored) = _camera(async);
        camera.storages.database.latestFileId = DcfObject.lastFileId;
        expectRefused(camera, stored, StoreRefusal.numbersExhausted);
        _close(camera, async);
      });
    });
  });
}
