import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:gr2_emulator/src/camera/camera.dart';
import 'package:gr2_emulator/src/camera/capture.dart';
import 'package:gr2_emulator/src/camera/card.dart';
import 'package:gr2_emulator/src/camera/change.dart';
import 'package:gr2_emulator/src/camera/options.dart';
import 'package:gr2_emulator/src/camera/property.dart';
import 'package:gr2_emulator/src/httpd/web_app.dart';
import 'package:gr2_emulator/src/webapi/web_api.dart';
import 'package:test/test.dart';

const _storageLine = '{"errCode": 200,"errMsg": "OK","changed": "storage"}\n';

// Test-only media bytes and injected preparation/file errors.
class _Recorder implements CaptureRecorder {
  new({this.failKind, this.failMetadata = false});

  final DcfFileKind? failKind;
  final bool failMetadata;

  @override
  DcfMetadata metadata(CaptureJob job) {
    if (failMetadata) throw const StorageWriteException();
    return const DcfMetadata();
  }

  @override
  DcfByteSource file(CaptureJob job, DcfFileKind kind, DcfMetadata metadata) {
    if (kind == failKind) throw const StorageWriteException();
    return MemoryByteSource(Uint8List.fromList([kind.bit, 42]));
  }
}

class _Rig {
  new(
    this.async, {
    bool perFile = false,
    Duration shutterLag = Duration.zero,
    _Recorder? recorder,
  }) {
    camera = Gr2Camera(
      recorder: recorder ?? _Recorder(),
      clock: async.getClock(DateTime(2020)).now,
      elapsedClock: () => async.elapsed,
      options: CameraOptions(
        mountDuration: Duration.zero,
        focusDuration: Duration.zero,
        shutterLag: shutterLag,
        exposureDuration: const Duration(milliseconds: 10),
        storeDuration: const Duration(seconds: 2),
        jpegFrameBytes: 100,
        dngFrameBytes: 200,
        movieBytesPerSecond: 100,
        storageEventPerFile: perFile,
      ),
    );
    camera.storages.insertCard(card);
    async.elapse(Duration.zero);
    api = Gr2WebApi(camera);
    camera.changes.listen((event) {
      if (event is StorageChange) completions.add(event);
    });
  }

  final FakeAsync async;
  late final Gr2Camera camera;
  late final Gr2WebApi api;
  final card = StorageMedium(capacityBytes: 1000);
  final completions = <StorageChange>[];
  final lines = <String>[];

  WebAnswer request(String uri, {WebMethod method = WebMethod.get}) {
    final answer = api.handle(
      WebRequest(
        connection: uri == '/v1/changes' ? 1 : 2,
        method: method,
        uri: uri,
        body: Uint8List(0),
      ),
    );
    async.flushMicrotasks();
    return answer;
  }

  Map<String, dynamic> json(String uri, {WebMethod method = WebMethod.get}) =>
      jsonDecode((request(uri, method: method) as WebJson).text)
          as Map<String, dynamic>;

  bool get captured => json('/v1/props')['captured'] as bool;

  List<String> get storageLines =>
      lines.where((line) => line.contains('"changed": "storage"')).toList();

  void registerChanges() {
    final answer = request('/v1/changes') as WebChanges;
    answer.messages.listen(lines.add);
    async.flushMicrotasks();
  }

  void shoot() {
    final answer = json('/v1/camera/shoot', method: WebMethod.post);
    expect(answer['errCode'], 200);
    expect(answer['captured'], isFalse);
    async.elapse(const Duration(milliseconds: 20));
  }

  void expectIdleStorage({required int rows, required int bytes}) {
    expect(card.database.count, rows);
    expect(card.usedBytes, bytes);
    expect(card.reservedBytes, 0);
    expect(card.freeBytes, card.capacityBytes - bytes);
  }

  void close() {
    unawaited(api.close());
    unawaited(camera.dispose());
    async.flushMicrotasks();
    expect(async.pendingTimers, isEmpty);
  }
}

