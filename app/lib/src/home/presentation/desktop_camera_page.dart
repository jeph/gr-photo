import 'dart:async';

import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/cameras/domain/camera_presence.dart';
import 'package:grphoto/src/cameras/domain/camera_store.dart';
import 'package:grphoto/src/cameras/domain/saved_camera.dart';
import 'package:grphoto/src/cameras/presentation/camera_drawing.dart';
import 'package:grphoto/src/cameras/presentation/camera_identity.dart';
import 'package:grphoto/src/connection/domain/connection_controller.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';
import 'package:grphoto/src/connection/presentation/desktop_camera_state.dart';
import 'package:grphoto/src/home/presentation/camera_details.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/widgets/desktop_button.dart';
import 'package:grphoto/src/shared/widgets/desktop_card.dart';
import 'package:grphoto/src/shared/widgets/desktop_scaffold.dart';
import 'package:material_ui/material_ui.dart';

/// A saved camera in the desktop window, linked or not. Showing it connects
/// to nothing.
class DesktopCameraPage extends StatelessWidget {
  const new({
    required this.serial,
    required this.presence,
    required this.onConnect,
    super.key,
  });

  final String serial;

  /// What the sidebar's scan sees of the cameras without a link.
  final CameraPresence presence;

  /// Makes this the current camera and links it, stopping the scan first.
  final VoidCallback onConnect;

  @override
  Widget build(BuildContext context) {
    final cameras = Provided.of<CameraStore>(context);
    final connection = Provided.of<ConnectionController>(context);
    return ListenableBuilder(
      listenable: Listenable.merge([cameras, connection, presence]),
      builder: (context, _) {
        final camera = cameras.cameras
            .where((c) => c.serial == serial)
            .firstOrNull;
        // Forgotten: the window goes to another page.
        if (camera == null) return const SizedBox.shrink();
        return _page(context, camera, connection);
      },
    );
  }

  Widget _page(
    BuildContext context,
    SavedCamera camera,
    ConnectionController connection,
  ) {
    final l10n = context.l10n;
    final linked =
        connection.camera?.serial == serial &&
        switch (connection.status) {
          ConnectionStatus.offline || ConnectionStatus.failed => false,
          ConnectionStatus.connecting ||
          ConnectionStatus.bluetooth ||
          ConnectionStatus.connected => true,
        };
    final state = DesktopCameraState.of(
      context,
      camera: camera,
      connection: connection,
      presence: presence,
    );
    return DesktopScaffold(
      title: camera.name,
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 20,
              children: [
                Center(
                  child: SizedBox(
                    width: 260,
                    child: CameraDrawing(body: camera.body),
                  ),
                ),
                DesktopCard(
                  children: [
                    DesktopRow(
                      title: state.text,
                      subtitle: camera.identityLine(l10n),
                      trailing: [
                        if (linked)
                          DesktopButton(
                            key: const Key('camera-disconnect'),
                            label: l10n.connectionSheetDisconnect,
                            size: DesktopButtonSize.small,
                            onPressed: () => unawaited(connection.disconnect()),
                          )
                        else
                          DesktopButton.primary(
                            key: const Key('camera-connect'),
                            label: l10n.camerasConnect,
                            size: DesktopButtonSize.small,
                            onPressed: onConnect,
                          ),
                      ],
                    ),
                    DesktopRow(
                      title: l10n.camerasDetailsTooltip,
                      onPressed: () =>
                          unawaited(CameraDetailsScreen.push(context, serial)),
                      trailing: const [
                        Icon(Icons.chevron_right_rounded, size: 18),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
