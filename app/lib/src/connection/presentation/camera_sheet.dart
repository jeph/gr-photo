import 'dart:async';

import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/cameras/domain/camera_store.dart';
import 'package:grphoto/src/cameras/domain/saved_camera.dart';
import 'package:grphoto/src/cameras/presentation/camera_drawing.dart';
import 'package:grphoto/src/cameras/presentation/camera_identity.dart';
import 'package:grphoto/src/connection/domain/camera_power_change.dart';
import 'package:grphoto/src/connection/domain/connection_controller.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';
import 'package:grphoto/src/connection/presentation/camera_pill.dart';
import 'package:grphoto/src/connection/presentation/connect_failure_view.dart';
import 'package:grphoto/src/connection/presentation/storage_counts.dart';
import 'package:grphoto/src/pairing/presentation/pairing_flow.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/group.dart';
import 'package:grphoto/src/shared/widgets/trailing_fit.dart';
import 'package:material_ui/material_ui.dart';

Future<void> showCameraSheet(BuildContext context) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => const CameraSheet(),
    );

/// The current camera's connection: why the last attempt failed, battery
/// and storage while on the camera's Wi-Fi, and a row each for Bluetooth
/// and Wi-Fi. Disconnecting Bluetooth ends the session, Wi-Fi included;
/// disconnecting Wi-Fi keeps Bluetooth. Either one closes the camera's
/// pages.
class CameraSheet extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    final cameras = Provided.of<CameraStore>(context);
    final connection = Provided.of<ConnectionController>(context);
    return ListenableBuilder(
      listenable: Listenable.merge([cameras, connection]),
      builder: (context, _) {
        final camera = cameras.current;
        if (camera == null) return const SizedBox(height: 120);
        final l10n = context.l10n;
        // Bluetooth failures end the link; Wi-Fi ones are kept next to it.
        final failure = switch (connection.status) {
          ConnectionStatus.failed ||
          ConnectionStatus.bluetooth => connection.failure,
          _ => null,
        };
        return SingleChildScrollView(
          key: const Key('camera-sheet'),
          padding: const EdgeInsets.only(bottom: 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Header(camera: camera),
              if (failure != null)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: ConnectFailureView(
                    camera: camera,
                    failure: failure,
                    connection: connection,
                    onPairAgain: () {
                      Navigator.of(context).pop();
                      unawaited(PairingFlow.push(context));
                    },
                  ),
                ),
              if (connection.status == ConnectionStatus.connected)
                _StatusTiles(status: connection.cameraStatus),
              SectionLabel(l10n.connectionSheetLink),
              GroupBox(
                children: [
                  if (!camera.isWifiOnly) _bluetoothRow(l10n, connection),
                  _wifiRow(l10n, connection, camera),
                ],
              ),
              if (camera.body.supports(CameraFeature.httpPowerOff) &&
                  connection.status == ConnectionStatus.connected) ...[
                SectionLabel(l10n.connectionSheetSectionCamera),
                GroupBox(
                  children: [
                    _PowerOffRow(camera: camera, connection: connection),
                  ],
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  static _LinkRow _bluetoothRow(
    AppLocalizations l10n,
    ConnectionController connection,
  ) {
    const name = 'bluetooth';
    const icon = Icons.bluetooth_rounded;
    final title = l10n.connectionSheetLinkBluetooth;
    void disconnect() => unawaited(connection.disconnect());
    switch (connection.status) {
      case ConnectionStatus.offline || ConnectionStatus.failed:
        return _LinkRow(
          name: name,
          icon: icon,
          title: title,
          state: l10n.connectionPillNotConnected,
          action: _LinkAction.connect,
          onPressed: () => unawaited(connection.connect()),
        );
      case ConnectionStatus.connecting
          when connection.step == ConnectStep.bluetooth:
        return _LinkRow(
          name: name,
          icon: icon,
          title: title,
          state: l10n.connectionPillConnecting,
          action: _LinkAction.cancel,
          onPressed: disconnect,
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
          return _LinkRow(
            name: name,
            icon: icon,
            title: title,
            state: linked
                ? l10n.connectionSheetConnected
                : switch (powerChange) {
                    CameraPowerChange.on => l10n.connectionPillTurningOn,
                    CameraPowerChange.off => l10n.connectionPillTurningOff,
                    null => l10n.connectionPillReconnecting,
                  },
            action: _LinkAction.disconnect,
            onPressed: disconnect,
          );
        }
        // There is no link to disconnect: turning the camera on is what
        // links it again.
        if (connection.parked) {
          return _LinkRow(
            name: name,
            icon: icon,
            title: title,
            state: l10n.connectionPillCameraOff,
            action: _LinkAction.turnOn,
            onPressed: () => unawaited(connection.powerOn()),
          );
        }
        // The reconnect gave up while the camera's Wi-Fi is in use, which
        // carries on without the link: it is linked again only once the
        // Wi-Fi is left, which the Wi-Fi row does.
        return _LinkRow(
          name: name,
          icon: icon,
          title: title,
          state: l10n.connectionPillNotConnected,
        );
    }
  }

  static _LinkRow _wifiRow(
    AppLocalizations l10n,
    ConnectionController connection,
    SavedCamera camera,
  ) {
    const name = 'wifi';
    const icon = Icons.wifi_rounded;
    final title = l10n.connectionSheetLinkWifi;
    void disconnect() => unawaited(connection.disconnectWifi());
    final reconnecting = connection.reconnecting;
    final ssid = camera.isWifiOnly ? camera.wifiSsid : null;
    String subtitle(String state) => ssid != null && ssid.isNotEmpty
        ? l10n.connectionSheetWifiSsidState(ssid, state)
        : state;
    switch (connection.status) {
      case ConnectionStatus.connected:
        return _LinkRow(
          name: name,
          icon: icon,
          title: title,
          state: subtitle(
            !reconnecting
                ? l10n.connectionSheetConnected
                : connection.cameraOff
                ? l10n.connectionPillCameraOff
                : l10n.connectionPillReconnecting,
          ),
          action: _LinkAction.disconnect,
          onPressed: disconnect,
        );
      case ConnectionStatus.connecting when connection.step == ConnectStep.wifi:
        return _LinkRow(
          name: name,
          icon: icon,
          title: title,
          state: subtitle(
            reconnecting
                ? l10n.connectionPillReconnecting
                : l10n.connectionPillConnecting,
          ),
          action: _LinkAction.cancel,
          onPressed: disconnect,
        );
      case ConnectionStatus.offline ||
          ConnectionStatus.failed ||
          ConnectionStatus.connecting ||
          ConnectionStatus.bluetooth:
        return _LinkRow(
          name: name,
          icon: icon,
          title: title,
          state: subtitle(l10n.connectionPillNotConnected),
          action: _LinkAction.connect,
          onPressed: () => unawaited(
            camera.isWifiOnly ? connection.connect() : connection.joinWifi(),
          ),
        );
    }
  }
}

enum _LinkAction {
  connect,

  /// Stops connecting.
  cancel,
  disconnect,

  /// Turns on a camera that is off, which links it again.
  turnOn,
}

/// What one link, Bluetooth or Wi-Fi, is doing, and a button for what can
/// be done about it.
class _LinkRow extends StatelessWidget {
  const new({
    required this.name,
    required this.icon,
    required this.title,
    required this.state,
    this.action,
    this.onPressed,
  });

  /// `bluetooth` or `wifi`, for the row's keys.
  final String name;
  final IconData icon;
  final String title;
  final String state;

  /// Null for a row without a button.
  final _LinkAction? action;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final action = this.action;
    return GroupRow(
      key: Key('camera-sheet-$name'),
      icon: icon,
      title: title,
      subtitle: state,
      trailing: action == null
          ? null
          : TrailingFit(
              child: OutlinedButton(
                key: Key('camera-sheet-$name-${action.name}'),
                style: smallOutlinedStyle,
                onPressed: onPressed,
                child: Text(switch (action) {
                  _LinkAction.connect => l10n.camerasConnect,
                  _LinkAction.cancel => l10n.camerasCancel,
                  _LinkAction.disconnect => l10n.connectionSheetDisconnect,
                  _LinkAction.turnOn => l10n.connectionSheetTurnOn,
                }),
              ),
            ),
    );
  }
}

class _StatusTiles extends StatelessWidget {
  const new({required this.status});

  final CameraStatus? status;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    final battery = status?.battery;
    final storages = status?.storages ?? const <CameraStorage>[];
    return Padding(
      key: const Key('camera-sheet-connected'),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      // The storage tile grows with a second storage; the battery tile
      // follows its height.
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: _Tile(
                key: const Key('camera-sheet-battery-tile'),
                label: l10n.connectionSheetBattery,
                value: _Fit(
                  child: Text(
                    battery == null ? '—' : formatBattery(context, battery),
                    key: const Key('camera-sheet-battery'),
                    style: GrFonts.monoStyle(context, size: 20, color: c.t1),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _Tile(
                key: const Key('camera-sheet-storage-tile'),
                label: l10n.connectionSheetStorage,
                value: StorageCounts(
                  key: const Key('camera-sheet-storage'),
                  storages: storages,
                  lineKeyPrefix: 'camera-sheet-storage',
                  soloSize: 20,
                ),
                caption: storages.any((s) => s.present)
                    ? l10n.connectionSheetShotsLeft
                    : null,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const new({required this.camera});

  final SavedCamera camera;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 6, 20, 6),
      child: Row(
        children: [
          SizedBox(
            width: 64,
            child: ExcludeSemantics(
              child: CameraDrawing(
                key: const Key('camera-sheet-drawing'),
                body: camera.body,
                strokeWidth: 1.1,
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      camera.name,
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -.2,
                        color: c.t1,
                      ),
                    ),
                    if (camera.isExperimental) const ExperimentalBadge(),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  camera.identityLine(context.l10n),
                  style: GrFonts.monoStyle(context),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  const new({
    required this.label,
    required this.value,
    this.caption,
    super.key,
  });

  final String label;
  final Widget value;
  final String? caption;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: c.s1,
        borderRadius: BorderRadius.circular(GrRadii.lg),
        border: Border.all(color: c.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.l10n.upperCase(label),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              letterSpacing: context.l10n.capitalSpacing(.5),
              color: c.t2,
            ),
          ),
          const SizedBox(height: 6),
          value,
          if (caption case final caption?)
            Text(caption, style: TextStyle(fontSize: 10.5, color: c.t3)),
        ],
      ),
    );
  }
}

/// Shrinks one line to the tile's width instead of wrapping or overflowing
/// it at large text sizes.
class _Fit extends StatelessWidget {
  const new({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    alignment: Alignment.centerLeft,
    child: child,
  );
}

/// Powers a Wi-Fi-only camera (GR II) off over HTTP (`POST /v1/device/finish`).
class _PowerOffRow extends StatelessWidget {
  const new({required this.camera, required this.connection});

  final SavedCamera camera;
  final ConnectionController connection;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final busy = connection.powerChange != null;
    return GroupRow(
      key: const Key('camera-sheet-power-off'),
      icon: Icons.power_settings_new_rounded,
      title: l10n.connectionSheetPowerOffTitle,
      subtitle: l10n.connectionSheetPowerOffSubtitle(camera.name),
      trailing: TrailingFit(
        child: OutlinedButton(
          key: const Key('camera-sheet-power-off-button'),
          style: smallOutlinedStyle,
          onPressed: busy ? null : () => unawaited(connection.powerOff()),
          child: Text(l10n.connectionSheetPowerOffAction),
        ),
      ),
    );
  }
}
