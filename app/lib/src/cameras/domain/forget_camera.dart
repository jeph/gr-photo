import 'package:grphoto/src/cameras/domain/camera_store.dart';

/// Removes a camera with everything the app and its features keep about it;
/// photos already saved stay. Forgetting the current camera also ends its
/// connection.
final class ForgetCamera {
  const new({required this._cameras, required this._others});

  final CameraStore _cameras;

  /// What the other features do to forget the camera with a serial number.
  final List<Future<void> Function(String serial)> _others;

  Future<void> call(String serial) => Future.wait([
    _cameras.remove(serial),
    for (final forget in _others) forget(serial),
  ]);
}
