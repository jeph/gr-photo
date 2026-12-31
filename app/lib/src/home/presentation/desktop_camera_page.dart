import 'dart:async';

import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/cameras/domain/camera_presence.dart';
import 'package:grphoto/src/cameras/domain/camera_store.dart';
import 'package:grphoto/src/cameras/domain/forget_camera.dart';
import 'package:grphoto/src/cameras/domain/saved_camera.dart';
import 'package:grphoto/src/cameras/presentation/camera_drawing.dart';
import 'package:grphoto/src/cameras/presentation/camera_edit_wifi.dart';
import 'package:grphoto/src/cameras/presentation/camera_forget.dart';
import 'package:grphoto/src/cameras/presentation/camera_identity.dart';
import 'package:grphoto/src/cameras/presentation/camera_rename.dart';
import 'package:grphoto/src/cameras/presentation/seen_camera.dart';
import 'package:grphoto/src/connection/domain/connect_failure.dart';
import 'package:grphoto/src/connection/domain/connection_controller.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';
import 'package:grphoto/src/connection/presentation/camera_pill.dart'
    show batteryIcon, formatBattery;
import 'package:grphoto/src/connection/presentation/connect_failure_view.dart';
import 'package:grphoto/src/connection/presentation/leave_wifi_only.dart';
import 'package:grphoto/src/connection/presentation/link_control.dart';
import 'package:grphoto/src/connection/presentation/link_label_text.dart';
import 'package:grphoto/src/connection/presentation/storage_counts.dart';
import 'package:grphoto/src/geotag/domain/geotag_controller.dart';
import 'package:grphoto/src/home/presentation/camera_power.dart';
import 'package:grphoto/src/shared/format/format.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_button.dart';
import 'package:grphoto/src/shared/widgets/desktop_card.dart';
import 'package:grphoto/src/shared/widgets/desktop_pressable.dart';
import 'package:grphoto/src/shared/widgets/desktop_scaffold.dart';
import 'package:grphoto/src/shared/widgets/desktop_switch.dart';
import 'package:grphoto/src/shared/window/desktop_layout.dart';
import 'package:material_ui/material_ui.dart';

/// A saved camera in the desktop window, linked or not. Showing it connects
/// to nothing. It is mostly the current camera's; for another one it shows
/// what is saved and what the scan sees, and a link or a switch-on makes that
/// one the current camera first ([onSelect]).
class DesktopCameraPage extends StatelessWidget {
  const new({
    required this.serial,
    required this.presence,
    required this.onSelect,
    super.key,
  });

  final String serial;

  /// What the sidebar's scan sees of the cameras without a link.
  final CameraPresence presence;

  /// Makes this the current camera, with the scan stopped.
  final Future<void> Function() onSelect;

