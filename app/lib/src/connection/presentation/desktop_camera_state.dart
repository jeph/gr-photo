import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/cameras/domain/camera_presence.dart';
import 'package:grphoto/src/cameras/domain/saved_camera.dart';
import 'package:grphoto/src/cameras/presentation/seen_camera.dart';
import 'package:grphoto/src/connection/domain/connect_failure.dart';
import 'package:grphoto/src/connection/domain/connection_controller.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';
import 'package:grphoto/src/connection/domain/link_state.dart';
import 'package:grphoto/src/connection/presentation/camera_pill.dart'
    show formatBattery;
import 'package:grphoto/src/connection/presentation/link_label_text.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:material_ui/material_ui.dart';

/// What the desktop window says of a camera: its link while it has one,
/// else whether the scan sees it.
@immutable
final class DesktopCameraState {
  const new(this.text, this.color);

  factory of(
    BuildContext context, {
    required SavedCamera camera,
    required ConnectionController connection,
    required CameraPresence presence,
  }) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    final current = connection.camera?.serial == camera.serial;
    final gone = switch (connection.status) {
      ConnectionStatus.offline => true,
      ConnectionStatus.failed =>
        connection.failure?.kind == ConnectFailureKind.unreachable,
      ConnectionStatus.connecting ||
      ConnectionStatus.bluetooth ||
      ConnectionStatus.connected => false,
    };
    if (!current || gone) {
      final seen = SeenCamera.of(presence, camera);
      return DesktopCameraState(
        seen?.text(l10n) ?? l10n.connectionPillNotConnected,
        c.t3,
      );
    }
    if (connection.parked) {
      return DesktopCameraState(l10n.connectionPillCameraOff, c.t3);
    }
    final link = LinkState.of(connection);
    final words = link.label.text(l10n);
    final battery = connection.cameraStatus?.battery;
    return DesktopCameraState(
      link.kind == LinkKind.connected && battery != null
          ? l10n.connectionDesktopStateWithBattery(
              words,
              formatBattery(context, battery),
            )
          : words,
      switch (link.kind) {
        LinkKind.offline => c.t3,
        LinkKind.connecting || LinkKind.reconnecting => c.accent,
        LinkKind.connected => c.ok,
        LinkKind.failed => c.danger,
      },
    );
  }

  final String text;

  /// Of the dot before [text].
  final Color color;
}
