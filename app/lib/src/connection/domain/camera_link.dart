import 'package:flutter/foundation.dart';
import 'package:gr_camera/gr_camera.dart';

import 'package:grphoto/src/connection/domain/connection_controller.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';

/// The [CameraLibrary] of the [ConnectionController]'s session: non-null
/// while the camera's Wi-Fi is up, and a new one after every rejoin. Its
/// users check [CameraLibrary.serial] against the camera they work for.
final class ConnectionLink extends ValueNotifier<CameraLibrary?> {
  new(this._connection) : super(null) {
    _connection.addListener(_update);
    _update();
  }

  final ConnectionController _connection;

  void _update() {
    value = _connection.status == ConnectionStatus.connected
        ? _connection.cameraSession?.library
        : null;
  }

  @override
  void dispose() {
    _connection.removeListener(_update);
    super.dispose();
  }
}