  @override
  Widget build(BuildContext context) {
    final cameras = Provided.of<CameraStore>(context);
    final connection = Provided.of<ConnectionController>(context);
    return ListenableBuilder(
      listenable: Listenable.merge([
        cameras,
        connection,
        connection.environment.computerNetwork,
        presence,
      ]),
      builder: (context, _) {
        final camera = cameras.cameras
            .where((c) => c.serial == serial)
            .firstOrNull;
        // Forgotten: the window goes to another page.
        if (camera == null) return const SizedBox.shrink();
        return DesktopScaffold(
          title: camera.name,
          body: SingleChildScrollView(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1020),
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: _content(context, camera, connection),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _content(
    BuildContext context,
    SavedCamera camera,
    ConnectionController connection,
  ) {
    final current = connection.camera?.serial == serial;
    // Bluetooth failures end the link; Wi-Fi ones are kept next to it.
    final failure = switch (connection.status) {
      ConnectionStatus.failed ||
      ConnectionStatus.bluetooth when current => connection.failure,
      _ => null,
    };
    final narrow = isNarrowDesktop(context);
    final hero = _Hero(
      camera: camera,
      connection: connection,
      current: current,
      on: current
          ? currentCameraOn(connection, presence.of(camera))
          : presence.of(camera).on,
      fills: !narrow && failure == null,
      onSelect: onSelect,
    );
    final links = _Links(
      camera: camera,
      connection: connection,
      current: current,
      seen: SeenCamera.of(presence, camera),
      onSelect: onSelect,
    );
    final why = failure == null
        ? null
        : _Failure(camera: camera, failure: failure, connection: connection);
    final status = _Status(
      camera: camera,
      status: current && connection.statusLive ? connection.cameraStatus : null,
    );
    final about = _ThisCamera(
      camera: camera,
      connection: connection,
      current: current,
    );
    if (narrow) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 20,
        children: [hero, links, ?why, status, about],
      );
    }
    final columns = Row(
      crossAxisAlignment: why == null
          ? CrossAxisAlignment.stretch
          : CrossAxisAlignment.start,
      spacing: 20,
      children: [
        Expanded(flex: 23, child: hero),
        Expanded(
          flex: 20,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 20,
            children: [links, ?why, status],
          ),
        ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 20,
      children: [
        if (why == null) IntrinsicHeight(child: columns) else columns,
        about,
      ],
    );
  }
}

/// The camera's drawing, what it is and its power button.
class _Hero extends StatelessWidget {
  const new({
    required this.camera,
    required this.connection,
    required this.current,
    required this.on,
    required this.fills,
    required this.onSelect,
  });

  static const double _drawingWidth = 360;

  final SavedCamera camera;
  final ConnectionController connection;
  final bool current;

  /// Null when it is not known whether the camera is on.
  final bool? on;

  /// The card is as high as what is beside it, with the drawing in the
  /// middle of the space above the name.
  final bool fills;
  final Future<void> Function() onSelect;

  Future<void> _switchPower(BuildContext context) async {
    final turnOff = on ?? false;
    if (!current) await onSelect();
    // Another camera may have been chosen meanwhile.
    if (!context.mounted || connection.camera?.serial != camera.serial) return;
    await switchCameraPower(
      context,
      camera: camera,
      connection: connection,
      turnOff: turnOff,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    final on = this.on ?? false;
    final drawing = Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      // Of a height that does not depend on the width, for the two
      // columns to agree on theirs.
      child: SizedBox(
        width: _drawingWidth,
        height: _drawingWidth / CameraDrawing.aspectRatio,
        child: ExcludeSemantics(child: CameraDrawing(body: camera.body)),
      ),
    );
    final content = Padding(
      padding: const EdgeInsets.all(26),
      child: Column(
        children: [
          if (fills) Expanded(child: Center(child: drawing)) else drawing,
          const SizedBox(height: 22),
          Row(
            spacing: 12,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 10,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          camera.name,
                          style: TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -.4,
                            color: c.t1,
                          ),
                        ),
                        if (camera.isExperimental) const ExperimentalBadge(),
                      ],
                    ),
                    Text(
                      [
                        camera.identityLine(l10n),
                        if (camera.isWifiOnly) l10n.camerasWifiOnly,
                      ].join(' · '),
                      key: const Key('camera-identity'),
                      style: GrFonts.monoStyle(context, size: 11.5),
                    ),
                  ],
                ),
              ),
              // Only Bluetooth turns a camera on.
              if (on || !camera.isWifiOnly)
                _PowerButton(
                  name: camera.name,
                  on: on,
                  busy: current && connection.powerChange != null,
                  onPressed: () => unawaited(_switchPower(context)),
                ),
            ],
          ),
        ],
      ),
    );
    return DesktopCard(
      children: [if (fills) Expanded(child: content) else content],
    );
  }
}

class _PowerButton extends StatelessWidget {
  const new({
    required this.name,
    required this.on,
    required this.busy,
    required this.onPressed,
  });

  static const double _size = 46;

  /// The camera's.
  final String name;
  final bool on;

