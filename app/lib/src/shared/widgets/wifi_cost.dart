import 'package:flutter/foundation.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:material_ui/material_ui.dart';

/// What joining the camera's Wi-Fi does to the Mac's internet, as cables come
/// and go. A Mac still on a camera's Wi-Fi has none to lose.
class WifiCost extends StatelessWidget {
  const new(this.network, {required this.wifiOnly, super.key});

  static TextStyle style(BuildContext context) =>
      TextStyle(fontSize: 13, height: 1.45, color: GrColors.of(context).t2);

  final ValueListenable<ComputerNetwork?> network;

  /// The camera has Wi-Fi alone, so the Mac is not back on its own network by
  /// itself when the camera stays on.
  final bool wifiOnly;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: network,
    builder: (context, network, _) {
      if (network?.stillOnCamera ?? false) return const SizedBox.shrink();
      final l10n = context.l10n;
      return Text(
        network?.staysOnline ?? false
            ? l10n.connectionDesktopWifiOnline
            : wifiOnly
            ? l10n.connectionDesktopGr2Offline
            : l10n.connectionDesktopWifiOffline,
        style: style(context),
      );
    },
  );
}
