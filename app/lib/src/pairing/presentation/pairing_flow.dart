import 'dart:async';

import 'package:clock/clock.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/cameras/presentation/camera_identity.dart';
import 'package:grphoto/src/pairing/domain/pairing_controller.dart';
import 'package:grphoto/src/pairing/presentation/pairing_done.dart';
import 'package:grphoto/src/pairing/presentation/pairing_failure.dart';
import 'package:grphoto/src/pairing/presentation/pairing_widgets.dart';
import 'package:grphoto/src/pairing/presentation/wifi_setup_flow.dart';
import 'package:grphoto/src/shared/app_info.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/bottom_action.dart';
import 'package:grphoto/src/shared/widgets/foot_note.dart';
import 'package:grphoto/src/shared/widgets/gr_icon_button.dart';
import 'package:grphoto/src/shared/widgets/gr_step_list.dart';
import 'package:grphoto/src/shared/widgets/group.dart';
import 'package:grphoto/src/shared/widgets/number_tile.dart';
import 'package:grphoto/src/shared/widgets/status_badge.dart';
import 'package:grphoto/src/shared/widgets/trailing_fit.dart';
import 'package:material_ui/material_ui.dart';

/// Pairs a new camera (mock boards `b-pair-find` … `b-pair-fail`): find it
/// nearby, have the user open Execute Pairing, pair, then hand over to
/// [PairingDoneScreen]. [PairingController] does the work.
///
/// Pushed over the Cameras screen; it shows a close button and leaves
/// itself on success or cancel.
class PairingFlow extends StatefulWidget {
  const new({super.key});

  /// Pushes the flow over the current screen.
  static Future<void> push(BuildContext context) =>
      Navigator.of(context)
          .push(MaterialPageRoute<void>(builder: (_) => const PairingFlow()));

  @override
  State<PairingFlow> createState() => _PairingFlowState();
}

class _PairingFlowState extends State<PairingFlow> {
  late final PairingController _pairing;

  @override
  void initState() {
    super.initState();
    _pairing = PairingController(
      environment: Provided.of(context),
      cameras: Provided.of(context),
      connection: Provided.of(context),
      clientName: Provided.of<AppInfo>(context).clientName,
      onPaired: (serial) =>
          Navigator.of(context)
              .pushReplacement(PairingDoneScreen.route(serial)),
    );
    unawaited(_pairing.startFinding());
  }

  @override
  void dispose() {
    _pairing.dispose();
    super.dispose();
  }

  Future<void> _openWifiSetup() async {
    _pairing.stopFinding();
    final finished = await WifiSetupFlow.push(context);
    if (!mounted) return;
    if (finished == true) {
      Navigator.of(context).pop();
      return;
    }
    unawaited(_pairing.startFinding());
  }

  void _back() {
    switch (_pairing.page) {
      case PairingPage.find:
        Navigator.of(context).pop();
      case PairingPage.instructions || PairingPage.failed:
        unawaited(_pairing.startFinding());
      case PairingPage.pairing:
        unawaited(_pairing.cancelPairing());
    }
  }

  void _close() {
    Navigator.of(context).pop();
    unawaited(_pairing.stopPairing());
  }

  @override
  Widget build(BuildContext context) =>
      ListenableBuilder(listenable: _pairing, builder: _build);

  Widget _build(BuildContext context, _) {
    final close = GrIconButton(
      key: const Key('pairing-close'),
      icon: Icons.close_rounded,
      tooltip: context.l10n.pairingClose,
      onPressed: _close,
    );
    final back = GrIconButton(
      key: const Key('pairing-back'),
      icon: Icons.arrow_back_rounded,
      tooltip: context.l10n.pairingBack,
      onPressed: _back,
    );
    final page = switch (_pairing.page) {
      PairingPage.find => _FindPage(
        leading: close,
        bluetooth: _pairing.bluetooth,
        bluetoothError: _pairing.bluetoothError,
        scanner: _pairing.scanner,
        pairedSerials: _pairing.pairedSerials,
        onRetry: _pairing.startFinding,
        onSelect: _pairing.select,
        onWifiSetup: () => unawaited(_openWifiSetup()),
      ),
      PairingPage.instructions => _InstructionsPage(
        leading: back,
        trailing: close,
        camera: _pairing.selected!,
        pairAt: _pairing.nextAttemptAt,
        onPair: _pairing.pair,
      ),
      PairingPage.pairing => _PairingPage(
        leading: back,
        trailing: close,
        camera: _pairing.selected!,
        stage: _pairing.stage,
        onCancel: _close,
      ),
      PairingPage.failed => _FailurePage(
        leading: close,
        error: _pairing.pairingError!,
        camera: _pairing.selected!,
        pairAt: _pairing.nextAttemptAt,
        onPairAgain: _pairing.showInstructions,
      ),
    };
    return PopScope(
      canPop: _pairing.page == PairingPage.find,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(body: SafeArea(child: page)),
    );
  }
}