  /// The camera is being turned on or off.
  final bool busy;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    final label = on ? l10n.camerasPowerOff(name) : l10n.camerasPowerOn(name);
    final color = on ? c.accentInk : c.t1;
    return DesktopPressable(
      key: const Key('camera-power'),
      onPressed: busy ? null : onPressed,
      radius: _size / 2,
      label: label,
      tooltip: label,
      builder: (context, press) => Container(
        width: _size,
        height: _size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: on
              ? Color.lerp(c.accent, Colors.white, press.hovered ? .1 : 0)
              : (press.hovered ? c.s3 : c.s2),
          border: Border.all(color: on ? Colors.transparent : c.line2),
        ),
        child: Center(
          child: busy
              ? SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: color,
                  ),
                )
              : Icon(Icons.power_settings_new_rounded, size: 22, color: color),
        ),
      ),
    );
  }
}

/// Bluetooth and Wi-Fi, each with what can be done about it.
class _Links extends StatelessWidget {
  const new({
    required this.camera,
    required this.connection,
    required this.current,
    required this.seen,
    required this.onSelect,
  });

  final SavedCamera camera;
  final ConnectionController connection;
  final bool current;
  final SeenCamera? seen;
  final Future<void> Function() onSelect;

  Future<void> _connect(Future<void> Function() link) async {
    await onSelect();
    // Another camera may have been chosen meanwhile.
    if (connection.camera?.serial == camera.serial) await link();
  }

  LinkControl _bluetooth(AppLocalizations l10n) {
    final link = current
        ? LinkControl.bluetooth(l10n, connection)
        : LinkControl(
            l10n.connectionPillNotConnected,
            action: LinkAction.connect,
          );
    if (link.action != LinkAction.connect) return link;
    // The scan is not asked when connecting failed for another reason than
    // the camera being out of reach, such as Bluetooth being off.
    final failure = current ? connection.failure?.kind : null;
    final askScan =
        failure == null || failure == ConnectFailureKind.unreachable;
    return LinkControl(
      askScan ? (seen?.text(l10n) ?? link.state) : link.state,
      action: LinkAction.connect,
      run: () => unawaited(_connect(connection.connect)),
    );
  }

  /// Joining the camera's Wi-Fi takes the Mac from a network it is online by.
  /// Whether its Wi-Fi is on shows only when a join fails.
  bool get _onOwnNetwork {
    final failure = connection.failure?.kind;
    if (failure == ConnectFailureKind.wifiOff ||
        failure == ConnectFailureKind.wifiMissing) {
      return false;
    }
    final network = connection.environment.computerNetwork.value;
    return network != null && !network.staysOnline && !network.stillOnCamera;
  }

  Future<void> _disconnectWifi(BuildContext context) async {
    if (!await mayLeaveWifiOnlyCamera(context, connection)) return;
    await connection.disconnectWifi();
  }

