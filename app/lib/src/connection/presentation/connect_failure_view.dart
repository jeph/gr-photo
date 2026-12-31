import 'dart:async';

import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/cameras/domain/saved_camera.dart';
import 'package:grphoto/src/cameras/presentation/camera_edit_wifi.dart';
import 'package:grphoto/src/connection/domain/connect_failure.dart';
import 'package:grphoto/src/connection/domain/connection_controller.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';
import 'package:grphoto/src/pairing/presentation/desktop_pairing_sheet.dart';
import 'package:grphoto/src/pairing/presentation/pairing_flow.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_button.dart';
import 'package:grphoto/src/shared/widgets/group.dart';
import 'package:grphoto/src/shared/widgets/number_tile.dart';
import 'package:grphoto/src/shared/widgets/trailing_fit.dart';
import 'package:grphoto/src/shared/window/desktop_layout.dart';
import 'package:material_ui/material_ui.dart';

const _smallSize = Size(0, 34);
const _smallPadding = EdgeInsets.symmetric(horizontal: 14);
const _smallText = TextStyle(
  fontFamily: GrFonts.ui,
  fontSize: 13,
  fontWeight: FontWeight.w600,
);
final ButtonStyle smallFilledStyle = FilledButton.styleFrom(
  minimumSize: _smallSize,
  padding: _smallPadding,
  textStyle: _smallText,
  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
);
final ButtonStyle smallOutlinedStyle = OutlinedButton.styleFrom(
  minimumSize: _smallSize,
  padding: _smallPadding,
  textStyle: _smallText,
  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
);

/// What went wrong, in a line.
String connectFailureTitle(
  AppLocalizations l10n,
  ConnectFailure failure,
  String cameraName, {
  bool wifiOnly = false,
}) => switch (failure.kind) {
  ConnectFailureKind.bluetoothOff => l10n.connectionFailureBluetoothOffTitle,
  ConnectFailureKind.bluetoothDenied =>
    l10n.connectionFailureBluetoothDeniedTitle,
  ConnectFailureKind.unreachable when wifiOnly =>
    l10n.connectionFailureGr2WifiTitle(cameraName),
  ConnectFailureKind.unreachable => l10n.connectionFailureUnreachableTitle(
    cameraName,
  ),
  ConnectFailureKind.needsPairing => l10n.connectionFailureNeedsPairingTitle(
    cameraName,
  ),
  ConnectFailureKind.wifi when wifiOnly => l10n.connectionFailureGr2WifiTitle(
    cameraName,
  ),
  ConnectFailureKind.wifi => l10n.connectionFailureWifiTitle(cameraName),
  ConnectFailureKind.wifiDeclined => l10n.connectionFailureWifiDeclinedTitle(
    cameraName,
  ),
  ConnectFailureKind.wifiVpn => l10n.connectionFailureWifiVpnTitle(cameraName),
  ConnectFailureKind.wifiAddressConflict => l10n.connectionFailureWifiTitle(
    cameraName,
  ),
  ConnectFailureKind.wifiOff => l10n.connectionFailureWifiOffTitle,
  ConnectFailureKind.wifiMissing => l10n.connectionFailureWifiMissingTitle,
  ConnectFailureKind.wifiRefused || ConnectFailureKind.wifiMovieMode =>
    l10n.connectionFailureWifiTitle(cameraName),
  ConnectFailureKind.cameraOff => l10n.connectionFailureCameraOffTitle(
    cameraName,
  ),
};

/// Why connecting failed, with the checks that fix it. It stays until Try
/// again (Turn on for a camera that turned off) or another camera is
/// chosen; pairing is never retried by itself.
class ConnectFailureView extends StatelessWidget {
  const new({
    required this.camera,
    required this.failure,
    required this.connection,
    super.key,
    this.onPairAgain,
    this.onEditWifi,
  });

  final SavedCamera camera;
  final ConnectFailure failure;
  final ConnectionController connection;

  /// Opens pairing in place of [PairingFlow.push]: the camera sheet closes
  /// itself first.
  final VoidCallback? onPairAgain;

