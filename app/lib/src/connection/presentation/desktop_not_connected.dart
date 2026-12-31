import 'package:flutter/foundation.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/connection/domain/connect_failure.dart';
import 'package:grphoto/src/connection/domain/connection_controller.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';
import 'package:grphoto/src/connection/presentation/connect_failure_view.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_button.dart';
import 'package:grphoto/src/shared/widgets/desktop_card.dart';
import 'package:material_ui/material_ui.dart';

/// Says on a page of the desktop window that the camera is not connected, or
/// why connecting failed, with the way to connect. For a page to show while
/// [ConnectionController.needsConnect]: alone, or above what it still has.
class DesktopNotConnected extends StatelessWidget {
  const new({required this.onConnect, super.key});

  /// Connects what the page needs (`DesktopNavigation.connect`).
  final VoidCallback onConnect;

  @override
  Widget build(BuildContext context) {
    final connection = Provided.of<ConnectionController>(context);
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: ListenableBuilder(
            listenable: connection,
            builder: (context, _) =>
                DesktopCard(children: [_content(context, connection)]),
          ),
        ),
      ),
    );
  }

  Widget _content(BuildContext context, ConnectionController connection) {
    final failure = connection.failure;
    final camera = connection.camera;
    // Not joining is what the user chose, and no failure to explain.
    if (failure != null &&
        camera != null &&
        failure.kind != ConnectFailureKind.wifiDeclined) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 2, 16, 16),
        child: ConnectFailureView(
          camera: camera,
          failure: failure,
          connection: connection,
        ),
      );
    }
    final l10n = context.l10n;
    // Then only the camera's Wi-Fi is missing, or Bluetooth is on its way.
    final wifi = switch (connection.status) {
      ConnectionStatus.bluetooth || ConnectionStatus.connecting => true,
      ConnectionStatus.offline ||
      ConnectionStatus.failed ||
      ConnectionStatus.connected => false,
    };
    return Padding(
      padding: const EdgeInsets.all(14),
      child: Row(
        key: const Key('not-connected'),
        spacing: 12,
        children: [
          Icon(
            wifi ? Icons.wifi_off_rounded : Icons.bluetooth_disabled_rounded,
            size: 19,
            color: GrColors.of(context).t2,
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 3,
              children: [
                Text(
                  wifi
                      ? l10n.connectionDesktopNotOnWifi
                      : l10n.geotagStatusWaitingForCamera,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                if (wifi) _WifiCost(connection.environment.computerNetwork),
              ],
            ),
          ),
          DesktopButton.primary(
            key: const Key('page-connect'),
            label: l10n.camerasConnect,
            onPressed: onConnect,
          ),
        ],
      ),
    );
  }
}

/// What joining the camera's Wi-Fi does to the Mac's internet, as cables come
/// and go. A Mac still on a camera's Wi-Fi has none to lose.
class _WifiCost extends StatelessWidget {
  const new(this.network);

  final ValueListenable<ComputerNetwork?> network;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: network,
    builder: (context, network, _) {
      if (network?.stillOnCamera ?? false) return const SizedBox.shrink();
      final l10n = context.l10n;
      return Text(
        network?.staysOnline ?? false
            ? l10n.connectionDesktopWifiOnline
            : l10n.connectionDesktopWifiOffline,
        style: TextStyle(
          fontSize: 13,
          height: 1.45,
          color: GrColors.of(context).t2,
        ),
      );
    },
  );
}
