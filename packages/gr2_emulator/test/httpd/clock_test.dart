import 'dart:io';

import 'package:gr2_emulator/src/httpd/httpd_options.dart';
import 'package:gr2_emulator/src/httpd/httpd_trace.dart';
import 'package:test/test.dart';

import 'support.dart';

/// Connects a client that sends nothing and returns how long after its
/// admission the daemon's own clock dropped it for the first-byte limit.
Future<Duration> silentClientLifetime(Harness h) async {
  final c = await h.admitted();
  final watch = Stopwatch()..start();
  await c.untilEnded().timeout(const Duration(seconds: 5));
  watch.stop();
  expect(
    h.events.where((e) => e.kind == HttpdEventKind.closed).last.note,
    'timed out',
  );
  return watch.elapsed;
}

void main() {
  // The clock runs by itself, one tick per clockTick, and each limit is
  // counted in ticks of that length: 100 ms at 5 ms a tick is 20 ticks.
  test('the running clock applies a limit in clock ticks', () async {
    final h = await Harness.start(
      runsClock: true,
      options: const Gr2HttpdOptions(
        clockTick: Duration(milliseconds: 5),
        firstByteTimeout: Duration(milliseconds: 100),
      ),
    );
    final lifetime = await silentClientLifetime(h);
    expect(lifetime, greaterThanOrEqualTo(const Duration(milliseconds: 60)));
  });

  // A stop ends the clock: after restarts it runs at one tick per
  // clockTick, so 200 ms still lasts 40 ticks of 5 ms.
  test('a stop ends the running clock', () async {
    final h = await Harness.start(
      runsClock: true,
      options: const Gr2HttpdOptions(
        clockTick: Duration(milliseconds: 5),
        firstByteTimeout: Duration(milliseconds: 200),
      ),
    );
    for (var i = 0; i < 3; i++) {
      await h.httpd.stop();
      await h.httpd.start(InternetAddress.loopbackIPv4, 0);
    }
    final lifetime = await silentClientLifetime(h);
    expect(lifetime, greaterThanOrEqualTo(const Duration(milliseconds: 150)));
  });
}