  LinkControl _wifi(BuildContext context) {
    final l10n = context.l10n;
    final link = current
        ? LinkControl.wifi(l10n, connection)
        : LinkControl(
            l10n.connectionPillNotConnected,
            action: LinkAction.connect,
          );
    if (link.action == LinkAction.disconnect) {
      return LinkControl(
        link.state,
        action: link.action,
        run: () => unawaited(_disconnectWifi(context)),
      );
    }
    if (link.action != LinkAction.connect) return link;
    final unused = current ? connection.unusedWifiLeft : null;
    return LinkControl(
      unused != null
          ? unusedWifiText(l10n, unused)
          : _onOwnNetwork
          ? l10n.connectionDesktopOnOwnNetwork
          : link.state,
      action: LinkAction.connect,
      run: () => unawaited(_connect(connection.joinWifi)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final wifi = _wifi(context);
    final failed = current && connection.failure != null;
    return DesktopCard(
      label: l10n.connectionSheetLink,
      children: [
        if (!camera.isWifiOnly)
          _row(
            l10n,
            name: 'bluetooth',
            icon: Icons.bluetooth_rounded,
            title: l10n.connectionSheetLinkBluetooth,
            link: _bluetooth(l10n),
          ),
        _row(
          l10n,
          name: 'wifi',
          icon: Icons.wifi_rounded,
          title: l10n.connectionSheetLinkWifi,
          link: wifi,
        ),
        // The failure says it too.
        if (camera.isWifiOnly &&
            wifi.action != LinkAction.disconnect &&
            !failed)
          DesktopRow(
            key: const Key('camera-wifi-hint'),
            icon: Icons.info_outline_rounded,
            title: l10n.connectionFailureGr2CheckWifiOnTitle,
            subtitle: l10n.connectionDesktopGr2TurnOn,
          ),
      ],
    );
  }

  static Widget _row(
    AppLocalizations l10n, {
    required String name,
    required IconData icon,
    required String title,
    required LinkControl link,
  }) => DesktopRow(
    key: Key('camera-$name'),
    icon: icon,
    title: title,
    subtitle: link.state,
    trailing: [
      if (link.action case final action?)
        DesktopButton(
          key: Key('camera-$name-${action.name}'),
          label: action.label(l10n),
          semanticsLabel: '$title, ${action.label(l10n)}',
          size: DesktopButtonSize.small,
          onPressed: link.run,
        ),
    ],
  );
}

/// Why connecting failed and what to do, brought into view when it comes up:
/// the button that connects may be at the other end of the window.
class _Failure extends StatefulWidget {
  const new({
    required this.camera,
    required this.failure,
    required this.connection,
  });

  final SavedCamera camera;
  final ConnectFailure failure;
  final ConnectionController connection;

  @override
  State<_Failure> createState() => _FailureState();
}

class _FailureState extends State<_Failure> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.findRenderObject()?.showOnScreen(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      );
    });
  }

  @override
  Widget build(BuildContext context) => DesktopCard(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 2, 16, 16),
        child: ConnectFailureView(
          camera: widget.camera,
          failure: widget.failure,
          connection: widget.connection,
        ),
      ),
    ],
  );
}

/// What the camera says of itself, as long as it can be heard ([status]),
/// and whether GR Photo sets its clock.
class _Status extends StatelessWidget {
  const new({required this.camera, required this.status});

  final SavedCamera camera;

  /// Null while there is no link, when the last values may be old.
  final CameraStatus? status;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final battery = status?.battery;
    final geotag = Provided.of<GeotagController>(context);
    return DesktopCard(
      label: l10n.connectionSheetSectionCamera,
      children: [
        if (battery != null)
          DesktopRow(
            key: const Key('camera-battery'),
            icon: batteryIcon(battery),
            title: l10n.connectionSheetBattery,
            trailing: [_Reading(formatBattery(context, battery))],
          ),
        for (final storage in presentStorages(status?.storages ?? const []))
          DesktopRow(
            key: Key('camera-storage-${storage.id}'),
            icon: storage.kind == CameraStorageKind.internal
                ? Icons.memory_rounded
                : Icons.sd_card_outlined,
            title: l10n.connectionSheetStorage,
            subtitle: cameraStorageLabel(l10n, storage),
            trailing: [
              if (storage.remainingPictures case final left?)
                _Reading(l10n.connectionDesktopShotsLeft(left)),
            ],
          ),
        DesktopSwitchRow(
          key: const Key('camera-clock'),
          icon: Icons.schedule_rounded,
          title: l10n.geotagSyncClock,
          subtitle: camera.isWifiOnly
              ? l10n.geotagSyncClockWifiSubtitle
              : l10n.geotagSyncClockSubtitle(thisDevice),
          value: camera.syncClock,
          onChanged: (on) =>
              unawaited(geotag.setSyncClock(camera.serial, on: on)),
        ),
      ],
    );
  }
}

class _Reading extends StatelessWidget {
  const new(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: GrFonts.monoStyle(context, color: GrColors.of(context).t1),
  );
}

class _ThisCamera extends StatelessWidget {
  const new({
    required this.camera,
    required this.connection,
    required this.current,
  });

  final SavedCamera camera;
  final ConnectionController connection;
  final bool current;

