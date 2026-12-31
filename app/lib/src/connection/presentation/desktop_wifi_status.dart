import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/connection/domain/connection_controller.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_pressable.dart';
import 'package:grphoto/src/shared/widgets/desktop_sidebar_box.dart';
import 'package:grphoto/src/shared/widgets/desktop_sidebar_mode.dart';
import 'package:material_ui/material_ui.dart';

/// At the foot of the desktop sidebar while the computer is on the camera's
/// Wi-Fi: whether it is online, and the way to leave the Wi-Fi. Also when it is
/// still there after the app left ([ComputerNetwork.stillOnCamera]), with what
/// to do about that. In a rail it is an icon that opens the camera's page.
class DesktopWifiStatus extends StatelessWidget {
  const new({
    required this.onShowCamera,
    required this.onDisconnect,
    super.key,
  });

  final VoidCallback onShowCamera;
  final VoidCallback onDisconnect;

  @override
  Widget build(BuildContext context) {
    final connection = Provided.of<ConnectionController>(context);
    final computerNetwork = connection.environment.computerNetwork;
    return ListenableBuilder(
      listenable: Listenable.merge([connection, computerNetwork]),
      builder: (context, _) {
        final l10n = context.l10n;
        final network = computerNetwork.value;
        if (connection.inSession) {
          return _box(
            context,
            icon: switch (network?.staysOnline) {
              true => Icons.lan_outlined,
              false => Icons.public_off_rounded,
              null => Icons.wifi_rounded,
            },
            title: l10n.cameraWifiNoticeTitle,
            detail: switch (network?.staysOnline) {
              true => l10n.connectionDesktopOnline,
              false => l10n.connectionDesktopOffline,
              null => null,
            },
            canDisconnect: true,
          );
        }
        if (network?.stillOnCamera ?? false) {
          return _box(
            context,
            icon: Icons.wifi_rounded,
            title: l10n.connectionDesktopStillOnCameraTitle,
            detail: connection.isWifiOnly
                ? l10n.connectionDesktopGr2StillOnCamera
                : l10n.connectionDesktopStillOnCameraBody,
            canDisconnect: false,
          );
        }
        return const SizedBox.shrink();
      },
    );
  }

  Widget _box(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String? detail,
    required bool canDisconnect,
  }) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    if (DesktopSidebarMode.of(context).rail) {
      return DesktopPressable(
        onPressed: onShowCamera,
        radius: DesktopSidebarBox.radius,
        label: detail == null ? title : '$title\n$detail',
        tooltip: detail == null ? title : '$title\n$detail',
        builder: (context, press) => DesktopSidebarBox(
          hovered: press.hovered,
          child: Icon(icon, size: 18, color: c.t1),
        ),
      );
    }
    return DesktopSidebarBox(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          Text(
            title,
            style: TextStyle(fontWeight: FontWeight.w700, color: c.t1),
          ),
          if (detail != null) Text(detail, style: TextStyle(color: c.t2)),
          if (canDisconnect)
            DesktopPressable(
              key: const Key('sidebar-disconnect-wifi'),
              onPressed: onDisconnect,
              radius: 4,
              builder: (context, press) => Text(
                l10n.connectionDesktopDisconnectWifi,
                style: TextStyle(
                  fontWeight: FontWeight.w500,
                  color: c.accent,
                  decoration: press.hovered ? TextDecoration.underline : null,
                  decorationColor: c.accent,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
