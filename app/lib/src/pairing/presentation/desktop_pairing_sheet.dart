import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/semantics.dart' show SemanticsService;
import 'package:flutter/services.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/cameras/domain/camera_store.dart';
import 'package:grphoto/src/cameras/presentation/camera_drawing.dart';
import 'package:grphoto/src/cameras/presentation/camera_rename.dart';
import 'package:grphoto/src/navigation/domain/desktop_navigation.dart';
import 'package:grphoto/src/pairing/domain/guarded_pairing_controller.dart';
import 'package:grphoto/src/pairing/domain/leftover_setting_controller.dart';
import 'package:grphoto/src/pairing/presentation/desktop_leftover_setting.dart';
import 'package:grphoto/src/pairing/presentation/desktop_pairing_pages.dart';
import 'package:grphoto/src/pairing/presentation/desktop_wifi_setup_sheet.dart';
import 'package:grphoto/src/pairing/presentation/pairing_countdown.dart';
import 'package:grphoto/src/pairing/presentation/pairing_widgets.dart';
import 'package:grphoto/src/shared/app_info.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_button.dart';
import 'package:grphoto/src/shared/widgets/desktop_card.dart';
import 'package:grphoto/src/shared/widgets/desktop_sheet.dart';
import 'package:grphoto/src/shared/widgets/desktop_shortcuts.dart';
import 'package:grphoto/src/shared/widgets/gr_step_list.dart';
import 'package:grphoto/src/shared/widgets/gr_text_field.dart';
import 'package:grphoto/src/shared/window/desktop_layout.dart';
import 'package:grphoto/src/shared/window/desktop_window.dart';
import 'package:material_ui/material_ui.dart';

/// Adds a camera on a Mac, in one sheet over the window: pairs one, or takes
/// the Wi-Fi details of one without Bluetooth.
class DesktopPairingSheet extends StatefulWidget {
  const new({super.key});

  /// Offers to turn off a setting an earlier pairing left on first.
  static Future<void> show(BuildContext context) async {
    await offerLeftoverSetting(context);
    if (!context.mounted) return;
    await showDesktopSheet<void>(
      context,
      dismissible: false,
      builder: (_) => const DesktopPairingSheet(),
    );
  }

  @override
  State<DesktopPairingSheet> createState() => _DesktopPairingSheetState();
}

class _DesktopPairingSheetState extends State<DesktopPairingSheet> {
  bool _wifiOnly = false;

  @override
  Widget build(BuildContext context) => _wifiOnly
      ? DesktopWifiSetupSheet(onBack: () => setState(() => _wifiOnly = false))
      : _GuardedPairingSheet(
          onWifiOnly: () => setState(() => _wifiOnly = true),
        );
}

/// [GuardedPairingController] does the work.
class _GuardedPairingSheet extends StatefulWidget {
  const new({required this.onWifiOnly});

  /// The user picked a camera that has no Bluetooth to pair over.
  final VoidCallback onWifiOnly;

  @override
  State<_GuardedPairingSheet> createState() => _GuardedPairingSheetState();
}

class _GuardedPairingSheetState extends State<_GuardedPairingSheet> {
  /// How long a page that goes on by itself stays at least, so that a step
  /// over in a moment does not flash by \[design\].
  static const _leastStay = Duration(milliseconds: 700);

  final TextEditingController _name = TextEditingController();
  late final CameraStore _cameras = Provided.of(context);
  late final DesktopNavigation _navigation = Provided.of(context);
  late final DesktopWindow _window = Provided.of(context);
  late final GuardedPairingController _pairing;
  late final VoidCallback _stopAsking;

  /// The page shown, which can be behind the controller's ([_leastStay]).
  GuardedPairingPage _page = GuardedPairingPage.find;
  DateTime _shownAt = clock.now();
  Timer? _next;

  /// Set on a page that ended with the setting still on.
  LeftoverSettingController? _leftover;

  /// What a screen reader said last.
  String? _said;

  @override
  void initState() {
    super.initState();
    _pairing = GuardedPairingController(
      environment: Provided.of(context),
      cameras: _cameras,
      connection: Provided.of(context),
      clientName: Provided.of<AppInfo>(context).clientName,
    );
    unawaited(_pairing.startFinding());
    _pairing.addListener(_onPairing);
    _stopAsking = _navigation.askBeforeLeaving(_mayLeave);
  }

  @override
  void dispose() {
    _stopAsking();
    _next?.cancel();
    _pairing.dispose();
    _leftover?.dispose();
    _name.dispose();
    super.dispose();
  }