void main() {
  for (final registered in [false, true]) {
    for (final protect in [false, true]) {
      test('completed still write sets props captured: '
          'protected=$protect, changes=$registered', () {
        fakeAsync((async) {
          final rig = _Rig(async);
          if (registered) rig.registerChanges();
          expect(rig.captured, isFalse);
          rig.shoot();
          expect(rig.captured, isFalse);
          expect(rig.completions, isEmpty);
          // The retained card-protect control calls this method. Reading
          // a physical card's switch live is not claimed by this fake.
          if (protect) {
            rig.camera.storages.setCardWriteProtected(protected: true);
          }
          async.elapse(const Duration(seconds: 2));

          expect(rig.captured, isTrue);
          expect(rig.completions, hasLength(1));
          expect(rig.storageLines, registered ? [_storageLine] : isEmpty);
          rig.expectIdleStorage(
            rows: protect ? 0 : 1,
            bytes: protect ? 0 : 100,
          );
          if (!registered) {
            rig.registerChanges();
            async.elapse(Duration.zero);
            expect(rig.storageLines, isEmpty);
            expect(rig.captured, isTrue);
          }
          rig.close();
        });
      });
    }
  }

  for (final perFile in [false, true]) {
    test('RAW pair successful completions follow per-file=$perFile', () {
      fakeAsync((async) {
        final rig = _Rig(async, perFile: perFile)..registerChanges();
        rig.camera.properties.set(Gr2Property.pictSize, PictSize.rawJpeg);
        rig.shoot();
        async.elapse(const Duration(seconds: 5));
        rig.expectIdleStorage(rows: 1, bytes: 300);
        expect(rig.card.database.objects.single.imgs, 5);
        expect(rig.completions, hasLength(perFile ? 2 : 1));
        expect(rig.storageLines, List.filled(perFile ? 2 : 1, _storageLine));
        expect(rig.captured, isTrue);
        rig.close();
      });
    });

    test('RAW pair first-file failure reports once and cancels the rest: '
        'per-file=$perFile', () {
      fakeAsync((async) {
        final rig = _Rig(async, perFile: perFile)..registerChanges();
        rig.camera.properties.set(Gr2Property.pictSize, PictSize.rawJpeg);
        rig.shoot();
        rig.camera.storages.setCardWriteProtected(protected: true);
        async.elapse(const Duration(seconds: 5));
        rig.expectIdleStorage(rows: 0, bytes: 0);
        expect(rig.completions, hasLength(1));
        expect(rig.storageLines, [_storageLine]);
        expect(rig.captured, isTrue);
        rig.close();
      });
    });

    test(
      'RAW pair second-file failure retains only JPEG: per-file=$perFile',
      () {
        fakeAsync((async) {
          final rig = _Rig(
            async,
            perFile: perFile,
            recorder: _Recorder(failKind: DcfFileKind.dng),
          )..registerChanges();
          rig.camera.properties.set(Gr2Property.pictSize, PictSize.rawJpeg);
          rig.shoot();
          async.elapse(const Duration(seconds: 5));
          rig.expectIdleStorage(rows: 1, bytes: 100);
          final object = rig.card.database.objects.single;
          expect(object.imgs, DcfFileKind.jpeg.bit);
          expect(rig.completions, hasLength(perFile ? 2 : 1));
          expect(rig.storageLines, List.filled(perFile ? 2 : 1, _storageLine));
          expect(rig.captured, isTrue);
          rig.close();
        });
      },
    );
  }

  test('admission refusal is not a completed write', () {
    fakeAsync((async) {
      final rig = _Rig(async)..registerChanges();
      rig.camera.storages.setCardWriteProtected(protected: true);
      rig.shoot();
      async.elapse(const Duration(seconds: 5));
      rig.expectIdleStorage(rows: 0, bytes: 0);
      expect(rig.completions, isEmpty);
      expect(rig.storageLines, isEmpty);
      expect(rig.captured, isFalse);
      rig.close();
    });
  });

  test('mode cancellation before exposure never reaches the writer', () {
    fakeAsync((async) {
      final rig = _Rig(async, shutterLag: const Duration(seconds: 2))
        ..registerChanges()
        ..shoot();
      expect(rig.card.reservedBytes, 100);
      rig.camera.power.showPlayback();
      async.elapse(const Duration(seconds: 5));
      rig.expectIdleStorage(rows: 0, bytes: 0);
      expect(rig.completions, isEmpty);
      expect(rig.storageLines, isEmpty);
      expect(rig.captured, isFalse);
      rig.close();
    });
  });

  test(
    'metadata preparation failure before the writer emits no completion',
    () {
      fakeAsync((async) {
        final rig = _Rig(async, recorder: _Recorder(failMetadata: true))
          ..registerChanges()
          ..shoot();
        async.elapse(const Duration(seconds: 5));
        rig.expectIdleStorage(rows: 0, bytes: 0);
        expect(rig.completions, isEmpty);
        expect(rig.storageLines, isEmpty);
        expect(rig.captured, isFalse);
        rig.close();
      });
    },
  );

  for (final protect in [false, true]) {
    test('movie completion keeps the existing policy: protected=$protect', () {
      fakeAsync((async) {
        final rig = _Rig(async)..registerChanges();
        rig.camera.setModeDial(ShootingMode.movie);
        expect(
          rig.json('/v1/camera/shoot/start', method: WebMethod.post)['errCode'],
          200,
        );
        async.elapse(const Duration(seconds: 1));
        expect(rig.camera.capture.recording, isTrue);
        expect(
          rig.json(
            '/v1/camera/shoot/finish',
            method: WebMethod.post,
          )['errCode'],
          200,
        );
        async.elapse(Duration.zero);
        if (protect) {
          rig.camera.storages.setCardWriteProtected(protected: true);
        }
        async.elapse(const Duration(seconds: 3));
        // The failed-still trace does not establish movie-failure behavior.
        rig.expectIdleStorage(rows: protect ? 0 : 1, bytes: protect ? 0 : 100);
        expect(rig.completions, hasLength(protect ? 0 : 1));
        expect(rig.storageLines, protect ? isEmpty : [_storageLine]);
        expect(rig.captured, !protect);
        rig.close();
      });
    });
  }
}