  Future<void> _forget(BuildContext context) async {
    final forgetCamera = Provided.of<ForgetCamera>(context);
    if (!await confirmForgetCamera(context, camera)) return;
    if (current) {
      if (!context.mounted) return;
      if (!await mayLeaveWifiOnlyCamera(context, connection)) return;
    }
    await forgetCamera(camera.serial);
  }

  /// The camera's own network: what the user typed, or null until the camera
  /// has said it.
  Widget? _network(BuildContext context) {
    final l10n = context.l10n;
    if (camera.isWifiOnly) {
      return DesktopRow(
        key: const Key('camera-network'),
        icon: Icons.wifi_password_rounded,
        title: l10n.camerasDetailsCameraWifi,
        subtitle: camera.wifiSsid,
        trailing: [
          DesktopButton(
            key: const Key('camera-network-edit'),
            label: l10n.connectionFailureGr2EditWifi,
            size: DesktopButtonSize.small,
            onPressed: () => unawaited(showEditWifiDialog(context, camera)),
          ),
        ],
      );
    }
    final ssid = current ? connection.ssid : null;
    final passphrase = current ? connection.passphrase : null;
    if (ssid == null || passphrase == null) return null;
    return _NetworkRow(ssid: ssid, passphrase: passphrase);
  }

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    final value = TextStyle(fontSize: 13, color: c.t2);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DesktopCard(
          label: l10n.camerasDetailsSectionThisCamera,
          children: [
            DesktopRow(
              icon: Icons.edit_outlined,
              title: l10n.camerasDetailsName,
              trailing: [
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 260),
                  child: Text(
                    camera.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: value,
                  ),
                ),
                DesktopButton(
                  key: const Key('camera-rename'),
                  label: l10n.camerasDesktopRename,
                  size: DesktopButtonSize.small,
                  onPressed: () =>
                      unawaited(showRenameCameraDialog(context, camera)),
                ),
              ],
            ),
            ?_network(context),
            DesktopRow(
              icon: Icons.event_outlined,
              title: camera.isWifiOnly
                  ? l10n.camerasDetailsAdded
                  : l10n.camerasDetailsPaired,
              trailing: [
                Text(formatDate(context, camera.pairedAt), style: value),
              ],
            ),
            DesktopRow(
              icon: Icons.delete_outline_rounded,
              title: l10n.camerasDetailsForget,
              subtitle: l10n.camerasDesktopForgetSubtitle,
              trailing: [
                DesktopButton.danger(
                  key: const Key('camera-forget'),
                  label: l10n.camerasDetailsForgetConfirm,
                  size: DesktopButtonSize.small,
                  onPressed: () => unawaited(_forget(context)),
                ),
              ],
            ),
          ],
        ),
        if (!camera.isWifiOnly)
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 8, 2, 0),
            child: Text(
              l10n.camerasDetailsUnpairHint(thisDevice),
              style: TextStyle(fontSize: 12, color: c.t3),
            ),
          ),
      ],
    );
  }
}

/// The camera's own network, for joining it from somewhere else. The
/// password shows when asked for.
class _NetworkRow extends StatefulWidget {
  const new({required this.ssid, required this.passphrase});

  final String ssid;
  final String passphrase;

  @override
  State<_NetworkRow> createState() => _NetworkRowState();
}

class _NetworkRowState extends State<_NetworkRow> {
  bool _shown = false;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return DesktopRow(
      key: const Key('camera-network'),
      icon: Icons.wifi_password_rounded,
      title: l10n.camerasDetailsCameraWifi,
      subtitle: widget.ssid,
      trailing: [
        if (_shown)
          SelectableText(
            widget.passphrase,
            key: const Key('camera-network-password'),
            style: GrFonts.monoStyle(context, color: GrColors.of(context).t1),
          ),
        DesktopButton(
          key: const Key('camera-network-show'),
          label: _shown
              ? l10n.wifiSetupHidePassword
              : l10n.wifiSetupShowPassword,
          size: DesktopButtonSize.small,
          onPressed: () => setState(() => _shown = !_shown),
        ),
      ],
    );
  }
}
