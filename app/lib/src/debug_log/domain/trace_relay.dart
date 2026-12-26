import 'package:gr_camera/gr_camera.dart';

/// Hands camera trace events to the debug log once it is open: the camera
/// environment is built before that (`AppModels.load`). Earlier events are
/// dropped.
final class TraceRelay {
  TraceSink? target;

  void call(TraceEvent event) => target?.call(event);
}
