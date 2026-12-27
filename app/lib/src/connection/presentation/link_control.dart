import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/connection/domain/camera_power_change.dart';
import 'package:grphoto/src/connection/domain/connection_controller.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';

enum LinkAction {
  connect,

  /// Stops connecting.
  cancel,
  disconnect,

  /// Turns on a camera that is off, which links it again.
  turnOn;

  String label(AppLocalizations l10n) => switch (this) {
    connect => l10n.camerasConnect,
    cancel => l10n.camerasCancel,
    disconnect => l10n.connectionSheetDisconnect,
    turnOn => l10n.connectionSheetTurnOn,
  };
}

/// What one link of the current camera, Bluetooth or Wi-Fi, is doing, in
/// words, and what can be done about it.
///
/// Disconnecting Bluetooth ends the session, Wi-Fi included; disconnecting
/// Wi-Fi keeps Bluetooth.
@immutable
final class LinkControl {
  const new(this.state, {this.action, this.run});

  factory bluetooth(AppLocalizations l10n, ConnectionController connection) {
    void disconnect() => unawaited(connection.disconnect());
    switch (connection.status) {
      case ConnectionStatus.offline || ConnectionStatus.failed:
        return LinkControl(
          l10n.connectionPillNotConnected,
          action: LinkAction.connect,
          run: () => unawaited(connection.connect()),
        );
      case ConnectionStatus.connecting
          when connection.step == ConnectStep.bluetooth:
        return LinkControl(
          l10n.connectionPillConnecting,
          action: LinkAction.cancel,
          run: disconnect,
        );
      case ConnectionStatus.connecting ||
          ConnectionStatus.bluetooth ||
          ConnectionStatus.connected:
        // The session outlives its link, which the camera drops when it is
        // woken or turned off.
        final linked = connection.cameraSession?.bleLinked ?? false;
        final powerChange = connection.powerChange;
        final linking = connection.bleLinking || powerChange != null;
        if (linked || linking) {
          return LinkControl(
            linked
                ? l10n.connectionSheetConnected
                : switch (powerChange) {
                    CameraPowerChange.on => l10n.connectionPillTurningOn,
                    CameraPowerChange.off => l10n.connectionPillTurningOff,
                    null => l10n.connectionPillReconnecting,
                  },
            action: LinkAction.disconnect,
            run: disconnect,
          );
        }
        // There is no link to disconnect: turning the camera on is what
        // links it again.
        if (connection.parked) {
          return LinkControl(
            l10n.connectionPillCameraOff,
            action: LinkAction.turnOn,
            run: () => unawaited(connection.powerOn()),
          );
        }
        // The reconnect gave up while the camera's Wi-Fi is in use, which
        // carries on without the link: it is linked again only once the
        // Wi-Fi is left, which the Wi-Fi's own control does.
        return LinkControl(l10n.connectionPillNotConnected);
    }
  }

  factory wifi(AppLocalizations l10n, ConnectionController connection) {
    void disconnect() => unawaited(connection.disconnectWifi());
    final reconnecting = connection.reconnecting;
    switch (connection.status) {
      case ConnectionStatus.connected:
        return LinkControl(
          !reconnecting
              ? l10n.connectionSheetConnected
              : connection.cameraOff
              ? l10n.connectionPillCameraOff
              : l10n.connectionPillReconnecting,
          action: LinkAction.disconnect,
          run: disconnect,
        );
      case ConnectionStatus.connecting when connection.step == ConnectStep.wifi:
        return LinkControl(
          reconnecting
              ? l10n.connectionPillReconnecting
              : l10n.connectionPillConnecting,
          action: LinkAction.cancel,
          run: disconnect,
        );
      case ConnectionStatus.offline ||
          ConnectionStatus.failed ||
          ConnectionStatus.connecting ||
          ConnectionStatus.bluetooth:
        return LinkControl(
          l10n.connectionPillNotConnected,
          action: LinkAction.connect,
          run: () => unawaited(connection.joinWifi()),
        );
    }
  }

  final String state;

  /// Null when nothing can be done, as is [run].
  final LinkAction? action;
  final VoidCallback? run;
}
