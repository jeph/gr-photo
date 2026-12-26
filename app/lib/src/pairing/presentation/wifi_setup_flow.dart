import 'dart:async';

import 'package:clock/clock.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/cameras/domain/camera_store.dart';
import 'package:grphoto/src/cameras/domain/saved_camera.dart';
import 'package:grphoto/src/cameras/presentation/camera_identity.dart';
import 'package:grphoto/src/cameras/presentation/camera_rename.dart';
import 'package:grphoto/src/connection/domain/connection_controller.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';
import 'package:grphoto/src/pairing/presentation/pairing_widgets.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/bottom_action.dart';
import 'package:grphoto/src/shared/widgets/gr_icon_button.dart';
import 'package:grphoto/src/shared/widgets/gr_step_list.dart';
import 'package:grphoto/src/shared/widgets/gr_text_field.dart';
import 'package:grphoto/src/shared/widgets/group.dart';
import 'package:grphoto/src/shared/widgets/number_tile.dart';
import 'package:grphoto/src/shared/widgets/status_badge.dart';
import 'package:grphoto/src/shared/widgets/trailing_fit.dart';
import 'package:material_ui/material_ui.dart';

enum _WifiSetupPage { turnOn, credentials, done }

/// Wi-Fi setup flow for Ricoh GR II (steps 2–4 of adding a camera, after
/// selecting Ricoh GR II on step 1 of `PairingFlow`).
///
/// Pops `true` when the flow finishes (camera added or close tapped) so
/// `PairingFlow` closes too; pops `false` when Back is pressed on step 2 to
/// return to step 1.
class WifiSetupFlow extends StatefulWidget {
  const new({super.key});

  static Future<bool?> push(BuildContext context) => Navigator.of(
    context,
  ).push<bool>(MaterialPageRoute<bool>(builder: (_) => const WifiSetupFlow()));

  @override
  State<WifiSetupFlow> createState() => _WifiSetupFlowState();
}

class _WifiSetupFlowState extends State<WifiSetupFlow> {
  // Read in initState: dispose needs them too, where looking them up is
  // no longer allowed.
  late final GrCameraEnvironment _environment;
  late final CameraStore _cameras;
  late final ConnectionController _connection;

  final TextEditingController _ssid = TextEditingController();
  final TextEditingController _pass = TextEditingController();
  bool _obscurePass = true;

  _WifiSetupPage _page = _WifiSetupPage.turnOn;
  WifiCameraSetup? _run;
  WifiSetupStage? _stage;
  WifiSetupException? _error;
  String? _addedSerial;

  bool _droppedSession = false;

  @override
  void initState() {
    super.initState();
    _environment = Provided.of(context);
    _cameras = Provided.of(context);
    _connection = Provided.of(context);
  }

  @override
  void dispose() {
    _ssid.dispose();
    _pass.dispose();
    final run = _run;
    _run = null;
    final released = run?.cancel() ?? Future<void>.value();
    if (_droppedSession && _addedSerial == null && _cameras.current != null) {
      unawaited(released.whenComplete(_connection.connect));
    }
    super.dispose();
  }

  void _back() {
    switch (_page) {
      case _WifiSetupPage.turnOn:
        Navigator.of(context).pop(false);
      case _WifiSetupPage.credentials:
        unawaited(_cancelRun());
        setState(() {
          _page = _WifiSetupPage.turnOn;
          _error = null;
        });
      case _WifiSetupPage.done:
        Navigator.of(context).pop(true);
    }
  }

  void _close() {
    unawaited(_cancelRun());
    Navigator.of(context).pop(true);
  }

  Future<void> _cancelRun() async {
    final run = _run;
    if (run == null) return;
    _run = null;
    if (mounted) setState(() => _stage = null);
    await run.cancel();
  }

