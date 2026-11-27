import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:gr2_emulator/src/httpd/gr2_httpd.dart';
import 'package:gr2_emulator/src/httpd/http_texts.dart';
import 'package:gr2_emulator/src/httpd/httpd_options.dart';
import 'package:gr2_emulator/src/httpd/httpd_trace.dart';
import 'package:gr2_emulator/src/httpd/web_app.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  test('a second web API request on a kept connection is hung up', () async {
    final h = await Harness.start();
    final c = await h.admitted();
    c.send(get('/v1/ping'));
    await c.untilLength(okAnswer.length);
    expect(c.ended, isFalse);
    c.send(get('/v1/ping'));
    expect(await c.untilEnded(), okAnswer);
    expect(h.app.requests, hasLength(1));
    expect(_closeNote(h, 1), 'second web API request');
    await h.httpd.schedule(() {});
    expect(h.app.closed, [h.app.requests.single.connection]);
    // The close freed the record, so the next request gets its position.
    expect(await h.exchange(get('/v1/ping', version: 'HTTP/1.0')), okAnswer);
    expect(h.app.requests.last.connection, h.app.requests.first.connection);
  });

  test('a close names a record position, whichever request holds it', () async {
    // FUN_a02b494a closes the connection the record at that position
    // points at now; a free position closes nothing.
    final h = await Harness.start();
    final first = await h.admitted();
    first.send(get('/v1/ping'));
    await first.untilLength(okAnswer.length);
    final position = h.app.requests.single.connection;
    unawaited(first.socket.close());
    await first.untilEnded();
    final later = await h.admitted();
    await h.until(() => h.httpd.connections == 1);
    [position, -1, 6].forEach(h.app.host!.close);
    expect(h.httpd.connections, 1);
    later.send(get('/v1/ping'));
    await later.untilLength(okAnswer.length);
    expect(h.app.requests.last.connection, position);
    h.app.host!.close(position);
    expect(await later.untilEnded(), okAnswer);
    expect(h.httpd.connections, 0);
  });

  test('the log reports each connection, request, answer and close', () async {
    final h = await Harness.start();
    final ping = get('/v1/ping', version: 'HTTP/1.0');
    final missing = get('/missing');
    await h.exchange(ping);
    await h.exchange(missing);
    await h.until(
      () => h.events.where((e) => e.kind == HttpdEventKind.closed).length == 2,
    );
    final remotes = h.events.map((e) => e.remote).toSet().toList();
    expect(remotes, hasLength(2));
    for (final remote in remotes) {
      expect(remote, matches(RegExp(r'^127\.0\.0\.1:\d+$')));
    }
    final notFound = page('404 Not Found');
    final first = '#1 ${remotes[0]}';
    final second = '#2 ${remotes[1]}';
    final pingIn = 'in=${ping.length}';
    final missingIn = 'in=${missing.length}';
    expect(h.events.map((e) => '$e'), [
      '$first accepted',
      '$first request GET /v1/ping [GET /v1/ping HTTP/1.0] $pingIn',
      '$first answer HTTP/1.1 200 OK [json] out=${okAnswer.length}',
      '$first closed [answered] $pingIn out=${okAnswer.length}',
      '$second accepted',
      '$second request GET /missing [GET /missing HTTP/1.1] $missingIn',
      '$second answer HTTP/1.1 404 Not Found [page] out=${notFound.length}',
      '$second closed [page sent] $missingIn out=${notFound.length}',
    ]);
    // A fault that belongs to no connection names socket 0 and no client.
    const fault = HttpdEvent(
      kind: HttpdEventKind.fault,
      socket: 0,
      remote: '',
      note: 'x',
    );
    expect('$fault', '#0  fault [x]');
  });

  test('a kept connection gets pages after its web API answer', () async {
    final h = await Harness.start();
    final c = await h.admitted();
    c.send(get('/v1/ping'));
    await c.untilLength(okAnswer.length);
    c.send(get('/missing'));
    expect(await c.untilEnded(), '$okAnswer${page('404 Not Found')}');
    expect(h.app.requests, hasLength(1));
  });

  test('unannounced body and ignored Expect reach the handler', () async {
    final h = await Harness.start();
    expect(
      await h.exchange(
        'POST /v1/ping HTTP/1.0\r\nExpect: 100-continue\r\n\r\necho=x',
      ),
      okAnswer,
    );
    expect(latin1.decode(h.app.requests.single.body), 'echo=x');
  });

  test('OPTIONS has its literal block and hang-up has no bytes', () async {
    final h = await Harness.start();
    h.app.onRequest = (_) => const WebOptions();
    expect(
      await h.exchange('OPTIONS /v1/params/camera HTTP/1.0\r\n\r\n'),
      'HTTP/1.1 200 OK\r\nServer: server\r\n$noCache'
      'Access-Control-Allow-Origin: $origin\r\n'
      'Access-Control-Allow-Methods: PUT\r\n'
      'Access-Control-Max-Age: 1728000\r\n'
      'Connection: close\r\nContent-Length:0\r\n\r\n',
    );
    h.app.onRequest = (_) => const WebHangUp();
    expect(await h.exchange(get('/v1/ping')), isEmpty);
  });

  test('no answer sends nothing and holds the slot busy', () async {
    final h = await Harness.start();
    final handled = Completer<void>();
    h.app.onRequest = (_) {
      handled.complete();
      return const WebNoAnswer();
    };
    final c = await h.admitted();
    c.send(get('/v1/photos/100RICOH/R0010001.JPG'));
    await handled.future;
    await pumpEventQueue();
    // Past the 10 s idle limit, far below the busy one.
    h.httpd.advance(30);
    await pumpEventQueue();
    expect(c.length, 0);
    expect(c.ended, isFalse);
    expect(h.httpd.connections, 1);
    expect(h.app.closed, isEmpty);
    // A client close is not looked at while the record waits; the busy
    // timeout releases the slot.
    await c.socket.close();
    await pumpEventQueue();
    expect(h.httpd.connections, 1);
    h.httpd.advance(86400);
    await h.until(() => h.httpd.connections == 0);
    expect(c.length, 0);
    expect(h.events.last.note, 'timed out');
    expect(h.app.closed, [h.app.requests.single.connection]);
  });

  // FUN_a02bb072 makes no receive or send in web API state 4 for any record
  // but a changes record: a reset while the request waits there is seen
  // only when a send fails, the web API hangs up or the busy timeout ends
  // the connection (research/protocol/gr2-http-api.md §2.1).
  group('a reset while a request waits in web API state 4', () {
    test('keeps a pending load until its answer fails to send', () async {
      final h = await Harness.start();
      final posted = Completer<void>();
      final result = Completer<WebAnswer>();
      h.app.onRequest = (_) {
        posted.complete();
        return WebLoad(
          result.future.then(
            (answer) =>
                () => answer,
          ),
        );
      };
      final c = await h.admitted();
      c.send(get('/v1/photos/100RICOH/R0010001.JPG'));
      await posted.future;
      await h.httpd.schedule(() {});
      resetSocket(c.socket);
      await _barrier(h);
      await _barrier(h);
      expect(h.httpd.connections, 1);
      expect(h.app.closed, isEmpty);
      result.complete(const WebJson(okLine));
      await h.until(() => h.httpd.connections == 0);
      expect(_closeNote(h, 1), 'send failed');
      await h.httpd.schedule(() {});
      expect(h.app.closed, [h.app.requests.single.connection]);
    });

    for (final end in ['busy timeout', 'hang-up']) {
      test('keeps an unanswered record until the $end', () async {
        final h = await Harness.start();
        final handled = Completer<void>();
        h.app.onRequest = (_) {
          handled.complete();
          return const WebNoAnswer();
        };
        final c = await h.admitted();
        c.send(get('/v1/photos/100RICOH/R0010001.JPG'));
        await handled.future;
        await h.httpd.schedule(() {});
        resetSocket(c.socket);
        await _barrier(h);
        await _barrier(h);
        expect(h.httpd.connections, 1);
        expect(h.app.closed, isEmpty);
        if (end == 'busy timeout') {
          h.httpd.advance(86400);
          expect(h.httpd.connections, 1);
          h.httpd.advance();
        } else {
          h.app.host!.close(h.app.requests.single.connection);
        }
        expect(h.httpd.connections, 0);
        expect(
          _closeNote(h, 1),
          end == 'hang-up' ? 'closed by the web API' : 'timed out',
        );
        await h.httpd.schedule(() {});
        expect(h.app.closed, [h.app.requests.single.connection]);
      });
    }
  });

  // FUN_a02c1004 returns -16 when recv gives 0; in web API state 1
  // FUN_a02bb072 turns every result but 0 or 0xec into -1, the 500 page
  // (research/protocol/gr2-http-api.md §2.1).
  test('a client close while the body arrives is the 500 page', () async {
    final h = await Harness.start();
    final c = await h.admitted();
    c.send(
      'POST /v1/ping HTTP/1.1\r\nHost: 192.168.0.1\r\n'
      'Content-Length: 8\r\n\r\nabcd',
    );
    await h.until(() => h.events.any((e) => e.kind == HttpdEventKind.request));
    unawaited(c.socket.close());
    expect(await c.untilEnded(), page('500 Internal Server Error'));
    expect(_closeNote(h, 1), 'page sent');
    await h.httpd.schedule(() {});
    expect(h.app.requests, isEmpty);
    expect(h.app.closed, isEmpty);
  });

  // FUN_a02c3682 applies the busy limit in every web API state but 0, so a
  // body still arriving (state 1) is kept past the 10 s idle limit
  // (research/protocol/gr2-http-api.md §2.1).
  test('a body still arriving is kept until the busy timeout', () async {
    final h = await Harness.start();
    final c = await h.admitted();
    c.send(
      'PUT /v1/params/camera HTTP/1.1\r\nHost: 192.168.0.1\r\n'
      'Content-Length: 8\r\n\r\nav=5',
    );
    await h.until(() => h.events.any((e) => e.kind == HttpdEventKind.request));
    h.httpd.advance(86400);
    expect(h.httpd.connections, 1);
    h.httpd.advance();
    expect(h.httpd.connections, 0);
    expect(_closeNote(h, 1), 'timed out');
    await h.httpd.schedule(() {});
    expect(h.app.requests, isEmpty);
  });

  // In web API state 4 FUN_a02bb072 ends a changes record only for a
  // receive whose first byte has the Close opcode; a FIN (-16) or a reset
  // (-14) is not looked at (research/protocol/gr2-http-api.md §10). The
  // connection keeps its slot and record until the web API hangs it up or
  // the busy timeout passes.
  group('a changes client that goes away without a Close frame', () {
    for (final how in ['half-closes', 'resets']) {
      for (final end in ['busy timeout', 'hang-up']) {
        test('and $how keeps its record until the $end', () async {
          final h = await Harness.start();
          final messages = StreamController<String>();
          addTearDown(messages.close);
          h.app.onRequest = (_) => WebChanges(messages.stream);
          final c = await h.admitted();
          c.send(get('/v1/changes'));
          await h.until(() => h.events.any((e) => e.note == 'changes'));
          if (how == 'half-closes') {
            unawaited(c.socket.close());
          } else {
            resetSocket(c.socket);
          }
          await _barrier(h);
          await _barrier(h);
          expect(h.httpd.connections, 1);
          expect(messages.hasListener, isTrue);
          expect(h.app.closed, isEmpty);
          // A notification still goes out on a half-closed connection; on
          // a reset one its failed send is not looked at (FUN_a02c1584).
          messages.add('changed');
          await _barrier(h);
          if (how == 'half-closes') {
            await c.untilLength(9);
            expect(c.bytes, [129, 7, ...'changed'.codeUnits]);
          }
          expect(h.httpd.connections, 1);
          if (end == 'busy timeout') {
            h.httpd.advance(86400);
            expect(h.httpd.connections, 1);
            h.httpd.advance();
          } else {
            h.app.host!.close(h.app.requests.single.connection);
          }
          expect(h.httpd.connections, 0);
          expect(
            _closeNote(h, 1),
            end == 'hang-up' ? 'closed by the web API' : 'timed out',
          );
          await h.httpd.schedule(() {});
          expect(messages.hasListener, isFalse);
          expect(h.app.closed, [h.app.requests.single.connection]);
        });
      }
    }
  });

  test('refuse-full option closes only the excess connection', () async {
    final h = await Harness.start(
      options: const Gr2HttpdOptions(
        maxConnections: 1,
        whenFull: WhenFull.refuse,
      ),
    );
    await h.admitted();
    final excess = await h.connect();
    expect(await excess.untilEnded(), isEmpty);
    expect(h.httpd.connections, 1);
  });

  test('the default six slots refuse a seventh connection', () async {
    final h = await Harness.start(
      options: const Gr2HttpdOptions(whenFull: WhenFull.refuse),
    );
    for (var i = 0; i < 6; i++) {
      await h.admitted();
    }
    final seventh = await h.connect();
    expect(await seventh.untilEnded(), isEmpty);
    expect(h.accepted, 6);
    expect(h.httpd.connections, 6);
  });

  test('fragmented request and body produce literal API headers', () async {
    final h = await Harness.start();
    final c = await h.admitted();
    c.send('POST /v1/ping HTTP/1.1\r\nHost: 192.168.');
    await c.socket.flush();
    c.send('0.1\r\nConnection: close\r\nContent-Length: 6\r\n\r\nec');
    await c.socket.flush();
    c.send('ho=x');
    expect(await c.untilEnded(), okAnswer);
    expect(latin1.decode(h.app.requests.single.body), 'echo=x');
    await h.httpd.stop();
    expect(h.app.closed, [h.app.requests.single.connection]);
  });

  test('Host rejection, missing Host and configurable local prefix', () async {
    final h = await Harness.start();
    expect(
      await h.exchange('GET /v1/ping HTTP/1.1\r\nHost: localhost\r\n\r\n'),
      page('400 Bad Request'),
    );
    expect(
      await h.exchange('GET /v1/ping HTTP/1.1\r\n\r\n'),
      page('404 Not Found'),
    );
    final local = await Harness.start(
      options: const Gr2HttpdOptions(acceptedHosts: ['127.0.0.1']),
    );
    expect(
      await local.exchange(
        'GET /v1/ping HTTP/1.1\r\nHost: 127.0.0.1:80\r\n'
        'Connection: close\r\n\r\n',
      ),
      okAnswer,
    );
    expect(h.app.requests, isEmpty);
  });

  test('header, URI and body limits produce exact pages', () async {
    final h = await Harness.start();
    expect(
      await h.exchange('GET / HTTP/1.1\r\nX: ${'x' * 2048}'),
      page('413 Request Entity Too Large'),
    );
    expect(
      await h.exchange(get('/${'x' * 577}')),
      page('414 Request-URI Too Large'),
    );
    expect(
      await h.exchange(get('/v1/${'x' * 124}')),
      page('500 Internal Server Error'),
    );
    expect(
      await h.exchange(get('/v1/ping', headers: 'Content-Length: 513\r\n')),
      page('500 Internal Server Error'),
    );
  });

  test('a web API URI of 127 characters reaches the web API', () async {
    final h = await Harness.start();
    final longest = '/v1/${'x' * 123}';
    await h.exchange(get(longest, headers: 'Connection: close\r\n'));
    expect(h.app.requests.single.uri, longest);
  });

  test('six held slots defer seventh until client closes', () async {
    final h = await Harness.start();
    final clients = <Client>[];
    for (var i = 0; i < 6; i++) {
      final c = await h.admitted();
      c.send(get('/v1/ping'));
      await c.untilLength(okAnswer.length);
      clients.add(c);
    }
    expect(h.httpd.connections, 6);
    expect(h.app.closed, isEmpty);
    final seventh = await h.connect();
    seventh.send(get('/v1/ping', headers: 'Connection: close\r\n'));
    expect(h.accepted, 6);
    clients.first.drop();
    expect(await seventh.untilEnded(), okAnswer);
    await h.httpd.stop();
    expect(h.app.closed, hasLength(7));
    expect(h.httpd.connections, 0);
  });

  test('strict initial and idle timeouts release slots', () async {
    final h = await Harness.start();
    final blank = await h.admitted();
    h.httpd.advance(60);
    expect(h.httpd.connections, 1);
    h.httpd.advance();
    await blank.untilEnded();
    expect(h.httpd.connections, 0);
    final kept = await h.admitted();
    kept.send(get('/v1/ping'));
    await kept.untilLength(okAnswer.length);
    h.httpd.advance(10);
    expect(h.httpd.connections, 1);
    h.httpd.advance();
    await kept.untilEnded();
    await h.httpd.stop();
    expect(h.app.closed, [h.app.requests.single.connection]);
  });

  test('each received piece of a header renews the idle limit', () async {
    // research/protocol/gr2-http-api.md §2.1: FUN_a02c3954 sets C+0x30 on
    // every piece it receives. A piece read late only renews the limit
    // later, so a slow read can hide a regression but never fail correct
    // code.
    final h = await Harness.start();
    final c = await h.admitted();
    h.httpd.advance(8);
    c.send('GET /v1/ping HTTP/1.1\r\n');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    h.httpd.advance(8);
    c.send('Host: 192.168.0.1\r\nConnection: close\r\n\r\n');
    expect(await c.untilEnded(), okAnswer);
    await h.httpd.stop();
  });

  test('the end of an answer renews the idle limit', () async {
    // research/protocol/gr2-http-api.md §2.1: FUN_a02c38d8 sets +0x5a80
    // when an answer has been sent, so a kept-alive connection waits 10 s
    // from then, not from its request.
    final h = await Harness.start();
    final handled = Completer<void>();
    final loaded = Completer<WebAnswer Function()>();
    h.app.onRequest = (_) {
      handled.complete();
      return WebLoad(loaded.future);
    };
    final c = await h.admitted();
    c.send(get('/v1/ping'));
    await handled.future;
    h.httpd.advance(30);
    loaded.complete(() => const WebJson(okLine));
    await c.untilLength(okAnswer.length);
    h.httpd.advance(10);
    expect(h.httpd.connections, 1);
    h.httpd.advance();
    expect(await c.untilEnded(), okAnswer);
    await h.httpd.stop();
  });

  test('a plain file path is the 404 page', () async {
    final h = await Harness.start();
    const file = '/100RICOH/R0010001.JPG';
    expect(await h.exchange(get(file)), page('404 Not Found'));
    expect(await h.exchange(get('/')), page('404 Not Found'));
    expect(
      await h.exchange('HEAD $file HTTP/1.0\r\n\r\n'),
      page('404 Not Found', body: false),
    );
    expect(
      await h.exchange('OPTIONS $file HTTP/1.0\r\n\r\n'),
      page('404 Not Found'),
    );
    // A `.shtml` path is neither served nor routed (gr2-emulator.md §2).
    expect(await h.exchange(get('/a.shtml')), page('404 Not Found'));
    expect(
      await h.exchange('OPTIONS /a.shtml HTTP/1.0\r\n\r\n'),
      page('404 Not Found'),
    );
    // The method rules come first.
    expect(
      await h.exchange('POST $file HTTP/1.0\r\n\r\n'),
      page('405 Method Not Allowed', extra: 'Allow: GET,HEAD\r\n'),
    );
    expect(
      await h.exchange('PUT /a.shtml HTTP/1.0\r\n\r\n'),
      page('405 Method Not Allowed', extra: 'Allow: GET,POST\r\n'),
    );
    expect(h.app.requests, isEmpty);
  });

  test('the path limit counts the 7-character document root', () async {
    final h = await Harness.start(
      options: const Gr2HttpdOptions(maxPathLength: 15),
    );
    expect(await h.exchange(get('/v1/ping', version: 'HTTP/1.0')), okAnswer);
    expect(
      await h.exchange(get('/v1/pings', version: 'HTTP/1.0')),
      page('500 Internal Server Error'),
    );
    expect(h.app.requests, hasLength(1));
  });

  test('media read failure closes and releases request', () async {
    final h = await Harness.start();
    h.app.onRequest = (_) => WebMedia(
      type: WebMediaType.jpeg,
      length: 10,
      first: Uint8List.fromList([0x41]),
      read: (_, _) => throw StateError('read failed'),
    );
    expect(
      await h.exchange(get('/v1/photos/1')),
      '${apiBlock(10, 'image/jpeg')}A',
    );
    await h.httpd.stop();
    expect(h.app.closed.length, 1);
    expect(h.httpd.connections, 0);
  });

  for (final failure in ['empty', 'throw', 'gone', 'none']) {
    test('a later media piece that fails ($failure) releases first', () async {
      final h = await Harness.start(
        options: const Gr2HttpdOptions(mediaPieceSize: 4),
      );
      final failed = <int>[];
      h.app.onRequest = (_) => WebMedia(
        type: WebMediaType.jpeg,
        length: 8,
        first: Uint8List.fromList('AAAA'.codeUnits),
        read: (offset, length) => switch ((offset, failure)) {
          (4, 'empty') => Uint8List(0),
          (4, 'throw') => throw StateError('read failed'),
          (4, 'gone') => throw const WebMediaGone(),
          _ => Uint8List(length)..fillRange(0, length, 0x41 + offset),
        },
        // Still connected: the release comes before the close.
        onReadFailed: () => failed.add(h.httpd.connections),
      );
      final c = await h.connect();
      c.send(
        get(
          '/v1/photos/100RICOH/R0010001.JPG',
          headers: 'Connection: close\r\n',
        ),
      );
      final text = await c.untilEnded();
      final header = apiBlock(8, 'image/jpeg');
      if (failure == 'none') {
        expect(text, '${header}AAAAEEEE');
        expect(failed, isEmpty);
      } else if (failure == 'gone') {
        // Loader -2 on a later piece: the 404 page follows the partial
        // body (research/protocol/gr2-http-api.md §6.4).
        expect(text, '${header}AAAA${page('404 Not Found')}');
        expect(failed, [1]);
      } else {
        expect(text, '${header}AAAA');
        expect(failed, [1]);
      }
      await h.httpd.stop();
      expect(failed.length, failure == 'none' ? 0 : 1);
    });
  }

  // A transfer that throws (here the read-failure callback) drops its
  // connection and traces the error \[design\].
  test('a transfer that throws drops its connection', () async {
    final h = await Harness.start();
    h.app.onRequest = (_) => WebMedia(
      type: WebMediaType.jpeg,
      length: 8,
      first: Uint8List.fromList([0x41]),
      read: (_, _) => throw StateError('read failed'),
      onReadFailed: () => throw StateError('callback failed'),
    );
    final c = await h.connect();
    c.send(get('/v1/photos/100RICOH/R0010001.JPG'));
    expect(await c.untilEnded(), '${apiBlock(8, 'image/jpeg')}A');
    expect(
      h.events.where((e) => e.kind == HttpdEventKind.fault).map((e) => e.note),
      contains('transfer threw: Bad state: callback failed'),
    );
    expect(
      h.events.where((e) => e.kind == HttpdEventKind.closed).single.note,
      'transfer failed',
    );
    await h.httpd.stop();
  });

  test('WebSocket handshake, dropped large text and Close HTML', () async {
    final h = await Harness.start();
    final messages = StreamController<String>();
    addTearDown(messages.close);
    h.app.onRequest = (_) => WebChanges(messages.stream);
    final c = await h.admitted();
    c.send(
      get(
        '/v1/changes',
        headers: 'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n',
      ),
    );
    await c.untilLength(handshake.length);
    expect(c.text, handshake);
    messages
      ..add('x' * 101)
      ..add('hello\n');
    await c.untilLength(handshake.length + 8);
    expect(c.bytes.sublist(handshake.length), [
      129,
      6,
      ...latin1.encode('hello\n'),
    ]);
    c.sendBytes([0x88, 0]);
    await c.untilEnded();
    expect(
      c.text.substring(handshake.length + 8),
      page('500 Internal Server Error'),
    );
    await h.httpd.stop();
    expect(messages.hasListener, isFalse);
    expect(h.app.closed.length, 1);
  });

  test('a short handshake send is the 500 page before routing', () async {
    // FUN_a02c118e returns -14 when its one send takes less than the
    // block, and FUN_a02bb072 returns before taking a host info record.
    final prefix = latin1.encode('HTTP/1.1 101');
    bool isHandshake(List<int> bytes, int offset) =>
        bytes.length - offset >= prefix.length &&
        Iterable<int>.generate(prefix.length)
            .every((i) => bytes[offset + i] == prefix[i]);
    final h = await Harness.start(
      socketWrite: (socket, bytes, offset, count) => socket.write(
        bytes,
        offset,
        isHandshake(bytes, offset) ? count - 1 : count,
      ),
    );
    final c = await h.admitted();
    c.send(
      get(
        '/v1/camera/shoot',
        headers: 'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n',
      ),
    );
    expect(
      await c.untilEnded(),
      '${handshake.substring(0, handshake.length - 1)}'
      '${page('500 Internal Server Error')}',
    );
    expect(h.app.requests, isEmpty);
    await h.httpd.stop();
    expect(h.app.closed, isEmpty);
  });

  test('a failed handshake send closes before routing', () async {
    // FUN_a02c118e's send fails (-14) before a host info record is taken;
    // the 500 page's send fails too and the connection closes at once.
    final h = await Harness.start(
      socketWrite: (socket, bytes, offset, count) =>
          _startsWith(bytes, offset, 'HTTP/1.1 101')
          ? throw const SocketException('reset')
          : socket.write(bytes, offset, count),
    );
    final c = await h.admitted();
    c.send(
      get(
        '/v1/camera/shoot',
        headers: 'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n',
      ),
    );
    await h.until(() => h.httpd.connections == 0);
    expect(_closeNote(h, 1), 'send failed');
    expect(h.app.requests, isEmpty);
  });

  // FUN_a02c118e hashes a key only when it is shorter than 32 characters;
  // a longer one fails the step, which FUN_a02bb072 turns into the 500
  // page before a host info record is taken.
  for (final length in [31, 32]) {
    test('a WebSocket key of $length characters', () async {
      final h = await Harness.start();
      final c = await h.admitted();
      c.send(
        get(
          '/v1/camera/shoot',
          version: 'HTTP/1.0',
          headers: 'Sec-WebSocket-Key: ${'A' * length}\r\n',
        ),
      );
      final text = await c.untilEnded();
      if (length < 32) {
        expect(text, startsWith('HTTP/1.1 101 Switching Protocols\r\n'));
        expect(text, endsWith(okAnswer));
        expect(h.app.requests.single.uri, '/v1/camera/shoot');
      } else {
        expect(text, page('500 Internal Server Error'));
        expect(h.app.requests, isEmpty);
      }
    });
  }

  test('replacing change client cancels old listener', () async {
    final h = await Harness.start();
    final sources = <StreamController<String>>[];
    int? previous;
    h.app.onRequest = (request) {
      final old = previous;
      if (old != null) h.app.host!.close(old);
      previous = request.connection;
      final source = StreamController<String>();
      sources.add(source);
      return WebChanges(source.stream);
    };
    final first = await h.admitted();
    first.send(get('/v1/changes'));
    await h.until(() => h.events.any((e) => e.note == 'changes'));
    final second = await h.admitted();
    second.send(get('/v1/changes'));
    await first.untilEnded();
    expect(sources.first.hasListener, isFalse);
    await h.httpd.stop();
    expect(h.app.closed.length, 2);
    for (final source in sources) {
      expect(source.hasListener, isFalse);
      await source.close();
    }
  });

  test('MJPEG literal framing and pending next frame release', () async {
    final h = await Harness.start();
    final next = Completer<Uint8List?>();
    final asked = Completer<void>();
    var calls = 0;
    h.app.onRequest = (_) => WebLiveView(() async {
      calls++;
      if (calls == 1) return Uint8List.fromList([255, 216, 255, 217]);
      asked.complete();
      return await next.future;
    });
    final c = await h.admitted();
    c.send(get('/v1/liveview'));
    const prefix =
        'HTTP/1.1 200 OK\r\nServer: server\r\n$noCache'
        'Content-Type: multipart/x-mixed-replace; boundary=--boundarydonotcross\r\n'
        '\r\n--boundarydonotcross\r\nContent-type: image/jpg\r\n\r\n';
    const trailer =
        '\r\n\r\n--boundarydonotcross\r\nContent-type: image/jpg\r\n\r\n';
    await c.untilLength(prefix.length + 4 + trailer.length);
    expect(c.bytes, [
      ...latin1.encode(prefix),
      255,
      216,
      255,
      217,
      ...latin1.encode(trailer),
    ]);
    await asked.future;
    expect(calls, 2);
    await h.httpd.stop();
    expect(h.app.closed.length, 1);
    expect(h.httpd.connections, 0);
    next.complete(null);
  });

  // A failing frame source is no firmware path: a first frame that throws
  // gets the 500 page, as a handler that throws does, and a later one
  // closes the stream with no closing delimiter \[design\].
  for (final later in [false, true]) {
    test('a ${later ? 'later' : 'first'} frame that throws', () async {
      final h = await Harness.start();
      var calls = 0;
      h.app.onRequest = (_) => WebLiveView(() async {
        if (later && ++calls == 1) return Uint8List.fromList([65]);
        throw StateError('no sensor');
      });
      final c = await h.admitted();
      c.send(get('/v1/liveview'));
      final text = await c.untilEnded();
      if (later) {
        expect(text, '${latin1.decode(liveViewHeader())}A$liveViewTrailer');
      } else {
        expect(text, page('500 Internal Server Error'));
      }
      expect(
        h.events.where((e) => e.kind == HttpdEventKind.fault).single.note,
        startsWith('live view threw'),
      );
    });
  }

  test('a live view keeps no frame it has already sent', () async {
    // Frames above the VM's new-space object limit are allocated in old
    // space, so only a full collection frees them.
    const count = 40;
    const size = 512 << 10;
    final h = await Harness.start();
    final frames = <WeakReference<Uint8List>>[];
    final parked = Completer<void>();
    final release = Completer<Uint8List?>();
    h.app.onRequest = (_) => WebLiveView(() async {
      if (frames.length == count) {
        parked.complete();
        return await release.future;
      }
      final frame = Uint8List(size)..[0] = frames.length;
      frames.add(WeakReference(frame));
      return frame;
    });
    final c = await h.admitted();
    c.send(get('/v1/liveview'));
    const prefix =
        'HTTP/1.1 200 OK\r\nServer: server\r\n$noCache'
        'Content-Type: multipart/x-mixed-replace; boundary=--boundarydonotcross\r\n'
        '\r\n--boundarydonotcross\r\nContent-type: image/jpg\r\n\r\n';
    const trailer =
        '\r\n\r\n--boundarydonotcross\r\nContent-type: image/jpg\r\n\r\n';
    await c.untilLength(prefix.length + count * (size + trailer.length));
    await parked.future;
    int reachable() => frames.where((frame) => frame.target != null).length;
    // Old-space garbage until a full collection has freed what nothing
    // holds. The stream may still hold the frame it sent last.
    for (
      var churned = 0;
      churned < (3 << 30) && reachable() > 1;
      churned += Uint8List(8 << 20).length
    ) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(reachable(), lessThanOrEqualTo(1));
    expect(h.httpd.connections, 1);
    await h.httpd.stop();
    expect(h.app.closed.length, 1);
    release.complete(null);
  });

  test('JSON and origin bytes above 0x7f go out unchanged', () async {
    final h = await Harness.start();
    // The model C string 47 e9, as the wire layer's byte string.
    const text = '{"cameraModel": "G\u00e9"}\n';
    h.app
      ..allowOrigin = 'http://\u00e9.test'
      ..onRequest = (_) => const WebJson(text);
    final c = await h.admitted();
    c.send(
      get(
        '/v1/photos/100RICOH/R0010001.JPG/info',
        headers: 'Connection: close\r\n',
      ),
    );
    await c.untilEnded();
    final block = apiBlock(
      text.length,
      'application/json',
    ).replaceFirst(origin, 'http://\u00e9.test');
    expect(c.bytes, latin1.encode('$block$text'));
    expect(c.bytes, containsAllInOrder([0x47, 0xe9, 0x22]));
    expect(c.bytes, isNot(contains(0xc3)));
  });

  test('a JSON code unit above 0xff fails the answer', () async {
    final h = await Harness.start();
    h.app.onRequest = (_) => const WebJson('{"x": "\u0100"}\n');
    final c = await h.admitted();
    c.send(get('/v1/props'));
    expect(await c.untilEnded(), isEmpty);
    expect(
      h.events.any(
        (e) =>
            e.kind == HttpdEventKind.fault && e.note.startsWith('answer threw'),
      ),
      isTrue,
    );
  });

  bool fault(Harness h, String note) => h.events.any(
    (e) => e.kind == HttpdEventKind.fault && e.note.startsWith(note),
  );

  test('a handler that throws gets the 500 page', () async {
    final h = await Harness.start();
    h.app.onRequest = (_) => throw StateError('broken');
    final c = await h.admitted();
    c.send(get('/v1/props'));
    expect(await c.untilEnded(), page('500 Internal Server Error'));
    expect(fault(h, 'handler threw'), isTrue);
  });

  for (final (name, load) in [
    ('a failed load', () => Future<WebAnswer Function()>.error('no file')),
    (
      'a delivery that throws',
      () => Future<WebAnswer Function()>.syncValue(() => throw StateError('x')),
    ),
  ]) {
    test('$name gets the 500 page', () async {
      final h = await Harness.start();
      h.app.onRequest = (_) => WebLoad(load());
      final c = await h.admitted();
      c.send(get('/v1/photos/100RICOH/R0010001.JPG'));
      expect(await c.untilEnded(), page('500 Internal Server Error'));
      expect(fault(h, 'load threw'), isTrue);
    });
  }

  test('a stalled send is dropped after its limit', () async {
    // More than the socket buffers of both ends hold, sent in one write, so
    // a client that stops reading leaves it queued.
    const size = 32 << 20;
    final h = await Harness.start(
      options: const Gr2HttpdOptions(
        mediaPieceSize: size,
        stalledSendTimeout: Duration(seconds: 3),
      ),
    );
    h.app.onRequest = (_) => WebMedia(
      type: WebMediaType.jpeg,
      length: size,
      // The whole item goes out in one write with the header block.
      first: Uint8List(size),
      read: (_, _) => throw StateError('no later piece'),
    );
    final header = apiBlock(size, 'image/jpeg');
    final c = await h.admitted();
    c.send(get('/v1/photos/100RICOH/R0010001.JPG'));
    await c.untilLength(header.length + 1);
    c.pause();
    // No event runs between the two advances: every write was at tick 0.
    h.httpd.advance(3);
    expect(h.httpd.connections, 1);
    h.httpd.advance();
    expect(h.httpd.connections, 0);
    expect(_closeNote(h, 1), 'send stalled');
    c.resume();
    await c.untilEnded();
    expect(latin1.decode(c.bytes.sublist(0, header.length)), header);
    expect(c.length, lessThan(header.length + size));
  });

  test('a null stalled-send limit never drops a stalled send', () async {
    const size = 32 << 20;
    final h = await Harness.start(
      options: const Gr2HttpdOptions(
        mediaPieceSize: size,
        stalledSendTimeout: null,
        busyTimeout: Duration(hours: 1),
      ),
    );
    h.app.onRequest = (_) => WebMedia(
      type: WebMediaType.jpeg,
      length: size,
      first: Uint8List(size),
      read: (_, _) => throw StateError('no later piece'),
    );
    final header = apiBlock(size, 'image/jpeg');
    final c = await h.admitted();
    c.send(get('/v1/photos/100RICOH/R0010001.JPG'));
    await c.untilLength(header.length + 1);
    c.pause();
    // Well past the 45 s default and below the busy limit.
    h.httpd.advance(100);
    expect(h.httpd.connections, 1);
    c.resume();
    await c.untilLength(header.length + size);
    expect(c.length, header.length + size);
  });

  test('the close lingers so unread request bytes cost no answer', () async {
    final h = await Harness.start();
    final c = await h.admitted();
    // More than the receive buffer: the rest is never read for the request.
    c.send('GET /missing HTTP/1.0\r\n\r\n${'x' * 4000}');
    expect(await c.untilEnded(), page('404 Not Found'));
    expect(c.error, isNull);
    expect(h.httpd.connections, 0);
  });

  test('an empty accepted host name is refused', () {
    expect(
      () => Gr2Httpd(
        TestApp(),
        options: const Gr2HttpdOptions(acceptedHosts: ['localhost', '']),
      ),
      throwsArgumentError,
    );
  });

  test('local names admit a port but no longer name', () async {
    final h = await Harness.start(
      options: const Gr2HttpdOptions(
        acceptedHosts: [cameraHostName, 'localhost'],
      ),
    );
    String request(String host) =>
        'GET /v1/ping HTTP/1.1\r\nHost: $host\r\nConnection: close\r\n\r\n';
    expect(await h.exchange(request('LocalHost:8080')), okAnswer);
    expect(
      await h.exchange(request('localhost.example:8080')),
      page('400 Bad Request'),
    );
    expect(await h.exchange(request('192.168.0.1.example')), okAnswer);
  });

  test('clients reset before admission leave the daemon answering', () async {
    // The peer lookup on a socket that is already reset fails with an
    // OSError (EINVAL on macOS), not a SocketException. Each round waits
    // until its connections have left their slots, so the next connects
    // never find the listen backlog (6, as in the firmware) full.
    final h = await Harness.start();
    int closed() =>
        h.events.where((e) => e.kind == HttpdEventKind.closed).length;
    for (var round = 0; round < 40; round++) {
      final before = closed();
      final clients = await [
        for (var i = 0; i < 4; i++) Client.connect(h.httpd.port),
      ].wait;
      clients[0].send('GET /v1/pi');
      for (final client in clients) {
        resetSocket(client.socket);
      }
      await h.until(() => closed() == before + clients.length);
    }
    final c = await h.connect();
    c.send(get('/v1/ping'));
    expect(await c.untilLength(okAnswer.length), okAnswer);
  });
}

/// A completed 404 request: an event-loop and socket barrier that does
/// not use the web task.
Future<void> _barrier(Harness h) async {
  expect(
    await h.exchange('GET /missing HTTP/1.0\r\n\r\n'),
    page('404 Not Found'),
  );
}

/// Why connection [serial] left its slot, or null while it holds it.
String? _closeNote(Harness h, int serial) => h.events
    .where((e) => e.kind == HttpdEventKind.closed && e.socket == serial)
    .map((e) => e.note)
    .firstOrNull;

/// Whether [bytes] from [offset] start with [prefix].
bool _startsWith(List<int> bytes, int offset, String prefix) =>
    bytes.length - offset >= prefix.length &&
    latin1.decode(bytes.sublist(offset, offset + prefix.length)) == prefix;
