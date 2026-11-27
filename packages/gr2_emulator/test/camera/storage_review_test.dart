import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:gr2_emulator/src/camera/camera.dart';
import 'package:gr2_emulator/src/camera/card.dart';
import 'package:gr2_emulator/src/camera/change.dart';
import 'package:gr2_emulator/src/camera/options.dart';
import 'package:gr2_emulator/src/camera/property.dart';
import 'package:gr2_emulator/src/card_content/card_content.dart';
import 'package:test/test.dart';

const _options = CameraOptions(
  focusDuration: Duration.zero,
  shutterLag: Duration.zero,
  mountDuration: Duration.zero,
  jpegFrameBytes: 100,
  dngFrameBytes: 200,
);

Gr2Camera _camera(FakeAsync async, {CameraOptions options = _options}) =>
    Gr2Camera(
      recorder: const GeneratedCaptureRecorder(),
      options: options,
      clock: async.getClock(DateTime(2020, 1, 2)).now,
      elapsedClock: () => async.elapsed,
    );

void _close(Gr2Camera camera, FakeAsync async) {
  unawaited(camera.dispose());
  async.flushMicrotasks();
  expect(async.pendingTimers, isEmpty);
}

void main() {
  test('one-frame burst reserves at acceptance, not delayed registration', () {
    fakeAsync((async) {
      final camera = _camera(async);
      final card = StorageMedium(capacityBytes: 100);
      camera.storages.insertCard(card);
      camera.properties.set(Gr2Property.contMode, ContMode.continuous);
      async.elapse(Duration.zero);
      final stored = <StorageChange>[];
      camera.changes.listen((event) {
        if (event is StorageChange) stored.add(event);
      });
      camera.capture.shootStart();
      async.elapse(Duration.zero);
      expect(card.reservedBytes, 100);
      expect(card.usedBytes, 0);
      expect(camera.storages.remainingFrames, 0);
      async.elapse(const Duration(milliseconds: 750));
      expect(card.database.count, 0);
      async.elapse(const Duration(seconds: 2));
      expect(card.database.count, 1);
      expect(card.usedBytes, 100);
      expect(card.reservedBytes, 0);
      expect(stored, hasLength(1));
      _close(camera, async);
    });
  });

  for (final pendingStore in [false, true]) {
    test('abort releases claim with pendingStore=$pendingStore', () {
      fakeAsync((async) {
        final camera = _camera(async);
        final card = StorageMedium(capacityBytes: 100);
        camera.storages.insertCard(card);
        async.elapse(Duration.zero);
        camera.capture.shoot();
        async.elapse(Duration.zero);
        if (pendingStore) async.elapse(const Duration(milliseconds: 200));
        camera.capture.abort();
        expect(card.reservedBytes, 0);
        expect(camera.storages.remainingFrames, 1);
        async.elapse(const Duration(seconds: 2));
        expect(card.database.count, 0);
        camera.capture.shoot();
        async.elapse(const Duration(seconds: 1));
        expect(card.database.count, 1);
        _close(camera, async);
      });
    });
  }

  for (final remove in [false, true]) {
    test('card replacement/removal releases pending stores: $remove', () {
      fakeAsync((async) {
        final camera = _camera(async);
        final old = StorageMedium(capacityBytes: 100);
        camera.storages.insertCard(old);
        async.elapse(Duration.zero);
        camera.capture.shoot();
        async.elapse(const Duration(milliseconds: 200));
        if (remove) {
          camera.storages.removeCard();
        } else {
          camera.storages.insertCard(StorageMedium(capacityBytes: 100));
        }
        expect(old.reservedBytes, 0);
        camera.storages.insertCard(old);
        async.elapse(const Duration(seconds: 2));
        expect(old.database.count, 0);
        expect(old.usedBytes, 0);
        camera.capture.shoot();
        async.elapse(const Duration(seconds: 1));
        expect(old.database.count, 1);
        _close(camera, async);
      });
    });
  }

  for (final perFile in [false, true]) {
    test('RAW pair claims sum once; per-file events=$perFile', () {
      fakeAsync((async) {
        final camera = _camera(
          async,
          options: CameraOptions(
            focusDuration: Duration.zero,
            shutterLag: Duration.zero,
            mountDuration: Duration.zero,
            jpegFrameBytes: 100,
            dngFrameBytes: 200,
            storageEventPerFile: perFile,
          ),
        );
        final card = StorageMedium(capacityBytes: 300);
        camera.storages.insertCard(card);
        camera.properties
          ..set(Gr2Property.pictSize, PictSize.rawJpeg)
          ..set(Gr2Property.contMode, ContMode.continuous);
        async.elapse(Duration.zero);
        camera.capture.shootStart();
        async.elapse(Duration.zero);
        expect(card.reservedBytes, 300);
        expect(camera.storages.remainingFrames, 0);
        async.elapse(const Duration(seconds: 1));
        expect(card.usedBytes, perFile ? 100 : 300);
        expect(card.reservedBytes, perFile ? 200 : 0);
        async.elapse(const Duration(seconds: 1));
        expect(card.database.count, 1);
        expect(card.database.objects.single.imgs, 5);
        expect(card.usedBytes, 300);
        expect(card.reservedBytes, 0);
        _close(camera, async);
      });
    });
  }

  test('write protection after acceptance fails without registering', () {
    fakeAsync((async) {
      final camera = _camera(async);
      final card = StorageMedium(capacityBytes: 100);
      camera.storages.insertCard(card);
      async.elapse(Duration.zero);
      camera.capture.shoot();
      async.elapse(const Duration(milliseconds: 200));
      camera.storages.setCardWriteProtected(protected: true);
      async.elapse(const Duration(seconds: 1));
      expect(card.database.count, 0);
      expect(card.reservedBytes, 0);
      expect(card.usedBytes, 0);
      _close(camera, async);
    });
  });

  test('captures after a foreign directory go to the next RICOH one', () {
    fakeAsync((async) {
      final camera = _camera(async);
      final card = StorageMedium(capacityBytes: 10000);
      card.database.add(
        DcfObject(
          fileId: 100 << 16 | 1,
          dirSuffix: 'ABCDE',
          prefix: 'ABCD',
          imgs: DcfFileKind.jpeg.bit,
        ),
      );
      camera.storages.insertCard(card);
      async.elapse(Duration.zero);
      camera.capture.shoot();
      async.elapse(const Duration(seconds: 1));
      camera.capture.shoot();
      async.elapse(const Duration(seconds: 1));
      final database = camera.storages.database;
      final rows = camera.storages.list();
      expect(rows.map((row) => row.dirSuffix), ['ABCDE', 'RICOH', 'RICOH']);
      expect(rows.map((row) => row.fileId), [
        100 << 16 | 1,
        101 << 16 | 2,
        101 << 16 | 3,
      ]);
      expect(rows.skip(1).map((row) => row.prefix), ['R001', 'R001']);
      for (final row in rows) {
        expect(
          database.byName(
            dirNumber: row.dirNumber,
            dirSuffix: row.dirSuffix,
            prefix: row.prefix,
            fileNumber: row.fileNumber,
            kind: DcfFileKind.jpeg,
          ),
          same(row),
        );
      }
      _close(camera, async);
    });
  });
}
