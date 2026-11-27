import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:gr2_emulator/src/httpd/httpd_trace.dart';
import 'package:gr2_emulator/src/httpd/web_app.dart';
import 'package:test/test.dart';

import 'support.dart';

// The web API task and its seam with the daemon
// (research/protocol/gr2-http-api.md §2.1): requests, releases and the
// service stop are messages of one FIFO task; load deliveries, media pieces
// and frames run outside it \[design\].

// A completed 404 request is an event-loop and socket barrier that does not
// use the web task.
Future<void> _barrier(Harness h) async {
  expect(
    await h.exchange('GET /missing HTTP/1.0\r\n\r\n'),
    page('404 Not Found'),
  );
}

// Dart's write on a closed socket takes nothing and reports nothing, where
// the system's send fails. This write fails as the system's does, so a send
// on a closed connection shows.
int _failClosed(RawSocket socket, List<int> bytes, int offset, int count) {
  // Reading the port of a closed socket throws its SocketException.
  final _ = socket.remotePort;
  return socket.write(bytes, offset, count);
}

void main() {
  // A frame wait holds nothing \[design\]: a request that arrives during
  // the first or a later frame wait is answered, and the connection's
  // release (0x25000103) follows as soon as the connection closes; the
  // frame that comes after it is not sent and no other is asked for.
  for (final laterFrame in [false, true]) {
    test('a request and the release run during a '
        '${laterFrame ? 'later' : 'first'} frame wait', () async {
      final h = await Harness.start();
      final waiting = Completer<void>();
      final frame = Completer<Uint8List?>();
      var calls = 0;
      h.app.onRequest = (request) {
        if (request.uri == '/v1/liveview') {
          return WebLiveView(() {
            calls++;
            if (laterFrame && calls == 1) {
              return Future.syncValue(Uint8List.fromList([65]));
            }
            waiting.complete();
            return frame.future;
          });
        }
        return WebJson(h.app.closed.isEmpty ? 'OPEN' : 'CLOSED');
      };
      final view = await h.admitted();
      view.send(get('/v1/liveview'));
      await waiting.future;
      final successor = await h.admitted();
      successor.send(get('/v1/check', version: 'HTTP/1.0'));
      expect(
        await successor.untilEnded(),
        '${apiBlock(4, 'application/json')}OPEN',
      );
      // The busy limit ends the view while its frame wait still runs.
      h.httpd.advance(86401);
      await view.untilEnded();
      await h.httpd.schedule(() {});
      expect(h.app.log, [
        'handle /v1/liveview',
        'handle /v1/check',
        'closed ${h.app.requests.last.connection}',
        'closed ${h.app.requests.first.connection}',
      ]);
      final sent = view.length;
      frame.complete(Uint8List.fromList([66]));
      await _barrier(h);
      await h.httpd.schedule(() {});
      expect(view.length, sent);
      expect(calls, laterFrame ? 2 : 1);
    });
  }

  // A load delivery that finishes after its connection ended finds the
  // request's record freed by the close: its answer goes nowhere. The
  // connection that holds the slot now keeps it, nothing subscribes to a
  // changes source and no second close is traced \[design\].
  final lateAnswers = <String, WebAnswer Function(Stream<String> messages)>{
    'media': (_) => WebMedia(
      type: WebMediaType.jpeg,
      length: 1,
      first: Uint8List.fromList([65]),
      read: (_, _) => throw StateError('loaded again'),
    ),
    '404 page': (_) => const WebStatusPage(WebPage.notFound),
    'changes': WebChanges.new,
  };
  for (final MapEntry(key: kind, value: answer) in lateAnswers.entries) {
    for (final cause in ['the busy timeout', 'the web API', 'a stop']) {
      test('a late $kind delivery goes nowhere once $cause closed its '
          'connection', () async {
        final h = await Harness.start(socketWrite: _failClosed);
        final messages = StreamController<String>.broadcast();
        addTearDown(messages.close);
        final release = Completer<void>();
        final entered = Completer<void>();
        h.app.onRequest = (request) {
          if (request.uri != '/v1/late') return const WebJson(okLine);
          entered.complete();
          return WebLoad(
            release.future.then(
              (_) =>
                  () => answer(messages.stream),
            ),
          );
        };
        final original = await h.admitted();
        original.send(get('/v1/late'));
        await entered.future;
        switch (cause) {
          case 'the busy timeout':
            resetSocket(original.socket);
            // Web API state 4 does not see the reset (FUN_a02bb072).
            h.httpd.advance(86401);
          case 'the web API':
            h.app.host!.close(h.app.requests.single.connection);
          default:
            await h.httpd.stop();
            await h.httpd.start(InternetAddress.loopbackIPv4, 0);
        }
        expect(h.httpd.connections, 0);
        final next = await h.admitted();
        int closes() =>
            h.events.where((e) => e.kind == HttpdEventKind.closed).length;
        final closed = closes();
        release.complete();
        await Future<void>.delayed(Duration.zero);
        await _barrier(h);
        expect(h.httpd.connections, 1);
        // Only the barrier's connection closed.
        expect(closes(), closed + 1);
        expect(messages.hasListener, isFalse);
        expect(next.bytes, isEmpty);
        expect(next.ended, isFalse);
        // The next connection is answered from its own record.
        next.send(get('/v1/ping', version: 'HTTP/1.0'));
        expect(await next.untilEnded(), okAnswer);
      });
    }
  }

  // The release (0x25000103) is a message of the web API task: it runs
  // behind whatever was queued before the close (FUN_a02b5790;
  // research/protocol/gr2-http-api.md §2.1).
  test('a release waits behind a turn queued before the close', () async {
    final h = await Harness.start();
    h.app.onRequest = (request) {
      unawaited(h.httpd.schedule(() => h.app.log.add('queued')));
      h.app.host!.close(request.connection);
      return const WebNoAnswer();
    };
    final c = await h.admitted();
    c.send(get('/v1/close'));
    await c.untilEnded();
    await h.httpd.schedule(() {});
    expect(h.app.log, [
      'handle /v1/close',
      'queued',
      'closed ${h.app.requests.single.connection}',
    ]);
  });

  // The web service stop is a job of the web API task (FUN_a02a8910). A
  // stop queued before a request's turn closes the request's connection,
  // so the request runs nothing \[design\]
  // (research/protocol/gr2-http-api.md §2.1).
  test('a request queued behind a service stop runs nothing', () async {
    final h = await Harness.start();
    final stopped = Completer<void>();
    h.onEvent = (event) {
      // Traced before the request is routed, so the stop's turn comes
      // first.
      if (event.kind == HttpdEventKind.request) {
        stopped.complete(
          h.httpd.stopAsJob(stopped: () => h.app.log.add('stopped')),
        );
      }
    };
    final c = await h.admitted();
    c.send(get('/v1/queued'));
    await stopped.future;
    expect(await c.untilEnded(), isEmpty);
    expect(h.app.log, ['stopped']);
  });

  // Every turn of the web API task is synchronous \[design\]: an
  // asynchronous action ends its turn at its first wait, and the turns
  // behind it run.
  test('an asynchronous turn holds no turn behind it', () async {
    final h = await Harness.start();
    final gate = Completer<void>();
    final log = <String>[];
    final first = h.httpd.schedule(() async {
      log.add('first');
      await gate.future;
      log.add('after the wait');
    });
    await h.httpd.schedule(() => log.add('second'));
    expect(log, ['first', 'second']);
    await first;
    gate.complete();
    await h.httpd.schedule(() {});
    expect(log, ['first', 'second', 'after the wait']);
  });

  // A failing source closes its connection \[design\].
  test('a failing notification source closes its connection', () async {
    final h = await Harness.start();
    final messages = StreamController<String>.broadcast(sync: true);
    addTearDown(messages.close);
    h.app.onRequest = (_) => WebChanges(messages.stream);
    final c = await h.admitted();
    c.send(get('/v1/changes'));
    await h.until(() => h.events.any((e) => e.note == 'changes'));
    messages.add('one');
    await c.untilLength(5);
    messages.addError(StateError('source failed'));
    expect(await c.untilEnded(), '\x81\x03one');
    await h.httpd.schedule(() {});
    expect(h.app.closed, [h.app.requests.single.connection]);
    expect(messages.hasListener, isFalse);
  });
}