  /// Quitting and closing the window wait until the setting is off. When it
  /// can't be turned off they are called off once, for the page to say so.
  Future<bool> _mayLeave() async {
    final ran = _pairing.running;
    await _pairing.stop();
    if (ran && (_pairing.failure?.settingLeftOn ?? false)) {
      unawaited(_window.perform(WindowAction.show));
      return false;
    }
    await _saveName();
    return true;
  }

  static bool _goesOnByItself(GuardedPairingPage page) => switch (page) {
    GuardedPairingPage.turningOn ||
    GuardedPairingPage.connecting ||
    GuardedPairingPage.code ||
    GuardedPairingPage.finishing ||
    GuardedPairingPage.stopping => true,
    GuardedPairingPage.find ||
    GuardedPairingPage.prepare ||
    GuardedPairingPage.ready ||
    GuardedPairingPage.done ||
    GuardedPairingPage.stopped => false,
  };

  void _onPairing() {
    if (!mounted) return;
    if (_pairing.page != _page) {
      final stay = _goesOnByItself(_page)
          ? _leastStay - clock.now().difference(_shownAt)
          : Duration.zero;
      if (stay > Duration.zero) {
        _next ??= Timer(stay, () {
          _next = null;
          _onPairing();
        });
      } else {
        _show(_pairing.page);
      }
    }
    setState(() {});
    _say();
  }

  void _show(GuardedPairingPage page) {
    _next?.cancel();
    _next = null;
    _page = page;
    _shownAt = clock.now();
    _leftover?.dispose();
    _leftover = null;
    if (page != GuardedPairingPage.done && page != GuardedPairingPage.stopped) {
      return;
    }
    if (_pairing.failure?.settingLeftOn ?? false) {
      _leftover = LeftoverSettingController(Provided.of(context))
        ..addListener(() => setState(() {}));
    }
    if (page == GuardedPairingPage.done) {
      _name.text = _cameras.cameras
          .firstWhere((camera) => camera.serial == _pairing.savedSerial)
          .name;
    }
  }

  /// A screen reader reads out the first page only, as a new route.
  void _say() {
    final content = _content(context, null);
    final now = [content.title, ?(content.now ?? content.message)].join('. ');
    if (now == _said) return;
    final first = _said == null;
    _said = now;
    if (first) return;
    unawaited(
      SemanticsService.sendAnnouncement(
        View.of(context),
        now,
        Directionality.of(context),
      ),
    );
  }

  /// Shown at once, whatever the page's least stay: the user asked for it.
  void _cancel() {
    unawaited(_pairing.stop());
    if (_pairing.page != _page) _show(_pairing.page);
    setState(() {});
  }

  Future<void> _saveName() async {
    final serial = _pairing.savedSerial;
    if (_page != GuardedPairingPage.done || serial == null) return;
    await saveTypedCameraName(_cameras, serial: serial, typed: _name.text);
  }

  void _close() {
    unawaited(_saveName());
    Navigator.of(context).pop();
  }

  void _openLibrary() {
    _close();
    _navigation.show(DesktopPage.library);
  }

