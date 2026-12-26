import 'package:grphoto/src/cameras/domain/camera_store.dart';

/// Removes a camera from the app with everything kept about it: its
/// pairing here, and what each other feature keeps of it. The photos
/// themselves stay where they were saved. Forgetting the current camera
/// also ends its connection.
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