/// Builds with the whole seconds left until [until], rebuilding each
/// second; null once it passed (or when there is no [until]).
class _Countdown extends StatefulWidget {
  const new({required this.until, required this.builder});

  final DateTime? until;
  final Widget Function(BuildContext context, int? secondsLeft) builder;

  @override
  State<_Countdown> createState() => _CountdownState();
}

class _CountdownState extends State<_Countdown> {
  Timer? _tick;

  Duration? get _left {
    final until = widget.until;
    if (until == null) return null;
    final left = until.difference(clock.now());
    return left > Duration.zero ? left : null;
  }

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  @override
  void didUpdateWidget(_Countdown oldWidget) {
    super.didUpdateWidget(oldWidget);
    _schedule();
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  /// Rebuilds when the shown number of seconds next changes.
  void _schedule() {
    _tick?.cancel();
    _tick = null;
    final left = _left;
    if (left == null) return;
    final ms = left.inMilliseconds % 1000;
    _tick = Timer(Duration(milliseconds: ms == 0 ? 1000 : ms), () {
      if (!mounted) return;
      setState(_schedule);
    });
  }

  @override
  Widget build(BuildContext context) {
    final left = _left;
    final seconds = left == null ? null : (left.inMilliseconds / 1000).ceil();
    return widget.builder(context, seconds);
  }
}

/// Top bar, scrolling content and an optional bottom area.
class _PageLayout extends StatelessWidget {
  const new({
    required this.pageKey,
    required this.step,
    required this.leading,
    required this.children,
    this.trailing,
    this.bottom = const [],
  });

  final Key pageKey;
  final int step;
  final Widget? leading;

  /// Close button when the flow is a pushed route and [leading] is Back.
  final Widget? trailing;
  final List<Widget> children;
  final List<Widget> bottom;

  @override
  Widget build(BuildContext context) => Column(
    key: pageKey,
    children: [
      PairingTopBar(step: step, leading: leading, trailing: trailing),
      Expanded(
        child: ListView(
          padding: const EdgeInsets.only(bottom: 16),
          children: children,
        ),
      ),
      ...bottom,
    ],
  );
}

// -------------------------------------------------------------------- find

class _FindPage extends StatelessWidget {
  const new({
    required this.leading,
    required this.bluetooth,
    required this.bluetoothError,
    required this.scanner,
    required this.pairedSerials,
    required this.onRetry,
    required this.onSelect,
    required this.onWifiSetup,
  });

  final Widget? leading;
  final PairingBluetooth bluetooth;
  final Object? bluetoothError;
  final NearbyScanner? scanner;
  final Set<String> pairedSerials;
  final VoidCallback onRetry;
  final ValueChanged<NearbyCamera> onSelect;
  final VoidCallback onWifiSetup;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    return _PageLayout(
      pageKey: const Key('pairing-find'),
      step: 1,
      leading: leading,
      children: [
        const SizedBox(height: 34),
        RadarHero(
          icon:
              bluetooth == PairingBluetooth.ready ||
                  bluetooth == PairingBluetooth.checking
              ? Icons.bluetooth_rounded
              : Icons.bluetooth_disabled_rounded,
        ),
        PairingHeadline(
          title: l10n.pairingFindTitle,
          body: l10n.pairingFindBodyWithGr2,
        ),
        ..._status(context),
        SectionLabel(l10n.pairingWifiOnlySection),
        GroupBox(
          children: [
            InkWell(
              key: const Key('pairing-add-gr2'),
              onTap: onWifiSetup,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 56),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: c.accentSoft,
                          borderRadius: BorderRadius.circular(9),
                        ),
                        child: Icon(
                          Icons.wifi_rounded,
                          size: 18,
                          color: c.accent,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  l10n.pairingGr2Title,
                                  style: TextStyle(fontSize: 15, color: c.t1),
                                ),
                                const ExperimentalBadge(),
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              l10n.pairingGr2Subtitle,
                              style: TextStyle(fontSize: 12.5, color: c.t2),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      Icon(Icons.chevron_right_rounded, size: 20, color: c.t3),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
        FootNote(l10n.pairingFindNotListed),
        // No model is known yet: a camera that is not listed advertised
        // nothing.
        FootNote(l10n.pairingFindNotListedBluetoothSetting),
      ],
    );
  }

