import 'dart:async';

import 'package:grphoto/src/app/camera_pages.dart';
import 'package:grphoto/src/app/connection_root.dart';
import 'package:grphoto/src/app/home_pages.dart';
import 'package:grphoto/src/cameras/domain/camera_store.dart';
import 'package:grphoto/src/connection/domain/connection_controller.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:material_ui/material_ui.dart';

/// A phone's home pages, with the camera's pages pushed over them while
/// [ConnectionController.tab] is set and the camera is linked. Going back
/// from them closes them ([ConnectionController.closeCamera]); the session
/// ending pops back to the home pages, closing whatever was open over
/// them. A desktop window has `DesktopShell` instead.
class RootScreen extends StatefulWidget {
  const new({super.key});

  @override
  State<RootScreen> createState() => _RootScreenState();
}

class _RootScreenState extends State<RootScreen>
    with ConnectionRoot<RootScreen> {
  late final CameraStore _cameras = Provided.of(context);

  /// The camera's pages, while they are pushed.
  Route<void>? _cameraRoute;

  @override
  void onConnectionChanged() {
    final pages =
        connection.tab != null &&
        _cameras.current != null &&
        switch (connection.status) {
          ConnectionStatus.connecting ||
          ConnectionStatus.bluetooth ||
          ConnectionStatus.connected => true,
          ConnectionStatus.offline || ConnectionStatus.failed => false,
        };
    if (pages && _cameraRoute == null) {
      _openCamera();
    } else if (!pages && _cameraRoute != null) {
      _cameraRoute = null;
      Navigator.of(context).popUntil((route) => route.isFirst);
    }
  }

  void _openCamera() {
    final route = _cameraRoute = MaterialPageRoute<void>(
      builder: (_) => const CameraPages(),
    );
    unawaited(
      Navigator.of(context).push(route).then((_) {
        if (!identical(_cameraRoute, route)) return;
        // Popped by the user (back), not by the session ending.
        _cameraRoute = null;
        unawaited(connection.closeCamera());
      }),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([connection, settings]),
    builder: (context, _) => HomePages(autoConnect: autoConnect),
  );
}
