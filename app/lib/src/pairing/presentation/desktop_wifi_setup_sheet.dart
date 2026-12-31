import 'dart:async';

import 'package:flutter/services.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/cameras/domain/camera_store.dart';
import 'package:grphoto/src/cameras/presentation/camera_drawing.dart';
import 'package:grphoto/src/cameras/presentation/camera_identity.dart';
import 'package:grphoto/src/cameras/presentation/camera_rename.dart';
import 'package:grphoto/src/navigation/domain/desktop_navigation.dart';
import 'package:grphoto/src/pairing/domain/wifi_setup_controller.dart';
import 'package:grphoto/src/pairing/presentation/desktop_pairing_pages.dart';
import 'package:grphoto/src/pairing/presentation/pairing_widgets.dart';
import 'package:grphoto/src/pairing/presentation/wifi_setup_widgets.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_button.dart';
import 'package:grphoto/src/shared/widgets/desktop_card.dart';
import 'package:grphoto/src/shared/widgets/desktop_sheet.dart';
import 'package:grphoto/src/shared/widgets/desktop_shortcuts.dart';
import 'package:grphoto/src/shared/widgets/gr_text_field.dart';
import 'package:grphoto/src/shared/widgets/number_tile.dart';
import 'package:grphoto/src/shared/widgets/wifi_cost.dart';
import 'package:grphoto/src/shared/window/desktop_layout.dart';
import 'package:material_ui/material_ui.dart';

/// Adds a GR II on a Mac: what to do at the camera and its Wi-Fi details on
/// one page. [WifiSetupController] does the work.
class DesktopWifiSetupSheet extends StatefulWidget {
  const new({required this.onBack, super.key});

  /// To the choice of a camera.
  final VoidCallback onBack;

  @override
  State<DesktopWifiSetupSheet> createState() => _DesktopWifiSetupSheetState();
}

class _DesktopWifiSetupSheetState extends State<DesktopWifiSetupSheet> {
  final TextEditingController _ssid = TextEditingController();
  final TextEditingController _password = TextEditingController();
  final TextEditingController _name = TextEditingController();
  late final CameraStore _cameras = Provided.of(context);
  late final GrCameraEnvironment _environment = Provided.of(context);
  late final DesktopNavigation _navigation = Provided.of(context);
  late final WifiSetupController _setup = WifiSetupController(
    environment: _environment,
    cameras: _cameras,
    connection: Provided.of(context),
  );
  late final VoidCallback _stopAsking;
  bool _passwordShown = false;

  /// The network last tried, which the fields may no longer say.
  String _tried = '';

  @override
  void initState() {
    super.initState();
    _setup.addListener(_onSetup);
    _stopAsking = _navigation.askBeforeLeaving(_mayLeave);
  }

  @override
  void dispose() {
    _stopAsking();
    _setup.dispose();
    _ssid.dispose();
    _password.dispose();
    _name.dispose();
    super.dispose();
  }

  void _onSetup() {
    final serial = _setup.addedSerial;
    if (serial == null || _name.text.isNotEmpty) return;
    _name.text = _cameras.cameras.firstWhere((c) => c.serial == serial).name;
  }

  /// The Mac must not be left on the Wi-Fi of a camera that was not added.
  Future<bool> _mayLeave() async {
    await _setup.cancel();
    await _saveName();
    return true;
  }

  Future<void> _saveName() async {
    final serial = _setup.addedSerial;
    if (serial == null) return;
    await saveTypedCameraName(_cameras, serial: serial, typed: _name.text);
  }

  bool get _complete =>
      _ssid.text.trim().isNotEmpty && _password.text.isNotEmpty;

  void _connect() {
    if (!_complete || _setup.stage != null) return;
    _tried = _ssid.text.trim();
    unawaited(
      _setup.connect(networkName: _ssid.text, passphrase: _password.text),
    );
  }

  void _close() {
    unawaited(_saveName());
    Navigator.of(context).pop();
  }

  void _openLibrary() {
    _close();
    _navigation.show(DesktopPage.library);
  }