  /// What the find page says about a Bluetooth or scan [error].
  static String _errorText(AppLocalizations l10n, Object error) =>
      switch (error) {
        BleException(code: BleErrorCode.poweredOff) =>
          l10n.pairingBluetoothOffBody,
        BleException(code: BleErrorCode.unauthorized) =>
          l10n.pairingBluetoothDeniedBody,
        _ => l10n.pairingErrorCode(PairingFailureInfo.errorCode(error)),
      };

  List<Widget> _status(BuildContext context) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    Widget problem(String key, IconData icon, String title, String body) =>
        Padding(
          key: Key(key),
          padding: const EdgeInsets.only(top: 22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              GroupBox(
                children: [GroupRow(icon: icon, title: title, subtitle: body)],
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                child: OutlinedButton(
                  key: const Key('pairing-retry'),
                  onPressed: onRetry,
                  child: Text(l10n.pairingTryAgain),
                ),
              ),
            ],
          ),
        );
    switch (bluetooth) {
      case PairingBluetooth.checking:
        return [
          SectionLabel(l10n.pairingNearbySection),
          GroupBox(
            children: [
              GroupRow(
                leading: _spinner(c),
                title: l10n.pairingCheckingBluetooth,
              ),
            ],
          ),
        ];
      case PairingBluetooth.off:
        return [
          problem(
            'pairing-bluetooth-off',
            Icons.bluetooth_disabled_rounded,
            l10n.pairingBluetoothOffTitle,
            l10n.pairingBluetoothOffBody,
          ),
        ];
      case PairingBluetooth.denied:
        return [
          problem(
            'pairing-bluetooth-denied',
            Icons.block_rounded,
            l10n.pairingBluetoothDeniedTitle,
            l10n.pairingBluetoothDeniedBody,
          ),
        ];
      case PairingBluetooth.unsupported:
        return [
          Padding(
            key: const Key('pairing-bluetooth-unsupported'),
            padding: const EdgeInsets.only(top: 22),
            child: GroupBox(
              children: [
                GroupRow(
                  icon: Icons.bluetooth_disabled_rounded,
                  title: l10n.pairingBluetoothUnsupportedTitle,
                  subtitle: l10n.pairingBluetoothUnsupportedBody,
                ),
              ],
            ),
          ),
        ];
      case PairingBluetooth.error:
        return [
          problem(
            'pairing-bluetooth-error',
            Icons.error_outline_rounded,
            l10n.pairingBluetoothErrorTitle,
            _errorText(l10n, bluetoothError!),
          ),
        ];
      case PairingBluetooth.ready:
        final scanner = this.scanner!;
        return [
          SectionLabel(l10n.pairingNearbySection),
          ListenableBuilder(
            listenable: scanner,
            builder: (context, _) => GroupBox(
              children: [
                for (final camera in scanner.cameras)
                  _NearbyRow(
                    camera: camera,
                    paired:
                        camera.serial != null &&
                        pairedSerials.contains(camera.serial),
                    onAdd: () => onSelect(camera),
                  ),
                if (scanner.error case final error?)
                  GroupRow(
                    icon: Icons.error_outline_rounded,
                    title: l10n.pairingScanStopped,
                    subtitle: _errorText(l10n, error),
                    trailing: TrailingFit(
                      child: _SmallButton(
                        label: l10n.pairingRetry,
                        onPressed: onRetry,
                      ),
                    ),
                  )
                else
                  GroupRow(
                    leading: _spinner(c),
                    title: scanner.cameras.isEmpty
                        ? l10n.pairingLookingForCameras
                        : l10n.pairingStillLooking,
                  ),
              ],
            ),
          ),
        ];
    }
  }

  static Widget _spinner(GrColors c) => SizedBox(
    width: 32,
    height: 32,
    child: Center(
      child: SizedBox(
        width: 16,
        height: 16,
        child: CircularProgressIndicator(strokeWidth: 2, color: c.t3),
      ),
    ),
  );
}

/// The Bluetooth name and serial number a nearby [camera] advertises, as
/// one line, or null when it advertises neither.
String? _cameraDetails(AppLocalizations l10n, NearbyCamera camera) =>
    switch ((camera.bluetoothName, camera.serial)) {
      (final name?, final serial?) => l10n.pairingNameAndSerial(name, serial),
      (null, final serial?) => l10n.pairingSerialNumber(serial),
      (final name?, null) => name,
      (null, null) => null,
    };