  @override
  Widget build(BuildContext context) => PairingCountdown(
    until: switch (_page) {
      GuardedPairingPage.ready ||
      GuardedPairingPage.stopped => _pairing.nextAttemptAt,
      _ => null,
    },
    builder: (context, wait) {
      final content = _content(context, wait);
      final done = _page == GuardedPairingPage.done;
      return DesktopShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): ?content.escape,
          // Held down it is one press, not one for every page in turn.
          const SingleActivator(
            LogicalKeyboardKey.enter,
            includeRepeats: false,
          ): ?content.enter,
        },
        child: PopScope(
          canPop: false,
          child: DesktopSheet(
            key: Key('pairing-${_page.name}'),
            header: switch (content.step) {
              final step? when done => Column(
                spacing: 18,
                children: [
                  PairingProgress(step: step),
                  SizedBox(
                    width: 190,
                    child: CameraDrawing(body: _pairing.selected!.body),
                  ),
                ],
              ),
              final step? => PairingProgress(step: step),
              null => null,
            },
            centered: done,
            title: content.title,
            message: content.message,
            actions: content.actions,
            children: content.children,
          ),
        ),
      );
    },
  );

  _Content _content(BuildContext context, int? wait) {
    final l10n = context.l10n;
    final raised = GrColors.of(context).s2;
    final camera = _pairing.selected;
    final name = camera?.model.shortName ?? '';
    final passkey =
        camera?.body.supports(CameraFeature.passkeyPairing) ?? false;
    final cancel = DesktopButton(
      key: const Key('pairing-cancel'),
      label: l10n.pairingCancel,
      onPressed: _page == GuardedPairingPage.find ? _close : _cancel,
    );
    switch (_page) {
      case GuardedPairingPage.find:
        return (
          step: 0,
          title: l10n.pairingFindTitle,
          message: l10n.pairingFindBodyWithGr2,
          now: null,
          children: [
            NearbyCameras(
              finder: _pairing.finder,
              pairedSerials: _pairing.pairedSerials,
              onRetry: _pairing.startFinding,
              onSelect: _pairing.select,
            ),
            // Before the notes, so that it is in view in the lowest window.
            WifiOnlyCameras(onSelect: widget.onWifiOnly),
            PairingNote(l10n.pairingFindNotListed),
            // No model is known yet: a camera that is not listed advertised
            // nothing.
            PairingNote(l10n.pairingFindNotListedBluetoothSetting),
          ],
          actions: [cancel],
          enter: null,
          escape: _close,
        );
      case GuardedPairingPage.prepare:
        return (
          step: 1,
          title: l10n.pairingDesktopPrepareTitle,
          message: l10n.pairingDesktopPrepareBody,
          now: null,
          children: [
            PairingEffects(
              alreadyPaired: _pairing.pairedSerials.contains(camera?.serial),
            ),
          ],
          actions: [
            DesktopButton(
              key: const Key('pairing-back'),
              label: l10n.pairingBack,
              onPressed: () => unawaited(_pairing.startFinding()),
            ),
            DesktopButton.primary(
              key: const Key('pairing-continue'),
              label: l10n.pairingDesktopContinue,
              onPressed: _pairing.turnOn,
            ),
          ],
          enter: _pairing.turnOn,
          escape: _close,
        );
      case GuardedPairingPage.turningOn:
        final steps = _steps(
          switch (_pairing.stage) {
            null || GuardedPairingStage.approval => 0,
            GuardedPairingStage.turningOn => 1,
            GuardedPairingStage.waitingForBluetooth => 2,
            _ => 3,
          },
          [
            l10n.pairingDesktopApprovalTitle,
            l10n.pairingDesktopSettingOn,
            l10n.pairingDesktopBluetoothBack,
          ],
        );
        return (
          step: 1,
          title: l10n.pairingDesktopOnTitle,
          message: l10n.pairingDesktopOnBody,
          now: _now(steps),
          children: [GrStepList(steps: steps)],
          actions: [cancel],
          enter: null,
          escape: _cancel,
        );
      case GuardedPairingPage.ready:
        final pair = wait == null ? _pairing.pair : null;
        return (
          step: 2,
          title: l10n.pairingInstructionsTitle,
          message: null,
          now: null,
          children: [
            CameraScreenAndText(
              screen: CameraScreenHero.pairingMenu(color: raised),
              text: camera!.body.supports(CameraFeature.bluetoothSettingMenu)
                  ? l10n.pairingInstructionsBodyBluetoothSetting(thisDevice)
                  : l10n.pairingInstructionsBody(thisDevice),
            ),
            if (wait != null) PairingWait(wait),
            const PairedBefore(),
          ],
          actions: [
            cancel,
            DesktopButton.primary(
              key: const Key('pair-start'),
              label: l10n.pairingPair,
              onPressed: pair,
            ),
          ],
          enter: pair,
          escape: _cancel,
        );
      case GuardedPairingPage.connecting:
        return (
          step: 2,
          title: l10n.pairingConnectingTo(name),
          message: l10n.pairingConnectingBody,
          now: null,
          children: [
            GrStepList(
              steps: _steps(0, [
                l10n.pairingConnectingTo(name),
                if (passkey)
                  l10n.pairingEnterCodeTitle
                else
                  l10n.pairingStageConfirm,
                l10n.pairingStageRegister,
              ]),
            ),
          ],
          actions: [cancel],
          enter: null,
          escape: _cancel,
        );
      case GuardedPairingPage.code:
        final text = passkey
            ? l10n.pairingEnterCodeBody(thisDevice)
            : l10n.pairingCheckCodeBody(thisDevice);
        return (
          step: 2,
          title: passkey
              ? l10n.pairingEnterCodeTitle
              : l10n.pairingCheckCodeTitle,
          message: null,
          now: plainText(text),
          children: [
            CameraScreenAndText(
              screen: CameraScreenHero.authenticationCode(
                okButton: !passkey,
                color: raised,
              ),
              text: text,
            ),
          ],
          actions: [cancel],
          enter: null,
          escape: _cancel,
        );
      case GuardedPairingPage.finishing:
        final steps = _steps(
          switch (_pairing.stage) {
            _ when !_pairing.paired => 0,
            GuardedPairingStage.pairing || GuardedPairingStage.restoring => 1,
            _ => 2,
          },
          [
            if (_pairing.paired)
              l10n.pairingDoneTitle(name)
            else
              l10n.pairingStageRegister,
            l10n.pairingDesktopSettingOff,
            l10n.pairingDesktopReconnect(name),
          ],
          lastDetail: l10n.pairingDesktopReconnectDetail,
        );
        return (
          step: 3,
          title: l10n.pairingDesktopFinishTitle,
          message: l10n.pairingDesktopFinishBody,
          now: _now(steps),
          children: [
            GrStepList(steps: steps),
            PairingNote(l10n.pairingDesktopFinishNote),
          ],
          actions: const [],
          enter: null,
          escape: null,
        );
      case GuardedPairingPage.stopping:
        final changed = _pairing.settingChanged;
        return (
          step: null,
          title: changed
              ? l10n.pairingDesktopFinishTitle
              : l10n.pairingDesktopStoppingTitle,
          message: changed
              ? l10n.pairingDesktopFinishBody
              : l10n.pairingDesktopStoppingBody,
          now: null,
          children: [
            if (changed)
              GrStepList(steps: _steps(0, [l10n.pairingDesktopSettingOff])),
          ],
          actions: const [],
          enter: null,
          escape: null,
        );
      case GuardedPairingPage.done:
        final problem = _pairing.failure;
        return (
          step: 3,
          title: l10n.pairingDoneTitle(name),
          message: switch (problem?.failure) {
            null => l10n.pairingDesktopDoneBody,
            GuardedPairingFailure.proofFailed =>
              l10n.pairingDesktopDoneUnproved,
            GuardedPairingFailure.bluetoothNotOn =>
              l10n.pairingDesktopDoneBluetoothOff,
            // The setting is still on ([_leftover]), or quitting cut the
            // proof short.
            _ => null,
          },
          now: null,
          children: [
            if (_leftover case final setting?)
              LeftoverSettingCard(setting: setting),
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DesktopLabel(l10n.pairingDoneCameraName),
                GrTextField(
                  key: const Key('pairing-done-name'),
                  controller: _name,
                  maxLength: cameraNameLength,
                  textCapitalization: TextCapitalization.words,
                  onSubmitted: (_) => _leaving(_openLibrary)?.call(),
                ),
              ],
            ),
            DesktopButton.primary(
              key: const Key('pairing-done-button'),
              label: l10n.pairingDesktopOpenLibrary,
              size: DesktopButtonSize.large,
              onPressed: _leaving(_openLibrary),
            ),
          ],
          actions: const [],
          enter: _leaving(_openLibrary),
          escape: _leaving(_close),
        );
      case GuardedPairingPage.stopped:
        final failure = _pairing.failure!;
        final tryAgain = _leaving(_pairing.tryAgain);
        final info = StoppedPairing(
          failure,
          camera: camera!,
          settingChanged: _pairing.settingChanged,
          l10n: l10n,
        );
        return (
          step: null,
          title: info.title,
          message: info.body,
          now: null,
          children: [
            // First things first: how to try again comes after that.
            if (_leftover case final setting?)
              LeftoverSettingCard(setting: setting),
            if (_leftover == null ||
                _leftover!.state == LeftoverSettingState.off) ...[
              ...info.children,
              if (wait != null) PairingWait(wait),
            ],
            if (_leftover == null && _pairing.settingChanged)
              GrStepList(
                steps: [GrStep(l10n.pairingDesktopRestored, GrStepState.done)],
              ),
            if (info.detail case final detail?) PairingNote(detail),
          ],
          actions: [
            DesktopButton(
              key: const Key('pairing-close'),
              label: l10n.pairingClose,
              onPressed: _leaving(_close),
            ),
            DesktopButton.primary(
              key: const Key('pairing-try-again'),
              label: l10n.pairingTryAgain,
              onPressed: tryAgain,
            ),
          ],
          enter: tryAgain,
          escape: _leaving(_close),
        );
    }
  }

  /// [leave], unless the setting that was left on is being turned off.
  VoidCallback? _leaving(VoidCallback leave) =>
      _leftover?.state == LeftoverSettingState.turningOff ? null : leave;

  static List<GrStep> _steps(
    int now,
    List<String> titles, {
    String? lastDetail,
  }) => [
    for (final (i, title) in titles.indexed)
      GrStep(
        title,
        i < now
            ? GrStepState.done
            : i == now
            ? GrStepState.now
            : GrStepState.todo,
        detail: i == titles.length - 1 ? lastDetail : null,
      ),
  ];

  static String? _now(List<GrStep> steps) =>
      steps.where((step) => step.state == GrStepState.now).firstOrNull?.title;
}

/// What the sheet shows for one page.
typedef _Content = ({
  /// Of [PairingProgress]; null leaves it out, once nothing goes on.
  int? step,
  String title,
  String? message,

  /// What goes on now, for a screen reader to say after the title.
  String? now,
  List<Widget> children,
  List<Widget> actions,
  VoidCallback? enter,
  VoidCallback? escape,
});
