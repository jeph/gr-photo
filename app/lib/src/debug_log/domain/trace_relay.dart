import 'package:gr_camera/gr_camera.dart';

/// Hands camera trace events to the debug log once it is open: the camera
/// environment is built before the app's models load (see
/// `AppModels.load`). Events before that have no log to go to.
final class TraceRelay {
  TraceSink? target;

  void call(TraceEvent event) => target?.call(event);
}