  /// Defaults to [showEditWifiDialog].
  final VoidCallback? onEditWifi;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    final kind = failure.kind;
    final wifiOnly = camera.isWifiOnly;
    final title = connectFailureTitle(
      l10n,
      failure,
      camera.name,
      wifiOnly: wifiOnly,
    );
    final ssid = camera.wifiSsid;
    final body = switch (kind) {
      ConnectFailureKind.bluetoothOff => l10n.connectionFailureBluetoothOffBody(
        thisDevice,
      ),
      ConnectFailureKind.bluetoothDenied =>
        l10n.connectionFailureBluetoothDeniedBody(thisDevice),
      ConnectFailureKind.unreachable || ConnectFailureKind.wifi when wifiOnly =>
        ssid != null && ssid.isNotEmpty
            ? l10n.connectionFailureGr2WifiBody(ssid)
            : l10n.connectionFailureGr2WifiBodyNoSsid,
      ConnectFailureKind.unreachable => l10n.connectionFailureUnreachableBody,
      ConnectFailureKind.needsPairing => l10n.connectionFailureNeedsPairingBody(
        thisDevice,
      ),
      ConnectFailureKind.wifi => l10n.connectionFailureWifiBody(thisDevice),
      ConnectFailureKind.wifiDeclined => l10n.connectionFailureWifiDeclinedBody,
      ConnectFailureKind.wifiVpn => l10n.connectionFailureWifiVpnBody(
        thisDevice,
      ),
      ConnectFailureKind.wifiAddressConflict =>
        l10n.connectionFailureWifiAddressesBody,
      ConnectFailureKind.wifiOff => l10n.connectionFailureWifiOffBody,
      ConnectFailureKind.wifiMissing => l10n.connectionFailureWifiMissingBody,
      ConnectFailureKind.wifiRefused => l10n.connectionFailureWifiRefusedBody,
      ConnectFailureKind.wifiMovieMode =>
        l10n.connectionFailureWifiMovieModeBody,
      ConnectFailureKind.cameraOff => l10n.connectionFailureCameraOffBody,
    };
    final pairAgain =
        onPairAgain ??
        () => unawaited(
          usesDesktopLayout
              ? DesktopPairingSheet.show(context)
              : PairingFlow.push(context),
        );
    void editWifi() {
      if (onEditWifi case final callback?) {
        callback();
        return;
      }
      unawaited(() async {
        final saved = await showEditWifiDialog(context, camera);
        if (saved) unawaited(connection.joinWifi());
      }());
    }