class _NearbyRow extends StatelessWidget {
  const new({required this.camera, required this.paired, required this.onAdd});

  final NearbyCamera camera;
  final bool paired;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    final off = camera.powerOn == false;
    final details = _cameraDetails(l10n, camera);
    final note = off
        ? l10n.pairingNearbyOff
        : paired
        ? l10n.pairingNearbyPaired
        : null;
    return Padding(
      key: Key('nearby-${camera.key}'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: c.s3,
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(Icons.photo_camera_outlined, size: 18, color: c.t1),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  camera.model.shortName,
                  style: TextStyle(fontSize: 15, color: c.t1),
                ),
                if (details != null)
                  Text(details, style: GrFonts.monoStyle(context, size: 11.5)),
                if (note != null)
                  Text(note, style: TextStyle(fontSize: 12, color: c.t3)),
              ],
            ),
          ),
          const SizedBox(width: 10),
          _SmallButton(
            key: Key('pair-add-${camera.key}'),
            label: l10n.pairingAdd,
            onPressed: off ? null : onAdd,
          ),
        ],
      ),
    );
  }
}

class _SmallButton extends StatelessWidget {
  const new({required this.label, super.key, this.onPressed});

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => FilledButton(
    onPressed: onPressed,
    style: FilledButton.styleFrom(
      minimumSize: const Size(0, 34),
      padding: const EdgeInsets.symmetric(horizontal: 14),
      textStyle: const TextStyle(
        fontFamily: GrFonts.ui,
        fontSize: 13,
        fontWeight: FontWeight.w600,
      ),
    ),
    child: Text(label),
  );
}

// ------------------------------------------------------------ instructions

class _InstructionsPage extends StatelessWidget {
  const new({
    required this.leading,
    required this.trailing,
    required this.camera,
    required this.pairAt,
    required this.onPair,
  });

  final Widget leading;
  final Widget? trailing;
  final NearbyCamera camera;

  /// When the camera accepts the next attempt; Pair is off until then.
  final DateTime? pairAt;
  final VoidCallback onPair;

  @override
  Widget build(BuildContext context) =>
      _Countdown(until: pairAt, builder: _build);

  Widget _build(BuildContext context, int? wait) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    final passkey = camera.body.supports(CameraFeature.passkeyPairing);
    return _PageLayout(
      pageKey: const Key('pairing-instructions'),
      step: 2,
      leading: leading,
      trailing: trailing,
      bottom: [
        BottomAction(
          children: [
            FilledButton(
              key: const Key('pair-start'),
              onPressed: wait == null ? onPair : null,
              child: Text(l10n.pairingPair),
            ),
          ],
        ),
      ],
      children: [
        const SizedBox(height: 30),
        const CameraScreenHero.pairingMenu(),
        PairingHeadline(
          title: l10n.pairingInstructionsTitle,
          body: camera.body.supports(CameraFeature.bluetoothSettingMenu)
              ? l10n.pairingInstructionsBodyBluetoothSetting
              : l10n.pairingInstructionsBody,
        ),
        const SizedBox(height: 24),
        GroupBox(
          children: [
            GroupRow(
              leading: Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: c.s3,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(Icons.check_rounded, size: 18, color: c.ok),
              ),
              title: l10n.pairingFoundCamera(camera.model.shortName),
              subtitle: _cameraDetails(l10n, camera),
            ),
            GroupRow(
              icon: Icons.bluetooth_rounded,
              title: passkey
                  ? l10n.pairingEnterCodeNextTitle
                  : l10n.pairingConfirmCodeTitle,
              subtitle: passkey
                  ? l10n.pairingEnterCodeNextBody
                  : l10n.pairingConfirmCodeBody,
            ),
          ],
        ),
        if (wait != null) ...[const SizedBox(height: 12), _RetryWait(wait)],
        FootNote(l10n.pairingInstructionsPairingAgain),
      ],
    );
  }
}

/// How long the next pairing attempt has to wait.
class _RetryWait extends StatelessWidget {
  const new(this.seconds);

  final int seconds;

  @override
  Widget build(BuildContext context) => GroupBox(
    key: const Key('pairing-retry-wait'),
    children: [
      GroupRow(
        icon: Icons.schedule_rounded,
        title: context.l10n.pairingRetryWait(seconds),
      ),
    ],
  );
}

