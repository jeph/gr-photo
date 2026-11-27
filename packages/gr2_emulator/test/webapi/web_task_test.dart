import 'dart:async';
import 'dart:io';

import 'package:gr2_emulator/src/camera/camera.dart';
import 'package:gr2_emulator/src/camera/card.dart';
import 'package:gr2_emulator/src/camera/options.dart';
import 'package:gr2_emulator/src/card_content/card_content.dart';
import 'package:gr2_emulator/src/httpd/gr2_httpd.dart';
import 'package:gr2_emulator/src/httpd/httpd_trace.dart';
import 'package:gr2_emulator/src/httpd/web_app.dart';
import 'package:gr2_emulator/src/media/media.dart';
import 'package:gr2_emulator/src/webapi/web_api.dart';
import 'package:gr2_emulator/src/webapi/web_api_options.dart';
import 'package:test/test.dart';

import '../httpd/support.dart' show Client, get, page;

// The raw daemon composed with the real web API, camera and photo loader,
// seen through public routes (research/protocol/gr2-http-api.md §2.1).

const _tiny = MediaOptions(
  fullSizeDivisor: 128,
  viewLongEdge: 32,
  dngPreviewLongEdge: 32,
  movieViewLongEdge: 32,
  thumbnailWidth: 16,
  thumbnailHeight: 12,
);

/// The real web API with hooks at the task boundaries a test needs.
final class _Observed implements WebApp {
  new(this.api, this.camera);

  final Gr2WebApi api;
  final Gr2Camera camera;

  /// Takes the card out once a handler has posted its load.
  bool removeCardOnLoad = false;

  @override
  String get allowOrigin => api.allowOrigin;
  @override
  void attach(WebHost host) => api.attach(host);
  @override
  void connectionClosed(int connection) => api.connectionClosed(connection);

  @override
  WebAnswer handle(WebRequest request) {
    final answer = api.handle(request);
    if (answer is WebLoad && removeCardOnLoad) camera.storages.removeCard();
    return answer;
  }
}

final class _Fixture {
  new _(this.camera, this.api, this.app, this.daemon, this.events);

  final Gr2Camera camera;
  final Gr2WebApi api;
  final _Observed app;
  final Gr2Httpd daemon;
  final List<HttpdEvent> events;
  final _changed = StreamController<void>.broadcast();
  final _clients = <Client>[];

  static Future<_Fixture> start({required StorageMedium card}) async {
    final camera = Gr2Camera(
      recorder: const GeneratedCaptureRecorder(options: _tiny),
      options: const CameraOptions(mountDuration: Duration.zero),
      clock: () => DateTime(2026, 11, 19, 12),
    );
    camera.storages.insertCard(card);
    while (!camera.storages.databaseReady) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    final api = Gr2WebApi(
      camera,
      options: const WebApiOptions(
        media: _tiny,
        liveViewWidth: 16,
        liveViewHeight: 16,
      ),
    );
    final events = <HttpdEvent>[];
    late final _Fixture fixture;
    final daemon = Gr2Httpd(
      _Observed(api, camera),
      runsClock: false,
      trace: (event) {
        events.add(event);
        fixture._changed.add(null);
      },
    );
    fixture = _Fixture._(camera, api, daemon.app as _Observed, daemon, events);
    await daemon.start(InternetAddress.loopbackIPv4, 0);
    addTearDown(() async {
      for (final client in fixture._clients) {
        client.drop();
      }
      await daemon.stop();
      await api.close();
      await camera.dispose();
      await fixture._changed.close();
    });
    return fixture;
  }

  Future<void> until(bool Function() test) async {
    while (!test()) {
      await _changed.stream.first;
    }
  }

  int count(HttpdEventKind kind) => events.where((e) => e.kind == kind).length;

  Future<Client> connect() async {
    final before = count(HttpdEventKind.accepted);
    final client = await Client.connect(daemon.port);
    _clients.add(client);
    await until(() => count(HttpdEventKind.accepted) > before);
    return client;
  }

  (Object?, Object?) get counters => (api.state['images'], api.state['info']);
}

void main() {
  // FUN_a02b7d78 tests the path before any kind or size: a card taken out
  // after admission but before the initial load is -2, the 404 page, with
  // the transfer released.
  for (final info in [false, true]) {
    test('a card removed before the initial load is the 404 page; '
        'info=$info', () async {
      final card = StorageMedium(capacityBytes: 1 << 30);
      populateGeneratedCard(card, count: 1, options: _tiny);
      final f = await _Fixture.start(card: card);
      final row = f.camera.storages.database.objects.single;
      final kind = row.primaryKind;
      f.app.removeCardOnLoad = true;
      final c = await f.connect();
      c.send(
        get(
          '/v1/photos/${row.dirName}/${row.fileName(kind)}'
          '${info ? '/info' : ''}',
          version: 'HTTP/1.0',
        ),
      );
      expect(await c.untilEnded(), page('404 Not Found'));
      expect(f.camera.storages.card, isNull);
      await f.daemon.schedule(() {});
      expect(f.counters, (0, 0));
    });
  }
}
