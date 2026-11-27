import 'dart:async';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:gr2_emulator/src/camera/camera.dart';
import 'package:gr2_emulator/src/camera/card.dart';
import 'package:gr2_emulator/src/camera/property.dart';
import 'package:gr2_emulator/src/card_content/card_content.dart';
import 'package:gr2_emulator/src/httpd/web_app.dart';
import 'package:gr2_emulator/src/media/media_options.dart';
import 'package:gr2_emulator/src/webapi/web_api.dart';
import 'package:gr2_emulator/src/webapi/web_api_options.dart';
import 'package:test/test.dart';

const _media = MediaOptions(fullSizeDivisor: 128);

final class _Loader {
  new(this.async) {
    populateGeneratedCard(camera.storages.internal, count: 1, options: _media);
    final row = camera.storages.database.objects.single;
    final file = row.files[DcfFileKind.jpeg]!;
    bytes = Uint8List(400000)..setAll(0, file.read(0, file.length));
    row.files[DcfFileKind.jpeg] = MemoryByteSource(bytes);
    path = '/v1/photos/${row.dirName}/${row.fileName(DcfFileKind.jpeg)}';
    api = Gr2WebApi(camera, options: const WebApiOptions(media: _media));
  }

  final FakeAsync async;
  final camera = Gr2Camera(recorder: const GeneratedCaptureRecorder());
  late final Gr2WebApi api;
  late final Uint8List bytes;
  late final String path;

  WebAnswer request(String uri, int connection, {bool deliver = true}) {
    final value = api.handle(
      WebRequest(
        connection: connection,
        method: WebMethod.get,
        uri: uri,
        body: Uint8List(0),
      ),
    );
    WebAnswer? answer = value;
    if (deliver && value is WebLoad) {
      answer = null;
      unawaited(value.loaded.then((delivery) => answer = delivery()));
    }
    if (deliver) {
      async.elapse(Duration.zero);
    } else {
      async.flushMicrotasks();
    }
    return answer!;
  }

  void piece(WebMedia media, {required bool completes}) {
    var completed = false;
    Uint8List? part;
    unawaited(
      Future<Uint8List>.sync(() => media.read(163840, 16)).then((value) {
        completed = true;
        part = value;
      }),
    );
    async.flushMicrotasks();
    expect(completed, completes);
    if (completes) expect(part, bytes.sublist(163840, 163856));
  }

  (Object?, Object?) get counters => (api.state['images'], api.state['info']);

  void dispose() {
    unawaited(api.close());
    unawaited(camera.dispose());
    async.flushMicrotasks();
  }
}

void main() {
  // FUN_a02b563e frees the six-slot loader table (FUN_a02bd9f8) and module
  // setup initializes it (FUN_a02bd054). The firmware's start
  // (FUN_a02b55f0) leaves it; the emulator runs the stop for a start too
  // [design] (research/protocol/gr2-http-api.md §2.1, §6.4).
  for (final transition in ['stop', 'dispose']) {
    test('$transition clears handles, counters and every loader slot', () {
      fakeAsync((async) {
        final f = _Loader(async);
        final old = <WebMedia>[
          for (var key = 0; key < 6; key++) f.request(f.path, key) as WebMedia,
        ];
        expect(f.counters, (6, 0));
        f
          ..piece(old.first, completes: true)
          ..request('/v1/photos', 20)
          ..request('/v1/liveview', 21)
          ..request('/v1/changes', 22);
        f.camera.properties.set(Gr2Property.webGps, 1);
        switch (transition) {
          case 'stop':
            f.api.reset();
          case 'dispose':
            unawaited(f.api.close());
            async.flushMicrotasks();
        }
        expect(f.counters, (0, 0));
        for (final handle in [
          'listConnection',
          'liveViewConnection',
          'changesConnection',
        ]) {
          expect(f.api.state[handle], isNull, reason: handle);
        }
        expect(f.camera.properties.get(Gr2Property.webGps), 0);
        for (final media in old) {
          f.piece(media, completes: false);
        }
        if (transition != 'dispose') {
          // Six new records can all take a real slot and read a later piece.
          for (var key = 10; key < 16; key++) {
            f.piece(f.request(f.path, key) as WebMedia, completes: true);
          }
        }
        f.dispose();
      });
    });
  }

  test('a service stop ends a pending load with nothing sent', () {
    fakeAsync((async) {
      final f = _Loader(async);
      final pending = f.request(f.path, 2, deliver: false) as WebLoad;
      f.api.reset();
      WebAnswer? answer;
      unawaited(pending.loaded.then((deliver) => answer = deliver()));
      async.elapse(Duration.zero);
      expect(answer, isA<WebHangUp>());
      expect(f.counters, (0, 0));
      f.dispose();
    });
  });
}
