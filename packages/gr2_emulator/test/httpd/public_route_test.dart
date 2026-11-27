import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:gr2_emulator/src/camera/camera.dart';
import 'package:gr2_emulator/src/camera/card.dart';
import 'package:gr2_emulator/src/card_content/card_content.dart';
import 'package:gr2_emulator/src/httpd/gr2_httpd.dart';
import 'package:gr2_emulator/src/httpd/httpd_trace.dart';
import 'package:gr2_emulator/src/media/media.dart' hide MemoryByteSource;
import 'package:gr2_emulator/src/webapi/web_api.dart';
import 'package:gr2_emulator/src/webapi/web_api_options.dart';
import 'package:test/test.dart';

import 'support.dart';

/// The daemon composed with the real web API, camera and photo loader.
final class _Composed {
  new _(this.camera, this.api, this.daemon, this.events, this._changed);

  /// Composes the real web API.
  static Future<_Composed> start() async {
    const tiny = MediaOptions(
      fullSizeDivisor: 128,
      viewLongEdge: 32,
      dngPreviewLongEdge: 32,
      movieViewLongEdge: 32,
      thumbnailWidth: 16,
      thumbnailHeight: 12,
    );
    final camera = Gr2Camera(
      recorder: const GeneratedCaptureRecorder(options: tiny),
      clock: () => DateTime(2026, 11, 19, 12),
    );
    // No poll may add a notification of its own.
    camera.poller.stop();
    populateGeneratedCard(camera.storages.internal, count: 1, options: tiny);
    final api = Gr2WebApi(camera, options: const WebApiOptions(media: tiny));
    final events = <HttpdEvent>[];
    final changed = StreamController<void>.broadcast();
    final daemon = Gr2Httpd(
      api,
      runsClock: false,
      trace: (event) {
        events.add(event);
        changed.add(null);
      },
    );
    final composed = _Composed._(camera, api, daemon, events, changed);
    addTearDown(() async {
      for (final c in composed._clients) {
        c.drop();
      }
      await daemon.stop();
      await api.close();
      await camera.dispose();
      await changed.close();
    });
    await daemon.start(InternetAddress.loopbackIPv4, 0);
    return composed;
  }

  final Gr2Camera camera;
  final Gr2WebApi api;
  final Gr2Httpd daemon;
  final List<HttpdEvent> events;
  final StreamController<void> _changed;
  final List<Client> _clients = [];

  Future<void> until(bool Function() condition) async {
    while (!condition()) {
      await _changed.stream.first;
    }
  }

  int _count(bool Function(HttpdEvent event) test) => events.where(test).length;

  Future<Client> connect() async {
    bool accepted(HttpdEvent e) => e.kind == HttpdEventKind.accepted;
    final before = _count(accepted);
    final c = await Client.connect(daemon.port);
    _clients.add(c);
    await until(() => _count(accepted) > before);
    return c;
  }

  /// Sends [request] for [uri] on [c] and waits until it is parsed.
  Future<void> send(Client c, String request, String uri) async {
    bool parsed(HttpdEvent e) => e.uri == uri;
    final before = _count(parsed);
    c.send(request);
    await until(() => _count(parsed) > before);
  }

  /// A completed 404 request: an event-loop and socket barrier that does
  /// not use the web task.
  Future<void> barrier() async {
    final c = await connect();
    c.send('GET /missing HTTP/1.0\r\n\r\n');
    expect(await c.untilEnded(), page('404 Not Found'));
  }
}

