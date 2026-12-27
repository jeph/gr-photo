import 'package:gr_protocol/gr_protocol.dart';

/// Writes events to [TraceChannel.wifi].
extension type const WifiTracer(TraceSink _sink) {
  /// Something asked of the operating system.
  void outbound(String kind, [Map<String, Object?> fields = const {}]) =>
      _emit(TraceDirection.outbound, kind, fields);

  /// Something the operating system answered or reported.
  void inbound(String kind, [Map<String, Object?> fields = const {}]) =>
      _emit(TraceDirection.inbound, kind, fields);

  void _emit(
    TraceDirection direction,
    String kind,
    Map<String, Object?> fields,
  ) => _sink(
    TraceEvent(
      channel: TraceChannel.wifi,
      direction: direction,
      kind: kind,
      fields: fields,
    ),
  );
}
