import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:gr2_emulator/src/httpd/http_texts.dart';
import 'package:gr2_emulator/src/httpd/httpd_options.dart';
import 'package:gr2_emulator/src/httpd/httpd_trace.dart';
import 'package:gr2_emulator/src/httpd/web_app.dart';
import 'package:test/test.dart';

import 'support.dart';

// A completed 404 request is an event-loop/socket barrier independent of
// the web task. It never uses elapsed time to infer that work has run.
Future<void> transportBarrier(Harness h) async {
  expect(
    await h.exchange('GET /missing HTTP/1.0\r\n\r\n'),
    page('404 Not Found'),
  );
}

void main() {
  for (final announced in ['513', '4294967295', '-1']) {
    test('an announced length of $announced is the 500 page', () async {
      final h = await Harness.start();
      expect(
        await h.exchange(
          'POST /v1/ping HTTP/1.0\r\nContent-Length: $announced\r\n\r\nx',
        ),
        page('500 Internal Server Error'),
      );
      expect(h.app.requests, isEmpty);
    });
  }

  for (final key in [false, true]) {
    test('more body than the buffer holds is the 500 page, key=$key', () async {
      final h = await Harness.start();
      expect(
        await h.exchange(
          'POST /v1/ping HTTP/1.0\r\nContent-Length: 0\r\n'
          '${key ? 'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n' : ''}'
          '\r\n${'x' * 513}',
        ),
        page('500 Internal Server Error'),
      );
      expect(h.app.requests, isEmpty);
    });
  }

  for (final rest in [12, 13]) {
    test('a later segment of $rest bytes after 500 '
        '${rest == 12 ? 'fills' : 'overflows'} the buffer', () async {
      final h = await Harness.start();
      final c = await h.admitted();
      c.send(
        'POST /v1/ping HTTP/1.0\r\n'
        'Content-Length: 512\r\n\r\n${'x' * 500}',
      );
      await h.until(
        () => h.events.any((e) => e.kind == HttpdEventKind.request),
      );
      await transportBarrier(h);
      expect(c.bytes, isEmpty);
      c.send('y' * rest);
      if (rest == 12) {
        expect(await c.untilEnded(), okAnswer);
        expect(h.app.requests.single.body.length, 512);
      } else {
        expect(await c.untilEnded(), page('500 Internal Server Error'));
        expect(h.app.requests, isEmpty);
      }
    });
  }

  test('exact body capacity is accepted', () async {
    final h = await Harness.start();
    expect(
      await h.exchange(
        'POST /v1/ping HTTP/1.0\r\n'
        'Content-Length: 512\r\n\r\n${'x' * 512}',
      ),
      okAnswer,
    );
    expect(h.app.requests.single.body.length, 512);
  });

  // A media read runs outside the web API task (FUN_a02bd964): while the
  // loader works, another request is answered.
  test('a media read waits outside the task', () async {
    final h = await Harness.start(
      options: const Gr2HttpdOptions(mediaPieceSize: 1),
    );
    final loading = Completer<void>();
    final loaded = Completer<Uint8List>();
    final reads = <int>[];
    h.app.onRequest = (request) {
      if (request.uri == '/v1/ping') return const WebJson(okLine);
      return WebMedia(
        type: WebMediaType.jpeg,
        length: 3,
        first: Uint8List.fromList([65]),
        read: (offset, length) {
          reads.add(offset);
          if (offset == 1) {
            loading.complete();
            return loaded.future;
          }
          return Uint8List.fromList([offset + 65]);
        },
      );
    };
    final media = await h.admitted();
    media.send(get('/v1/media', version: 'HTTP/1.0'));
    await loading.future;
    final prefix = '${apiBlock(3, 'image/jpeg')}A';
    await media.untilLength(prefix.length);
    expect(await h.exchange(get('/v1/ping', version: 'HTTP/1.0')), okAnswer);
    expect(media.text, prefix);
    expect(reads, [1]);
    loaded.complete(Uint8List.fromList([66]));
    expect(await media.untilEnded(), '${apiBlock(3, 'image/jpeg')}ABC');
    expect(reads, [1, 2]);
  });

  // A frame wait runs outside the web API task \[design\]: while the camera
  // has no frame yet, a turn of the task runs, another request is answered
  // and a notification goes out.
  for (final first in [true, false]) {
    test('a blocked ${first ? 'first' : 'next'} frame holds neither the '
        'task nor changes', () async {
      final h = await Harness.start();
      final messages = StreamController<String>(sync: true);
      final entered = Completer<void>();
      final release = Completer<Uint8List?>();
      var frames = 0;
      h.app.onRequest = (request) {
        if (request.uri == '/v1/changes') return WebChanges(messages.stream);
        if (request.uri == '/v1/ping') return const WebJson(okLine);
        return WebLiveView(() {
          frames++;
          if (!first && frames == 1) {
            return Future.syncValue(Uint8List.fromList([65]));
          }
          entered.complete();
          return release.future;
        });
      };
      final changes = await h.admitted();
      changes.send(get('/v1/changes'));
      await h.until(() => h.events.any((e) => e.note == 'changes'));
      final view = await h.admitted();
      view.send(get('/v1/liveview'));
      await entered.future;
      await h.httpd.schedule(() {});
      expect(await h.exchange(get('/v1/ping', version: 'HTTP/1.0')), okAnswer);
      messages.add('changed');
      await changes.untilLength(9);
      expect(changes.bytes, [129, 7, ...'changed'.codeUnits]);
      if (first) {
        expect(view.bytes, isEmpty);
      } else {
        final sent = '${latin1.decode(liveViewHeader())}A$liveViewTrailer';
        expect(await view.untilLength(sent.length), sent);
      }
      release.complete(null);
      await view.untilEnded();
      expect(frames, first ? 1 : 2);
      await h.httpd.stop();
      await messages.close();
    });
  }
}