  void _escape() =>
      _setup.stage == null ? _close() : unawaited(_setup.cancel());

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _setup,
    builder: (context, _) {
      final done = _setup.page == WifiSetupPage.done;
      return DesktopShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): _escape,
          const SingleActivator(
            LogicalKeyboardKey.enter,
            includeRepeats: false,
          ): done
              ? _openLibrary
              : _connect,
        },
        child: CallbackShortcuts(
          // Of a field, which has the focus from the start.
          bindings: {const SingleActivator(LogicalKeyboardKey.escape): _escape},
          child: PopScope(
            canPop: false,
            child: done ? _added(context) : _details(context),
          ),
        ),
      );
    },
  );

  Widget _details(BuildContext context) {
    final l10n = context.l10n;
    final busy = _setup.stage != null;
    final failed = _setup.error != null || _setup.saveFailed;
    return DesktopSheet(
      key: const Key('wifi-setup-credentials'),
      header: const PairingProgress.wifiOnly(step: 1),
      title: l10n.wifiSetupDesktopTitle,
      badge: const ExperimentalBadge(),
      actions: [
        if (busy)
          DesktopButton(
            key: const Key('wifi-setup-cancel'),
            label: l10n.camerasCancel,
            onPressed: () => unawaited(_setup.cancel()),
          )
        else
          DesktopButton(
            key: const Key('wifi-setup-back'),
            label: l10n.pairingBack,
            onPressed: widget.onBack,
          ),
        ListenableBuilder(
          listenable: Listenable.merge([_ssid, _password]),
          builder: (context, _) => DesktopButton.primary(
            key: const Key('wifi-setup-connect'),
            label: busy
                ? l10n.wifiSetupConnecting
                : failed
                ? l10n.connectionFailureTryAgain
                : l10n.wifiSetupConnect,
            onPressed: _complete && !busy ? _connect : null,
          ),
        ),
      ],
      // As high as an error, so that the sheet keeps its height.
      status: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 68),
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: Semantics(liveRegion: true, child: _progress(context)),
        ),
      ),
      children: [
        DesktopCard(
          color: GrColors.of(context).s2,
          children: [
            _Step(1, l10n.wifiSetupStep1Title, l10n.wifiSetupStep1Body),
            _Step(2, l10n.wifiSetupStep2Title, l10n.wifiSetupStep2Body),
          ],
        ),
        Row(
          spacing: 18,
          children: [
            const WifiInfoScreen(),
            Expanded(child: _fields(context, readOnly: busy)),
          ],
        ),
      ],
    );
  }

  Widget _fields(BuildContext context, {required bool readOnly}) {
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DesktopLabel(l10n.wifiSetupSsidLabel),
        GrTextField(
          key: const Key('wifi-setup-ssid'),
          controller: _ssid,
          autofocus: true,
          readOnly: readOnly,
          autocorrect: false,
          enableSuggestions: false,
          monospace: true,
          textInputAction: TextInputAction.next,
        ),
        const SizedBox(height: 12),
        DesktopLabel(l10n.wifiSetupPasswordLabel),
        GrTextField(
          key: const Key('wifi-setup-password'),
          controller: _password,
          readOnly: readOnly,
          obscureText: !_passwordShown,
          autocorrect: false,
          enableSuggestions: false,
          monospace: true,
          onSubmitted: (_) => _connect(),
          suffix: IconButton(
            key: const Key('wifi-setup-password-toggle'),
            tooltip: _passwordShown
                ? l10n.wifiSetupHidePassword
                : l10n.wifiSetupShowPassword,
            onPressed: () => setState(() => _passwordShown = !_passwordShown),
            icon: Icon(
              _passwordShown
                  ? Icons.visibility_off_outlined
                  : Icons.visibility_outlined,
              size: 18,
              color: GrColors.of(context).t2,
            ),
          ),
        ),
      ],
    );
  }

  /// What joining costs, how far it is or why it failed.
  Widget _progress(BuildContext context) {
    final l10n = context.l10n;
    if (_setup.stage case final stage?) {
      return Row(
        key: const Key('wifi-setup-progress'),
        spacing: 10,
        children: [
          const SizedBox.square(
            dimension: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          Expanded(
            child: Text(switch (stage) {
              WifiSetupStage.joining => l10n.wifiSetupStepJoining(_tried),
              WifiSetupStage.verifying => l10n.wifiSetupStepChecking,
            }, style: const TextStyle(fontSize: 13)),
          ),
        ],
      );
    }
    if (_setup.saveFailed) {
      return WifiSetupErrorBox(
        name: 'saveFailed',
        message: l10n.wifiSetupErrorSaveFailed(thisDevice),
      );
    }
    if (_setup.error case final error?) {
      return WifiSetupErrorBox(
        name: error.reason.name,
        message: _errorText(l10n, error),
      );
    }
    return WifiCost(_environment.computerNetwork, wifiOnly: true);
  }

  /// What stands in the way can be the Mac, not what was typed.
  String _errorText(AppLocalizations l10n, WifiSetupException error) {
    final conflict =
        _environment.computerNetwork.value?.addressConflict ?? false;
    return switch (error.reason) {
      WifiSetupFailure.joinFailed when error.cause == WifiUnavailable.off =>
        l10n.connectionFailureWifiOffBody,
      WifiSetupFailure.joinFailed when error.cause == WifiUnavailable.missing =>
        l10n.connectionFailureWifiMissingBody,
      WifiSetupFailure.unreachable when conflict =>
        l10n.connectionFailureWifiAddressesBody,
      _ => wifiSetupErrorText(l10n, error, _tried),
    };
  }

  Widget _added(BuildContext context) {
    final l10n = context.l10n;
    final camera = _cameras.cameras.firstWhere(
      (c) => c.serial == _setup.addedSerial,
    );
    return DesktopSheet(
      key: const Key('wifi-setup-done'),
      header: Column(
        spacing: 18,
        children: [
          const PairingProgress.wifiOnly(step: 2),
          SizedBox(width: 190, child: CameraDrawing(body: camera.body)),
        ],
      ),
      centered: true,
      title: l10n.wifiSetupDoneTitle(l10n.camerasWelcomeModelGr2),
      badge: const ExperimentalBadge(),
      actions: [
        DesktopButton(
          key: const Key('wifi-setup-done-button'),
          label: l10n.pairingDone,
          onPressed: _close,
        ),
        DesktopButton.primary(
          key: const Key('wifi-setup-open-library'),
          label: l10n.pairingDesktopOpenLibrary,
          onPressed: _openLibrary,
        ),
      ],
      children: [
        DesktopCard(
          color: GrColors.of(context).s2,
          children: [
            DesktopRow(
              icon: Icons.check_rounded,
              title: l10n.wifiSetupDoneWorksTitle,
              subtitle: l10n.wifiSetupDesktopWorksBody,
            ),
            DesktopRow(
              icon: Icons.block_rounded,
              title: l10n.wifiSetupDoneUnavailableTitle,
              subtitle: l10n.wifiSetupDoneUnavailableBody,
            ),
          ],
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DesktopLabel(l10n.pairingDoneCameraName),
            GrTextField(
              key: const Key('wifi-setup-done-name'),
              controller: _name,
              maxLength: cameraNameLength,
              textCapitalization: TextCapitalization.words,
              onSubmitted: (_) => _openLibrary(),
            ),
          ],
        ),
      ],
    );
  }
}

/// Something to do at the camera, with its menus and buttons in bold.
class _Step extends StatelessWidget {
  const new(this.number, this.title, this.body);

  final int number;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: Row(
        spacing: 12,
        children: [
          NumberTile(number),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: c.t1,
                  ),
                ),
                Text.rich(
                  TextSpan(
                    children: boldSpans(
                      body,
                      TextStyle(color: c.t1, fontWeight: FontWeight.w600),
                    ),
                  ),
                  style: TextStyle(fontSize: 12, height: 1.4, color: c.t2),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
