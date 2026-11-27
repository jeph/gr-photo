import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:gr2_emulator/src/camera/camera.dart';
import 'package:gr2_emulator/src/camera/capture.dart';
import 'package:gr2_emulator/src/camera/card.dart';
import 'package:gr2_emulator/src/camera/options.dart';
import 'package:gr2_emulator/src/camera/property.dart';
import 'package:gr2_emulator/src/card_content/card_content.dart';
import 'package:gr2_emulator/src/media/media.dart' as media;
import 'package:test/test.dart';

class _Recorder implements CaptureRecorder {
  final jobs = <CaptureJob>[];
  final generated = const GeneratedCaptureRecorder(
    options: media.MediaOptions(
      fullSizeDivisor: 64,
      viewLongEdge: 32,
      movieViewLongEdge: 32,
      thumbnailWidth: 16,
      thumbnailHeight: 16,
    ),
  );

  @override
  DcfMetadata metadata(CaptureJob job) {
    jobs.add(job);
    return generated.metadata(job);
  }

  @override
  DcfByteSource file(CaptureJob job, DcfFileKind kind, DcfMetadata metadata) =>
      generated.file(job, kind, metadata);
}

Gr2Camera _camera(
  FakeAsync async,
  _Recorder recorder, {
  Duration storeDuration = const Duration(milliseconds: 800),
}) => Gr2Camera(
  recorder: recorder,
  options: CameraOptions(
    focusDuration: Duration.zero,
    shutterLag: Duration.zero,
    mountDuration: Duration.zero,
    storeDuration: storeDuration,
    jpegFrameBytes: 100,
    movieBytesPerSecond: 1000,
  ),
  clock: async.getClock(DateTime(2020, 1, 2)).now,
  elapsedClock: () => async.elapsed,
);

void _close(Gr2Camera camera, FakeAsync async) {
  unawaited(camera.dispose());
  async.flushMicrotasks();
  expect(async.pendingTimers, isEmpty);
}

void main() {
  for (final milliseconds in [125, 375]) {
    test('subsecond bulb retains $milliseconds ms in generated EXIF', () {
      fakeAsync((async) {
        final recorder = _Recorder();
        final camera = _camera(async, recorder)..setModeDial(ShootingMode.m);
        camera.properties.set(Gr2Property.tv, TvValue.bulb);
        camera.capture.shootStart();
        async
          ..elapse(Duration.zero)
          ..elapse(Duration(milliseconds: milliseconds));
        camera.clock.set(DateTime(2016));
        camera.capture.shootFinish();
        async.elapse(Duration.zero);
        expect(
          recorder.jobs.single.exposure,
          Duration(milliseconds: milliseconds),
        );
        expect(recorder.jobs.single.time, DateTime.utc(2020, 1, 2));
        async.elapse(const Duration(seconds: 1));
        final object = camera.storages.database.objects.single;
        final source = object.files[DcfFileKind.jpeg]!;
        final metadata = media
            .readJpegMetadata(
              media.MemoryByteSource(source.read(0, source.length)),
            )
            .valueOrNull!;
        expect(metadata.tv, 10000 ~/ milliseconds);
        expect(camera.storages.active.usedBytes, 100);
        _close(camera, async);
      });
    });
  }

  test('backwards RTC cannot change movie frames or counted storage', () {
    fakeAsync((async) {
      final recorder = _Recorder();
      final camera = _camera(async, recorder)..setModeDial(ShootingMode.movie);
      camera.properties.set(Gr2Property.movieSize, 16 << 16 | 16);
      camera.capture.shootStart();
      async.elapse(const Duration(milliseconds: 250));
      camera.clock.set(DateTime(2016));
      async.elapse(const Duration(milliseconds: 250));
      camera.capture.shootFinish();
      async.elapse(Duration.zero);
      expect(recorder.jobs.single.exposure, const Duration(milliseconds: 500));
      expect(recorder.jobs.single.time, DateTime.utc(2020, 1, 2));
      expect(camera.storages.active.reservedBytes, 500);
      async.elapse(const Duration(seconds: 1));
      expect(camera.storages.database.objects, hasLength(1));
      expect(camera.storages.active.usedBytes, 500);
      expect(camera.storages.active.reservedBytes, 0);
      _close(camera, async);
    });
  });

  test('overlapping movie stores retain each immutable duration and cost', () {
    fakeAsync((async) {
      final recorder = _Recorder();
      final camera = _camera(
        async,
        recorder,
        storeDuration: const Duration(seconds: 10),
      )..setModeDial(ShootingMode.movie);
      camera.capture.shootStart();
      async.elapse(const Duration(milliseconds: 500));
      camera.capture.shootFinish();
      async.elapse(Duration.zero);
      camera.capture.shootStart();
      async.elapse(const Duration(milliseconds: 1250));
      camera.capture.shootFinish();
      async.elapse(Duration.zero);
      expect(recorder.jobs.map((job) => job.exposure), [
        const Duration(milliseconds: 500),
        const Duration(milliseconds: 1250),
      ]);
      expect(camera.storages.active.usedBytes, 0);
      expect(camera.storages.active.reservedBytes, 1750);
      async.elapse(const Duration(milliseconds: 8750));
      expect(camera.storages.active.usedBytes, 500);
      expect(camera.storages.active.reservedBytes, 1250);
      async.elapse(const Duration(milliseconds: 1250));
      expect(camera.storages.database.count, 2);
      expect(camera.storages.active.usedBytes, 1750);
      expect(camera.storages.active.reservedBytes, 0);
      _close(camera, async);
    });
  });

  test('movie exceeding capacity fails instead of overfilling the card', () {
    fakeAsync((async) {
      final recorder = _Recorder();
      final camera = _camera(async, recorder);
      final card = StorageMedium(capacityBytes: 1000);
      camera.storages.insertCard(card);
      camera.setModeDial(ShootingMode.movie);
      async.elapse(Duration.zero);
      camera.capture.shootStart();
      async.elapse(const Duration(milliseconds: 1500));
      camera.capture.shootFinish();
      async.elapse(const Duration(seconds: 1));
      expect(card.usedBytes, 0);
      expect(card.reservedBytes, 0);
      expect(card.database.count, 0);
      expect(recorder.jobs, isEmpty);
      _close(camera, async);
    });
  });

  // research/protocol/gr2-emulator.md §5: a recording that fills the
  // medium stops at its last one-second claim and keeps that length
  // [design]; the firmware stops while room remains (FUN_a029dcc6).
  test('movie filling the card stops and keeps its claimed length', () {
    fakeAsync((async) {
      final recorder = _Recorder();
      final camera = _camera(async, recorder);
      final card = StorageMedium(capacityBytes: 2500);
      camera.storages.insertCard(card);
      camera.setModeDial(ShootingMode.movie);
      async.elapse(Duration.zero);
      camera.capture.shootStart();
      async.elapse(const Duration(seconds: 10));
      expect(camera.capture.recording, isFalse);
      expect(recorder.jobs.single.exposure, const Duration(seconds: 2));
      expect(card.database.count, 1);
      expect(card.usedBytes, 2000);
      expect(card.reservedBytes, 0);
      _close(camera, async);
    });
  });
}