void main() {
  // FUN_a02b5790 compares a released record with the live view, list
  // and changes handles only. A live view or changes record that a newer
  // one replaced matches none, so while a transfer is counted its release
  // lowers the info counter; the next lone /info then brings both
  // counters to zero and FUN_a02b57ee drops its result.
  for (final stream in ['/v1/liveview', '/v1/display', '/v1/changes']) {
    for (final counted in [true, false]) {
      test(
        'a replaced $stream ${counted ? 'while' : 'unless'} a transfer is '
        'counted ${counted ? 'silences' : 'leaves'} the next /info',
        () async {
          final d = await _Composed.start();
          final row = d.camera.storages.database.objects.single;
          final source = row.files[DcfFileKind.jpeg]!;
          final photo =
              '/v1/photos/${row.dirName}/${row.fileName(DcfFileKind.jpeg)}';
          (int, int) counters() =>
              (d.api.state['images']! as int, d.api.state['info']! as int);
          final first = await d.connect();
          await d.send(first, get(stream), stream);
          await d.daemon.schedule(() {});
          final download = await d.connect();
          if (counted) {
            download.send(get(photo));
            final block = apiBlock(source.length, 'image/jpeg');
            await download.untilLength(block.length + source.length);
          }
          final second = await d.connect();
          await d.send(second, get(stream), stream);
          await first.untilEnded();
          await d.daemon.schedule(() {});
          expect(counters(), counted ? (1, -1) : (0, 0));
          download.drop();
          await d.until(() => d.daemon.connections == 1);
          await d.daemon.schedule(() {});
          expect(counters(), counted ? (0, -1) : (0, 0));
          final info = await d.connect();
          await d.send(
            info,
            get('$photo/info', headers: 'Connection: close\r\n'),
            '$photo/info',
          );
          await d.daemon.schedule(() {});
          await Future<void>.delayed(Duration.zero);
          await d.daemon.schedule(() {});
          await d.barrier();
          if (counted) {
            expect(counters(), (0, 0));
            expect(info.text, isEmpty);
            expect(info.ended, isFalse);
          } else {
            expect(await info.untilEnded(), startsWith('HTTP/1.1 200 OK\r\n'));
          }
        },
      );
    }
  }

  // Loader slots are keyed by the host info record, which FUN_a02bb9f8
  // hands out first-free. An /info closed at counters 0/0 leaves its slot;
  // the next download gets the same record and FUN_a02bd964 finds that
  // slot first, so the download stops after its first 163,840 bytes, and
  // its close frees the stale info slot (FUN_a02bd998).
  test('a stale loader slot stops the next download on its record', () async {
    final d = await _Composed.start();
    final row = d.camera.storages.database.objects.single;
    final file = row.files[DcfFileKind.jpeg]!;
    final bytes = Uint8List(400000)..setAll(0, file.read(0, file.length));
    row.files[DcfFileKind.jpeg] = MemoryByteSource(bytes);
    final photo = '/v1/photos/${row.dirName}/${row.fileName(DcfFileKind.jpeg)}';
    final block = apiBlock(bytes.length, 'image/jpeg');
    (int, int) counters() =>
        (d.api.state['images']! as int, d.api.state['info']! as int);
    // A connection that waits for its answer or its next piece notices no
    // hang-up; the busy timeout ends it.
    Future<void> closed(Client c, {bool waiting = false}) async {
      final before = d.daemon.connections;
      c.drop();
      if (waiting) d.daemon.advance(86401);
      await d.until(() => d.daemon.connections < before);
      await d.daemon.schedule(() {});
    }

    final kept = await d.connect();
    kept.send(get(photo));
    await kept.untilLength(block.length + bytes.length);
    final missing = await d.connect();
    missing.send(
      get('/v1/photos/100RICOH/R0019999.JPG', headers: 'Connection: close\r\n'),
    );
    expect(await missing.untilEnded(), page('404 Not Found'));
    await d.daemon.schedule(() {});
    expect(counters(), (1, -1));
    await closed(kept);
    expect(counters(), (0, -1));
    final info = await d.connect();
    await d.send(info, get('$photo/info'), '$photo/info');
    await d.daemon.schedule(() {});
    await Future<void>.delayed(Duration.zero);
    await d.daemon.schedule(() {});
    await d.barrier();
    expect(info.text, isEmpty, reason: 'both counters were zero');
    await closed(info, waiting: true);
    expect(counters(), (0, 0));
    final next = await d.connect();
    next.send(get(photo));
    await next.untilLength(block.length + 163840);
    await d.daemon.schedule(() {});
    await d.barrier();
    expect(next.length, block.length + 163840);
    expect(counters(), (1, 0));
    await closed(next, waiting: true);
    expect(counters(), (1, -1));
  });
}