  Future<void> _connect() async {
    if (_run != null) return;
    final ssid = _ssid.text.trim();
    final passphrase = _pass.text;
    if (ssid.isEmpty || passphrase.isEmpty) return;

    if (_connection.status != ConnectionStatus.offline) {
      _droppedSession = true;
      await _connection.disconnect();
      if (!mounted) return;
    }

    final run = WifiCameraSetup(
      _environment,
      ssid: ssid,
      passphrase: passphrase,
    );
    setState(() {
      _run = run;
      _stage = WifiSetupStage.joining;
      _error = null;
    });

    try {
      final paired = await run.start(
        onStage: (stage) {
          if (mounted && identical(_run, run)) {
            setState(() => _stage = stage);
          }
        },
      );
      if (!mounted || !identical(_run, run)) return;
      _run = null;
      final saved = SavedCamera(
        paired: paired,
        name: SavedCamera.defaultName(paired),
        pairedAt: clock.now(),
        wifiApproved: true,
      );
      await _cameras.add(saved);
      if (!mounted) return;
      _addedSerial = saved.serial;
      // Adopt the live Wi-Fi connection without prompting the user again.
      unawaited(_connection.connect());
      setState(() {
        _stage = null;
        _page = _WifiSetupPage.done;
      });
    } on WifiSetupException catch (e) {
      if (!mounted || !identical(_run, run)) return;
      _run = null;
      if (e.reason == WifiSetupFailure.cancelled) {
        setState(() => _stage = null);
        return;
      }
      setState(() {
        _stage = null;
        _error = e;
      });
    } on Object {
      if (!mounted || !identical(_run, run)) return;
      _run = null;
      setState(() {
        _stage = null;
        _error = const WifiSetupException(
          WifiSetupFailure.joinFailed,
          'Unexpected Wi-Fi setup error',
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final back = GrIconButton(
      key: const Key('wifi-setup-back'),
      icon: Icons.arrow_back_rounded,
      tooltip: l10n.pairingBack,
      onPressed: _back,
    );
    final close = GrIconButton(
      key: const Key('wifi-setup-close'),
      icon: Icons.close_rounded,
      tooltip: l10n.pairingClose,
      onPressed: _close,
    );
    final Widget page = switch (_page) {
      _WifiSetupPage.turnOn => _TurnOnPage(
        leading: back,
        trailing: close,
        onNext: () => setState(() => _page = _WifiSetupPage.credentials),
      ),
      _WifiSetupPage.credentials => _CredentialsPage(
        leading: back,
        trailing: close,
        ssid: _ssid,
        pass: _pass,
        obscurePass: _obscurePass,
        onToggleObscure: () => setState(() => _obscurePass = !_obscurePass),
        stage: _stage,
        error: _error,
        onConnect: () => unawaited(_connect()),
      ),
      _WifiSetupPage.done => _DonePage(
        serial: _addedSerial!,
        onDone: () => Navigator.of(context).pop(true),
      ),
    };
    return PopScope(
      canPop: _page == _WifiSetupPage.turnOn,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(body: SafeArea(child: page)),
    );
  }
}

class _TurnOnPage extends StatelessWidget {
  const new({
    required this.leading,
    required this.trailing,
    required this.onNext,
  });

  final Widget leading;
  final Widget trailing;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Column(
      key: const Key('wifi-setup-turn-on'),
      children: [
        PairingTopBar(step: 2, leading: leading, trailing: trailing),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.only(bottom: 16),
            children: [
              const SizedBox(height: 28),
              const _WifiInfoHero(),
              PairingHeadline(
                title: l10n.wifiSetupTurnOnTitle,
                body: l10n.wifiSetupTurnOnBody,
              ),
              const SizedBox(height: 18),
              GroupBox(
                children: [
                  _BoldStepRow(
                    number: 1,
                    title: l10n.wifiSetupStep1Title,
                    body: l10n.wifiSetupStep1Body,
                  ),
                  _BoldStepRow(
                    number: 2,
                    title: l10n.wifiSetupStep2Title,
                    body: l10n.wifiSetupStep2Body,
                  ),
                ],
              ),
            ],
          ),
        ),
        BottomAction(
          children: [
            FilledButton(
              key: const Key('wifi-setup-next'),
              onPressed: onNext,
              child: Text(l10n.wifiSetupNext),
            ),
          ],
        ),
      ],
    );
  }
}

/// Stylized GR II rear LCD showing its Wi-Fi Information screen.
class _WifiInfoHero extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    const labelStyle = TextStyle(
      fontFamily: GrFonts.mono,
      fontSize: 9,
      fontWeight: FontWeight.w500,
      color: Color(0xFF9A9AA0),
    );
    const valueStyle = TextStyle(
      fontFamily: GrFonts.mono,
      fontSize: 9.5,
      fontWeight: FontWeight.w500,
      color: Color(0xFFEDEDED),
    );
    return Center(
      child: Container(
        width: 250,
        height: 162,
        decoration: BoxDecoration(
          color: c.s1,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: c.line),
        ),
        alignment: Alignment.center,
        child: Container(
          width: 210,
          height: 120,
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
          decoration: BoxDecoration(
            color: const Color(0xFF0A0A0C),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: c.line2),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                l10n.upperCase(l10n.wifiSetupCredentialsTitle),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: GrFonts.mono,
                  fontSize: 9,
                  fontWeight: FontWeight.w600,
                  letterSpacing: l10n.capitalSpacing(.5),
                  color: const Color(0xFF8C8C92),
                ),
              ),
              Column(
                spacing: 4,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: c.accent.withValues(alpha: .16),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: const Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'SSID', // not-translated: camera LCD field label
                          style: labelStyle,
                        ),
                        Text(
                          // not-translated: masked SSID placeholder
                          'RICOH_••••••',
                          style: valueStyle,
                        ),
                      ],
                    ),
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'PASS', // not-translated: camera LCD field label
                          style: labelStyle,
                        ),
                        Text('••••••••', style: valueStyle),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 2),
            ],
          ),
        ),
      ),
    );
  }
}

