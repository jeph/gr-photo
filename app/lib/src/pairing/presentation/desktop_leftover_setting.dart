import 'dart:async';

import 'package:flutter/services.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/pairing/domain/leftover_setting_controller.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_button.dart';
import 'package:grphoto/src/shared/widgets/desktop_card.dart';
import 'package:grphoto/src/shared/widgets/desktop_sheet.dart';
import 'package:grphoto/src/shared/widgets/desktop_shortcuts.dart';
import 'package:grphoto/src/shared/widgets/gr_step_list.dart';
import 'package:grphoto/src/shared/widgets/toast.dart';
import 'package:material_ui/material_ui.dart';

/// Offers to turn off the Bluetooth setting for pairing when an earlier run
/// of the app left it on. Completes once that is answered, or at once when
/// there is none. An answer of Later holds until the next time this is
/// called.
Future<void> offerLeftoverSetting(BuildContext context) async {
  final environment = Provided.of<GrCameraEnvironment>(context);
  if (!await LeftoverPairingSetting(environment).exists()) return;
  if (!context.mounted) return;
  await showDesktopSheet<void>(
    context,
    dismissible: false,
    builder: (_) => const _LeftoverSettingSheet(),
  );
}

class _LeftoverSettingSheet extends StatefulWidget {
  const new();

  @override
  State<_LeftoverSettingSheet> createState() => _LeftoverSettingSheetState();
}

class _LeftoverSettingSheetState extends State<_LeftoverSettingSheet> {
  late final LeftoverSettingController _setting = LeftoverSettingController(
    Provided.of(context),
  );

  @override
  void dispose() {
    _setting.dispose();
    super.dispose();
  }

  void _later() {
    if (_setting.state == LeftoverSettingState.on) Navigator.of(context).pop();
  }

  Future<void> _turnOff() async {
    await _setting.turnOff();
    if (!mounted || _setting.state != LeftoverSettingState.off) return;
    Toasts.of(context).done(context.l10n.pairingDesktopRestored);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) => DesktopShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.escape): _later,
      const SingleActivator(
        LogicalKeyboardKey.enter,
        includeRepeats: false,
      ): () =>
          unawaited(_turnOff()),
    },
    child: PopScope(
      canPop: false,
      child: ListenableBuilder(listenable: _setting, builder: _build),
    ),
  );

  Widget _build(BuildContext context, _) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    final asks = _setting.state == LeftoverSettingState.on;
    return DesktopSheet(
      key: const Key('leftover-setting'),
      width: 460,
      title: l10n.pairingDesktopLeftTitle,
      message: l10n.pairingDesktopLeftBody,
      actions: [
        DesktopButton(
          key: const Key('leftover-later'),
          label: l10n.pairingDesktopLater,
          onPressed: asks ? _later : null,
        ),
        DesktopButton.primary(
          key: const Key('leftover-turn-off'),
          label: l10n.pairingDesktopTurnOff,
          onPressed: asks ? () => unawaited(_turnOff()) : null,
        ),
      ],
      children: [
        if (!asks)
          GrStepList(
            steps: [
              GrStep(
                l10n.pairingDesktopSettingOff,
                GrStepState.now,
                detail: l10n.pairingDesktopApprovalTitle,
              ),
            ],
          )
        else if (_setting.failure case final failure?)
          Semantics(
            liveRegion: true,
            child: Text(
              _failureText(l10n, failure),
              style: TextStyle(fontSize: 13, height: 1.5, color: c.danger),
            ),
          )
        else
          Text(
            l10n.pairingDesktopLeftHint,
            style: TextStyle(fontSize: 12.5, height: 1.5, color: c.t3),
          ),
      ],
    );
  }
}

String _failureText(AppLocalizations l10n, GuardedPairingFailure failure) =>
    failure == GuardedPairingFailure.settingInUse
    ? '${l10n.pairingDesktopInUseTitle}. ${l10n.pairingDesktopInUseBody}'
    : l10n.pairingDesktopLeftFailed;

/// On a page of pairing that ended with the setting still on.
class LeftoverSettingCard extends StatelessWidget {
  const new({required this.setting, super.key});

  final LeftoverSettingController setting;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    if (setting.state == LeftoverSettingState.off) {
      return Semantics(
        liveRegion: true,
        child: GrStepList(
          steps: [GrStep(l10n.pairingDesktopRestored, GrStepState.done)],
        ),
      );
    }
    final failure = setting.failure;
    return DesktopCard(
      color: c.s2,
      children: [
        DesktopRow(
          leading: Icon(Icons.warning_amber_rounded, size: 19, color: c.danger),
          title: l10n.pairingDesktopLeftOnTitle,
          subtitle: failure == null
              ? l10n.pairingDesktopLeftOnBody
              : _failureText(l10n, failure),
          trailing: [
            DesktopButton(
              key: const Key('leftover-turn-off'),
              label: l10n.pairingDesktopTurnOff,
              size: DesktopButtonSize.small,
              onPressed: setting.state == LeftoverSettingState.on
                  ? () => unawaited(setting.turnOff())
                  : null,
            ),
          ],
        ),
      ],
    );
  }
}
