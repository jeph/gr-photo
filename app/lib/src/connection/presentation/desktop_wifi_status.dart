import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/connection/domain/connection_controller.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_pressable.dart';
import 'package:grphoto/src/shared/widgets/desktop_scaffold.dart';
import 'package:grphoto/src/shared/widgets/desktop_sidebar_box.dart';
import 'package:material_ui/material_ui.dart';

/// At the foot of the desktop sidebar while the computer is on the camera's
/// Wi-Fi, with the way to leave it. In a rail it is an icon that opens the
/// camera's page.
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
    return ListenableBuilder(
      listenable: connection,
      builder: (context, _) =>
          connection.inSession ? _box(context) : const SizedBox.shrink(),
    );
  }

  Widget _box(BuildContext context) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    if (isNarrowDesktop(context)) {
      return DesktopPressable(
        onPressed: onShowCamera,
        radius: DesktopSidebarBox.radius,
        label: l10n.cameraWifiNoticeTitle,
        tooltip: l10n.cameraWifiNoticeTitle,
        builder: (context, press) => DesktopSidebarBox(
          hovered: press.hovered,
          child: Icon(Icons.wifi_rounded, size: 18, color: c.t1),
        ),
      );
    }
    return DesktopSidebarBox(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          Text(
            l10n.cameraWifiNoticeTitle,
            style: TextStyle(fontWeight: FontWeight.w700, color: c.t1),
          ),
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