class _BoldStepRow extends StatelessWidget {
  const new({required this.number, required this.title, required this.body});

  final int number;
  final String title;
  final String body;

  static final _bold = RegExp('<b>(.*?)</b>');

  List<TextSpan> _spans(TextStyle bold) {
    final spans = <TextSpan>[];
    var start = 0;
    for (final match in _bold.allMatches(body)) {
      if (match.start > start) {
        spans.add(TextSpan(text: body.substring(start, match.start)));
      }
      spans.add(TextSpan(text: match[1], style: bold));
      start = match.end;
    }
    if (start < body.length) spans.add(TextSpan(text: body.substring(start)));
    return spans;
  }

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 56),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            NumberTile(number),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: TextStyle(fontSize: 15, color: c.t1)),
                  const SizedBox(height: 3),
                  Text.rich(
                    TextSpan(
                      children: _spans(
                        TextStyle(color: c.t1, fontWeight: FontWeight.w600),
                      ),
                    ),
                    style: TextStyle(fontSize: 12.5, height: 1.4, color: c.t2),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CredentialsPage extends StatelessWidget {
  const new({
    required this.leading,
    required this.trailing,
    required this.ssid,
    required this.pass,
    required this.obscurePass,
    required this.onToggleObscure,
    required this.stage,
    required this.error,
    required this.onConnect,
  });

  final Widget leading;
  final Widget trailing;
  final TextEditingController ssid;
  final TextEditingController pass;
  final bool obscurePass;
  final VoidCallback onToggleObscure;
  final WifiSetupStage? stage;
  final WifiSetupException? error;
  final VoidCallback onConnect;

  bool get _busy => stage != null;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    return ListenableBuilder(
      listenable: Listenable.merge([ssid, pass]),
      builder: (context, _) {
        final ssidText = ssid.text.trim();
        final canSubmit = !_busy && ssidText.isNotEmpty && pass.text.isNotEmpty;
        return Column(
          key: const Key('wifi-setup-credentials'),
          children: [
            PairingTopBar(step: 3, leading: leading, trailing: trailing),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.only(bottom: 16),
                children: [
                  PairingHeadline(
                    title: l10n.wifiSetupCredentialsTitle,
                    body: l10n.wifiSetupCredentialsBody,
                  ),
                  const SizedBox(height: 20),
                  GroupBox(
                    children: [
                      Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              l10n.wifiSetupSsidLabel,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                                color: c.t2,
                              ),
                            ),
                            const SizedBox(height: 6),
                            GrTextField(
                              key: const Key('wifi-setup-ssid'),
                              controller: ssid,
                              autofocus: true,
                              autocorrect: false,
                              enableSuggestions: false,
                              monospace: true,
                              textInputAction: TextInputAction.next,
                            ),
                            const SizedBox(height: 14),
                            Text(
                              l10n.wifiSetupPasswordLabel,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                                color: c.t2,
                              ),
                            ),
                            const SizedBox(height: 6),
                            GrTextField(
                              key: const Key('wifi-setup-password'),
                              controller: pass,
                              obscureText: obscurePass,
                              autocorrect: false,
                              enableSuggestions: false,
                              monospace: true,
                              textInputAction: TextInputAction.done,
                              onSubmitted: (_) {
                                if (canSubmit) onConnect();
                              },
                              suffix: IconButton(
                                key: const Key('wifi-setup-password-toggle'),
                                tooltip: obscurePass
                                    ? l10n.wifiSetupShowPassword
                                    : l10n.wifiSetupHidePassword,
                                onPressed: onToggleObscure,
                                icon: Icon(
                                  obscurePass
                                      ? Icons.visibility_outlined
                                      : Icons.visibility_off_outlined,
                                  size: 18,
                                  color: c.t2,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(22, 10, 22, 0),
                    child: Text(
                      l10n.wifiSetupCredentialsHint,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.45,
                        color: c.t3,
                      ),
                    ),
                  ),
                  if (stage case final currentStage?)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
                      child: Container(
                        key: const Key('wifi-setup-progress'),
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: c.s1,
                          borderRadius: BorderRadius.circular(GrRadii.lg),
                          border: Border.all(color: c.line),
                        ),
                        child: GrStepList(
                          steps: [
                            GrStep(
                              l10n.wifiSetupStepJoining(ssidText),
                              currentStage == WifiSetupStage.joining
                                  ? GrStepState.now
                                  : GrStepState.done,
                            ),
                            GrStep(
                              l10n.wifiSetupStepChecking,
                              currentStage == WifiSetupStage.verifying
                                  ? GrStepState.now
                                  : GrStepState.todo,
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (error case final err?)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 18, 16, 0),
                      child: Container(
                        key: Key('wifi-setup-error-${err.reason.name}'),
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: c.danger.withValues(alpha: .12),
                          borderRadius: BorderRadius.circular(GrRadii.md),
                          border: Border.all(
                            color: c.danger.withValues(alpha: .34),
                          ),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              Icons.error_outline_rounded,
                              size: 18,
                              color: c.danger,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                _errorMessage(l10n, err, ssidText),
                                style: TextStyle(
                                  fontSize: 13.5,
                                  height: 1.4,
                                  color: c.t1,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
            BottomAction(
              children: [
                FilledButton(
                  key: const Key('wifi-setup-connect'),
                  onPressed: canSubmit ? onConnect : null,
                  child: _busy
                      ? Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox.square(
                              dimension: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: c.invFg,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Text(l10n.wifiSetupConnecting),
                          ],
                        )
                      : Text(l10n.wifiSetupConnect),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  static String _errorMessage(
    AppLocalizations l10n,
    WifiSetupException err,
    String ssid,
  ) => switch (err.reason) {
    WifiSetupFailure.declined => l10n.wifiSetupErrorDeclined,
    WifiSetupFailure.vpnSuspected => l10n.wifiSetupErrorVpn,
    WifiSetupFailure.joinFailed ||
    WifiSetupFailure.cancelled => l10n.wifiSetupErrorJoinFailed(ssid),
    WifiSetupFailure.unreachable => l10n.wifiSetupErrorUnreachable(ssid),
    WifiSetupFailure.notGr2 => l10n.wifiSetupErrorNotGr2,
    WifiSetupFailure.unsupportedFirmware =>
      l10n.wifiSetupErrorUnsupportedFirmware(err.firmwareVersion ?? '—'),
  };
}

class _DonePage extends StatelessWidget {
  const new({required this.serial, required this.onDone});

  final String serial;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final cameras = Provided.of<CameraStore>(context);
    final c = GrColors.of(context);
    return ListenableBuilder(
      listenable: cameras,
      builder: (context, _) {
        final camera = cameras.cameras
            .where((cam) => cam.serial == serial)
            .firstOrNull;
        final l10n = context.l10n;
        final name = camera?.name ?? l10n.pairingDoneUnsavedName;
        final ssid = camera?.wifiSsid;
        final identity = camera == null
            ? l10n.camerasIdentitySerial(serial)
            : [
                camera.identityLine(l10n),
                if (ssid != null && ssid.isNotEmpty) ssid,
              ].join(' · ');
        return Column(
          key: const Key('wifi-setup-done'),
          children: [
            const PairingTopBar(step: 4),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.only(bottom: 16),
                children: [
                  const SizedBox(height: 28),
                  Center(
                    child: StatusBadge(icon: Icons.check_rounded, color: c.ok),
                  ),
                  PairingHeadline(
                    title: l10n.wifiSetupDoneTitle(name),
                    body: '',
                    center: true,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    identity,
                    textAlign: TextAlign.center,
                    style: GrFonts.monoStyle(context),
                  ),
                  const SizedBox(height: 10),
                  Center(
                    child: ExperimentalBadge(
                      label: l10n.camerasExperimentalWifiOnlyBadge,
                    ),
                  ),
                  SectionLabel(l10n.pairingDoneNameSection),
                  GroupBox(
                    children: [
                      GroupRow(
                        key: const Key('wifi-setup-done-name'),
                        icon: Icons.photo_camera_outlined,
                        title: l10n.pairingDoneCameraName,
                        trailing: TrailingFit.value(context, name),
                        chevron: true,
                        onTap: camera == null
                            ? null
                            : () => showRenameCameraDialog(context, camera),
                      ),
                    ],
                  ),
                  SectionLabel(l10n.wifiSetupDoneWhatWorksSection),
                  GroupBox(
                    children: [
                      GroupRow(
                        leading: Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            color: c.ok.withValues(alpha: .15),
                            borderRadius: BorderRadius.circular(9),
                          ),
                          child: Icon(
                            Icons.check_rounded,
                            size: 18,
                            color: c.ok,
                          ),
                        ),
                        title: l10n.wifiSetupDoneWorksTitle,
                        subtitle: l10n.wifiSetupDoneWorksBody,
                      ),
                      GroupRow(
                        icon: Icons.info_outline_rounded,
                        title: l10n.wifiSetupDoneUnavailableTitle,
                        subtitle: l10n.wifiSetupDoneUnavailableBody,
                      ),
                    ],
                  ),
                ],
              ),
            ),
            BottomAction(
              children: [
                FilledButton(
                  key: const Key('wifi-setup-done-button'),
                  onPressed: onDone,
                  child: Text(l10n.pairingDone),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}