    final bluetoothSettingMenu = camera.body.supports(
      CameraFeature.bluetoothSettingMenu,
    );
    final checks = wifiOnly
        ? switch (kind) {
            ConnectFailureKind.wifi ||
            ConnectFailureKind.unreachable ||
            ConnectFailureKind.wifiVpn => [
              GroupRow(
                icon: Icons.wifi_rounded,
                title: l10n.connectionFailureGr2CheckWifiOnTitle,
                subtitle: l10n.connectionFailureGr2CheckWifiOnBody,
              ),
              GroupRow(
                icon: Icons.edit_outlined,
                title: l10n.connectionFailureGr2CheckDetailsTitle,
                subtitle: l10n.connectionFailureGr2CheckDetailsBody,
                trailing: TrailingFit(
                  child: usesDesktopLayout
                      ? DesktopButton(
                          key: const Key('connect-edit-wifi'),
                          label: l10n.connectionFailureGr2EditWifi,
                          onPressed: editWifi,
                        )
                      : TextButton(
                          key: const Key('connect-edit-wifi'),
                          onPressed: editWifi,
                          child: Text(l10n.connectionFailureGr2EditWifi),
                        ),
                ),
              ),
              GroupRow(
                icon: Icons.vpn_lock_rounded,
                title: l10n.connectionFailureGr2CheckVpnTitle,
                subtitle: l10n.connectionFailureGr2CheckVpnBody,
              ),
            ],
            _ => const <Widget>[],
          }
        : switch (kind) {
            ConnectFailureKind.unreachable => [
              GroupRow(
                icon: Icons.battery_std_rounded,
                title: l10n.connectionFailureCheckBattery,
              ),
              GroupRow(
                icon: Icons.bluetooth_rounded,
                title: bluetoothSettingMenu
                    ? l10n.connectionFailureCheckActionModeBluetoothSetting
                    : l10n.connectionFailureCheckActionMode,
                subtitle: bluetoothSettingMenu
                    ? l10n.connectionFailureCheckActionModePathBluetoothSetting
                    : l10n.connectionFailureCheckActionModePath,
              ),
              GroupRow(
                icon: Icons.info_outline_rounded,
                title: l10n.connectionFailureCheckForgotten(thisDevice),
                subtitle: l10n.connectionFailureCheckForgottenHint(thisDevice),
                trailing: TrailingFit(
                  child: usesDesktopLayout
                      ? DesktopButton(
                          key: const Key('connect-pair-again'),
                          label: l10n.connectionFailurePairAgain,
                          onPressed: pairAgain,
                        )
                      : TextButton(
                          key: const Key('connect-pair-again'),
                          onPressed: pairAgain,
                          child: Text(l10n.connectionFailurePairAgain),
                        ),
                ),
              ),
            ],
            ConnectFailureKind.needsPairing => [
              GroupRow(
                leading: const NumberTile(1),
                title: l10n.connectionFailurePairStep1(thisDevice),
              ),
              GroupRow(
                leading: const NumberTile(2),
                title: l10n.connectionFailurePairStep2(thisDevice),
              ),
              GroupRow(
                leading: const NumberTile(3),
                title: l10n.connectionFailurePairStep3,
              ),
            ],
            ConnectFailureKind.wifi => [
              GroupRow(
                icon: Icons.wifi_rounded,
                title: l10n.connectionFailureCheckStayClose(thisDevice),
              ),
              GroupRow(
                icon: Icons.check_circle_outline_rounded,
                title: l10n.connectionFailureCheckAllowJoin(thisDevice),
              ),
            ],
            ConnectFailureKind.wifiVpn => [
              GroupRow(
                icon: Icons.vpn_lock_rounded,
                title: l10n.connectionFailureCheckVpnExclude,
              ),
              GroupRow(
                icon: Icons.vpn_key_off_rounded,
                title: l10n.connectionFailureCheckVpnOff,
              ),
            ],
            ConnectFailureKind.bluetoothOff ||
            ConnectFailureKind.bluetoothDenied ||
            ConnectFailureKind.wifiDeclined ||
            ConnectFailureKind.wifiAddressConflict ||
            ConnectFailureKind.wifiOff ||
            ConnectFailureKind.wifiMissing ||
            ConnectFailureKind.wifiRefused ||
            ConnectFailureKind.wifiMovieMode ||
            ConnectFailureKind.cameraOff => const <Widget>[],
          };
    final detail = _detail(l10n);
    final retryLabel = switch (kind) {
      ConnectFailureKind.wifiDeclined => l10n.connectionFailureJoinWifi,
      ConnectFailureKind.cameraOff => l10n.connectionFailureTurnOn,
      _ => l10n.connectionFailureTryAgain,
    };
    // Wi-Fi failures keep the Bluetooth link; only Wi-Fi is tried again,
    // which turns a camera that is off on first.
    void retry() => unawaited(
      failure.step == ConnectStep.wifi || wifiOnly
          ? connection.joinWifi()
          : connection.connect(),
    );
    return Column(
      key: Key('connect-failed-${kind.name}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 14),
        Text(
          title,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: c.t1,
          ),
        ),
        const SizedBox(height: 4),
        Text(body, style: TextStyle(fontSize: 13.5, height: 1.45, color: c.t2)),
        if (checks.isNotEmpty) ...[
          const SizedBox(height: 12),
          GroupBox(margin: EdgeInsets.zero, color: c.s2, children: checks),
        ],
        if (detail != null) ...[
          const SizedBox(height: 10),
          Text(
            detail,
            style: GrFonts.monoStyle(context, size: 11, color: c.t3),
          ),
        ],
        const SizedBox(height: 14),
        if (usesDesktopLayout)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (kind == ConnectFailureKind.needsPairing) ...[
                DesktopButton.primary(
                  key: const Key('connect-pair-again'),
                  label: l10n.connectionFailurePairAgain,
                  onPressed: pairAgain,
                ),
                DesktopButton(
                  key: const Key('connect-retry'),
                  label: retryLabel,
                  onPressed: retry,
                ),
              ] else
                DesktopButton.primary(
                  key: const Key('connect-retry'),
                  label: retryLabel,
                  onPressed: retry,
                ),
            ],
          )
        else if (kind == ConnectFailureKind.needsPairing) ...[
          FilledButton(
            key: const Key('connect-pair-again'),
            style: smallFilledStyle,
            onPressed: pairAgain,
            child: Text(l10n.connectionFailurePairAgain),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            key: const Key('connect-retry'),
            style: smallOutlinedStyle,
            onPressed: retry,
            child: Text(retryLabel),
          ),
        ] else
          FilledButton(
            key: const Key('connect-retry'),
            style: smallFilledStyle,
            onPressed: retry,
            child: Text(retryLabel),
          ),
      ],
    );
  }

  /// The small technical line under the checks.
  String? _detail(AppLocalizations l10n) {
    if (failure.kind == ConnectFailureKind.wifiDeclined) return null;
    if (failure.loss case final loss?) {
      return switch (loss) {
        ConnectLoss.bluetooth => l10n.connectionFailureDetailLostBluetooth,
        ConnectLoss.camera => l10n.connectionFailureDetailLostCamera,
        ConnectLoss.wifi => l10n.connectionFailureDetailLostWifi,
      };
    }
    if (failure.detail case final detail?) {
      return l10n.connectionFailureDetailError(detail);
    }
    return switch (failure.kind) {
      ConnectFailureKind.bluetoothOff =>
        l10n.connectionFailureDetailBluetoothOff,
      ConnectFailureKind.bluetoothDenied =>
        l10n.connectionFailureDetailBluetoothDenied,
      _ => null,
    };
  }
}
