import 'dart:io';

import 'package:gr2_emulator/src/camera/clock.dart';

/// Run with a `TZ` that has a daylight-saving change at 02:00 on
/// 2027-03-14 (America/New_York): prints the camera times one minute after
/// a start at 01:59:30 host time and after a set to that time, while the
/// host clock jumps from 02:00 to 03:00.
void main() {
  var host = DateTime(2027, 3, 14, 1, 59, 30);
  final started = CameraClock(() => host, elapsedClock: () => Duration.zero);
  host = host.add(const Duration(minutes: 1));
  stdout.writeln(started.now.toIso8601String());

  host = DateTime(2027, 3, 14, 1, 59, 30);
  final set = CameraClock(() => host, elapsedClock: () => Duration.zero)
    ..set(DateTime(2027, 3, 14, 1, 59, 30));
  host = host.add(const Duration(minutes: 1));
  stdout.writeln(set.now.toIso8601String());
}