// ----------------------------------------------------------------- pairing

class _PairingPage extends StatelessWidget {
  const new({
    required this.leading,
    required this.trailing,
    required this.camera,
    required this.stage,
    required this.onCancel,
  });

  final Widget leading;
  final Widget? trailing;
  final NearbyCamera camera;
  final GrPairingStage stage;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final cameraName = camera.model.shortName;
    final passkey = camera.body.supports(CameraFeature.passkeyPairing);
    final confirming = stage != GrPairingStage.scanning;
    GrStepState state(GrPairingStage s) => s.index < stage.index
        ? GrStepState.done
        : s == stage
        ? GrStepState.now
        : GrStepState.todo;
    return _PageLayout(
      pageKey: const Key('pairing-progress'),
      step: 3,
      leading: leading,
      trailing: trailing,
      bottom: [
        BottomAction(
          children: [
            OutlinedButton(
              key: const Key('pairing-cancel'),
              onPressed: onCancel,
              child: Text(l10n.pairingCancel),
            ),
          ],
        ),
      ],
      children: [
        const SizedBox(height: 30),
        if (confirming)
          CameraScreenHero.authenticationCode(okButton: !passkey)
        else
          const RadarHero(),
        if (confirming)
          PairingHeadline(
            title: passkey
                ? l10n.pairingEnterCodeTitle
                : l10n.pairingCheckCodeTitle,
            body: passkey
                ? l10n.pairingEnterCodeBody
                : l10n.pairingCheckCodeBody,
          )
        else
          PairingHeadline(
            title: l10n.pairingConnectingTo(cameraName),
            body: l10n.pairingConnectingBody,
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(28, 26, 28, 0),
          child: GrStepList(
            steps: [
              GrStep(
                l10n.pairingConnectingTo(cameraName),
                state(GrPairingStage.scanning),
              ),
              GrStep(
                passkey ? l10n.pairingEnterCodeTitle : l10n.pairingStageConfirm,
                state(GrPairingStage.awaitingConfirmation),
                detail: passkey
                    ? l10n.pairingStepEnterCode
                    : l10n.pairingStageConfirmDetail,
              ),
              GrStep(
                l10n.pairingStageRegister,
                state(GrPairingStage.registering),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ----------------------------------------------------------------- failure

class _FailurePage extends StatelessWidget {
  const new({
    required this.leading,
    required this.error,
    required this.camera,
    required this.pairAt,
    required this.onPairAgain,
  });

  final Widget? leading;

  /// What `pairCamera` threw.
  final Object error;
  final NearbyCamera camera;

  /// When the camera accepts the next attempt, shown until then.
  final DateTime? pairAt;
  final VoidCallback onPairAgain;

  @override
  Widget build(BuildContext context) =>
      _Countdown(until: pairAt, builder: _build);

  Widget _build(BuildContext context, int? wait) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    final info = PairingFailureInfo.from(
      error,
      camera: camera.model.shortName,
      body: camera.body,
      l10n: l10n,
    );
    return _PageLayout(
      pageKey: const Key('pairing-failure'),
      step: 3,
      leading: leading,
      bottom: [
        BottomAction(
          children: [
            FilledButton(
              key: const Key('pair-again'),
              onPressed: onPairAgain,
              child: Text(l10n.pairingPairAgain),
            ),
          ],
        ),
      ],
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(28, 40, 28, 0),
          child: Align(
            alignment: Alignment.centerLeft,
            child: StatusBadge(
              icon: Icons.close_rounded,
              color: c.danger,
              size: 56,
            ),
          ),
        ),
        PairingHeadline(title: info.title, body: info.body),
        const SizedBox(height: 20),
        GroupBox(
          children: [
            for (var i = 0; i < info.steps.length; i++)
              GroupRow(leading: NumberTile(i + 1), title: info.steps[i]),
          ],
        ),
        if (wait != null) ...[const SizedBox(height: 12), _RetryWait(wait)],
        if (info.hintTitle case final hint?) ...[
          const SizedBox(height: 12),
          GroupBox(
            children: [
              GroupRow(
                icon: Icons.info_outline_rounded,
                title: hint,
                subtitle: info.hintBody,
              ),
            ],
          ),
        ],
        Padding(
          padding: const EdgeInsets.fromLTRB(28, 14, 28, 0),
          child: Text(
            info.detail,
            style: GrFonts.monoStyle(context, size: 11, color: c.t3),
          ),
        ),
      ],
    );
  }
}
