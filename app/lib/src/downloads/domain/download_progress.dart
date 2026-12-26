import 'package:flutter/foundation.dart';

/// Transfer progress of the running job.
@immutable
final class DownloadProgress {
  const new({this.received = 0, this.fraction = 0, this.bytesPerSecond = 0});

  /// Bytes of the running job received so far.
  final int received;

  /// 0..1 across the job's files.
  final double fraction;
  final double bytesPerSecond;
}
