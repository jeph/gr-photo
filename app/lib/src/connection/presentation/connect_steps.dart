import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/connection/domain/connection_controller.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';
import 'package:grphoto/src/shared/widgets/gr_step_list.dart';
import 'package:grphoto/src/shared/window/desktop_layout.dart';
import 'package:material_ui/material_ui.dart';

/// Bluetooth, then Wi-Fi, where the Library and live view wait for the
/// camera's Wi-Fi.
class ConnectSteps extends StatelessWidget {
  const new({required this.connection, super.key});

  final ConnectionController connection;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final wifiOnly = connection.camera?.isWifiOnly ?? false;
    final joining =
        connection.status == ConnectionStatus.connecting &&
        connection.step == ConnectStep.wifi;
    final wifiState = joining
        ? GrStepState.now
        : connection.status == ConnectionStatus.connected
        ? GrStepState.done
        : GrStepState.todo;
    if (wifiOnly) {
      final ssid = connection.camera?.wifiSsid;
      return GrStepList(
        steps: [
          GrStep(
            ssid != null
                ? l10n.wifiSetupStepJoining(ssid)
                : l10n.connectionStepWifi,
            wifiState,
          ),
        ],
      );
    }
    final linked = switch (connection.status) {
      ConnectionStatus.bluetooth || ConnectionStatus.connected => true,
      ConnectionStatus.connecting => connection.step == ConnectStep.wifi,
      ConnectionStatus.offline || ConnectionStatus.failed => false,
    };
    return GrStepList(
      steps: [
        GrStep(
          linked
              ? l10n.connectionStepBluetoothConnected
              : l10n.connectionStepBluetoothConnecting,
          linked ? GrStepState.done : GrStepState.now,
        ),
        GrStep(
          l10n.connectionStepWifi,
          wifiState,
          detail: usesDesktopLayout && joining
              ? l10n.connectionDesktopWifiStart
              : null,
        ),
      ],
    );
  }
}
