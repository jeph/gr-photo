import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/connection/domain/link_state.dart';

extension LinkLabelText on LinkLabel {
  String text(AppLocalizations l10n) => switch (this) {
    LinkLabel.offline => l10n.connectionPillOffline,
    LinkLabel.notConnected => l10n.connectionPillNotConnected,
    LinkLabel.connecting => l10n.connectionPillConnecting,
    LinkLabel.connectingWifi => l10n.connectionPillConnectingWifi,
    LinkLabel.reconnecting => l10n.connectionPillReconnecting,
    LinkLabel.bluetooth => l10n.connectionPillBluetooth,
    LinkLabel.wifi => l10n.connectionPillWifi,
    LinkLabel.cameraOff => l10n.connectionPillCameraOff,
    LinkLabel.turningOn => l10n.connectionPillTurningOn,
    LinkLabel.turningOff => l10n.connectionPillTurningOff,
  };
}
