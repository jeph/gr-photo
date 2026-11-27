import 'dart:async';
import 'dart:io';

import 'package:gr2_emulator/src/httpd/web_app.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  test('a stop after a start queued behind a stop stops it too', () async {
    final h = await Harness.start();
    final first = h.httpd.stop();
    final start = h.httpd.start(InternetAddress.loopbackIPv4, 0);
    final second = h.httpd.stop();
    expect(identical(first, second), isFalse);
    expect(identical(second, h.httpd.stop()), isTrue);
    await Future.wait([first, start, second]);
    expect(h.httpd.isRunning, isFalse);
  });

  test('stop awaits stream cancellation and releases exactly once', () async {
    final h = await Harness.start();
    final cancellation = Completer<void>();
    final cancelStarted = Completer<void>();
    final messages = StreamController<String>(
      onCancel: () {
        cancelStarted.complete();
        return cancellation.future;
      },
    );
    h.app.onRequest = (_) => WebChanges(messages.stream);
    final c = await h.admitted();
    c.send(get('/v1/changes'));
    await h.until(() => h.events.any((e) => e.note == 'changes'));
    var stopped = false;
    var restarted = false;
    final stop = h.httpd.stop();
    await cancelStarted.future;
    final second = h.httpd.stop();
    expect(identical(stop, second), isTrue);
    final observed = second.then((_) => stopped = true);
    final restart = h.httpd
        .start(InternetAddress.loopbackIPv4, 0)
        .then((_) => restarted = true);
    await h.httpd.schedule(() {});
    expect(stopped, isFalse);
    expect(restarted, isFalse);
    expect(h.httpd.connections, 0);
    cancellation.complete();
    await observed;
    await restart;
    expect(stopped, isTrue);
    expect(messages.hasListener, isFalse);
    expect(h.app.closed, [h.app.requests.single.connection]);
    await h.httpd.stop();
    expect(h.app.closed.length, 1);
    await messages.close();
  });

  test(
    'concurrent stops share delayed cancellation and free all records',
    () async {
      final h = await Harness.start();
      final cancelled = Completer<void>();
      final cancelling = Completer<void>();
      final messages = StreamController<String>(
        onCancel: () {
          cancelling.complete();
          return cancelled.future;
        },
      );
      h.app.onRequest = (request) => request.uri == '/v1/changes'
          ? WebChanges(messages.stream)
          : const WebJson(okLine);
      final changes = await h.admitted();
      changes.send(get('/v1/changes'));
      await h.until(() => h.events.any((e) => e.note == 'changes'));
      final kept = await h.admitted();
      kept.send(get('/v1/ping'));
      await kept.untilLength(okAnswer.length);
      var stopped = false;
      final first = h.httpd.stop();
      final second = h.httpd.stop();
      expect(identical(first, second), isTrue);
      await cancelling.future;
      final observed = second.then((_) => stopped = true);
      await h.httpd.schedule(() {});
      expect(stopped, isFalse);
      expect(h.httpd.isRunning, isFalse);
      expect(
        h.app.closed.toSet(),
        h.app.requests.map((r) => r.connection).toSet(),
      );
      cancelled.complete();
      await observed;
      expect(h.app.closed.length, 2);
      await messages.close();
    },
  );
}
