import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/cameras/presentation/camera_drawing.dart';
import 'package:grphoto/src/cameras/presentation/camera_identity.dart';
import 'package:grphoto/src/pairing/domain/camera_finder.dart';
import 'package:grphoto/src/pairing/presentation/pairing_failure.dart';
import 'package:grphoto/src/pairing/presentation/pairing_widgets.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_button.dart';
import 'package:grphoto/src/shared/widgets/desktop_card.dart';
import 'package:grphoto/src/shared/widgets/number_tile.dart';
import 'package:grphoto/src/shared/window/desktop_layout.dart';
import 'package:material_ui/material_ui.dart';

/// The steps of adding a camera on a Mac, with the one it is at.
class PairingProgress extends StatelessWidget {
  const new({required this.step, super.key}) : wifiOnly = false;

  const new wifiOnly({required this.step, super.key}) : wifiOnly = true;

  /// From 0.
  final int step;

  /// Adding a camera without Bluetooth, which has steps of its own.
  final bool wifiOnly;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    final names = [
      l10n.pairingDesktopStepFind,
      if (wifiOnly)
        l10n.connectionSheetLinkWifi
      else ...[
        l10n.pairingDesktopStepPrepare,
        l10n.pairingPair,
      ],
      l10n.pairingDesktopStepFinish,
    ];
    return Semantics(
      label:
          '${l10n.pairingStepCounter(step + 1, names.length)}, '
          '${names[step]}',
      excludeSemantics: true,
      child: Row(
        spacing: 8,
        children: [
          for (final (i, name) in names.indexed)
            Expanded(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border(
                    top: BorderSide(
                      width: 3,
                      color: i <= step ? c.accent : c.s4,
                    ),
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: i == step ? FontWeight.w600 : null,
                      color: i == step ? c.t1 : c.t3,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A small remark under what a page is about.
class PairingNote extends StatelessWidget {
  const new(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: TextStyle(
      fontSize: 12.5,
      height: 1.5,
      color: GrColors.of(context).t3,
    ),
  );
}

/// The cameras nearby, or why none can be found.
class NearbyCameras extends StatelessWidget {
  const new({
    required this.finder,
    required this.pairedSerials,
    required this.onRetry,
    required this.onSelect,
    super.key,
  });

  final CameraFinder finder;
  final Set<String> pairedSerials;
  final VoidCallback onRetry;
  final ValueChanged<NearbyCamera> onSelect;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return switch (finder.bluetooth) {
      PairingBluetooth.checking => _card(context, [_looking(context, false)]),
      PairingBluetooth.off => _problem(
        context,
        Icons.bluetooth_disabled_rounded,
        l10n.pairingBluetoothOffTitle,
        l10n.pairingBluetoothOffBody(thisDevice),
      ),
      PairingBluetooth.denied => _problem(
        context,
        Icons.block_rounded,
        l10n.pairingBluetoothDeniedTitle,
        l10n.pairingBluetoothDeniedBody(thisDevice),
      ),
      PairingBluetooth.unsupported => _card(context, [
        DesktopRow(
          icon: Icons.bluetooth_disabled_rounded,
          title: l10n.pairingBluetoothUnsupportedTitle,
          subtitle: l10n.pairingBluetoothUnsupportedBody(thisDevice),
        ),
      ]),
      PairingBluetooth.error => _problem(
        context,
        Icons.error_outline_rounded,
        l10n.pairingBluetoothErrorTitle,
        bluetoothErrorText(l10n, finder.error!),
      ),
      PairingBluetooth.ready => ListenableBuilder(
        listenable: finder.scanner!,
        builder: (context, _) {
          final cameras = finder.scanner!.cameras;
          return _card(context, [
            for (final camera in cameras)
              _NearbyRow(
                camera: camera,
                paired: pairedSerials.contains(camera.serial),
                onPressed: () => onSelect(camera),
              ),
            if (finder.scanner!.error case final error?)
              _problemRow(
                context,
                Icons.error_outline_rounded,
                l10n.pairingScanStopped,
                bluetoothErrorText(l10n, error),
              )
            else
              _looking(context, cameras.isNotEmpty),
          ]);
        },
      ),
    };
  }

  static Widget _card(BuildContext context, List<Widget> rows) =>
      DesktopCard(color: GrColors.of(context).s2, children: rows);

  Widget _problem(
    BuildContext context,
    IconData icon,
    String title,
    String body,
  ) => _card(context, [_problemRow(context, icon, title, body)]);

  Widget _problemRow(
    BuildContext context,
    IconData icon,
    String title,
    String body,
  ) => DesktopRow(
    icon: icon,
    title: title,
    subtitle: body,
    trailing: [
      DesktopButton(
        key: const Key('pairing-retry'),
        label: context.l10n.pairingTryAgain,
        size: DesktopButtonSize.small,
        onPressed: onRetry,
      ),
    ],
  );

  static Widget _looking(BuildContext context, bool foundSome) => DesktopRow(
    leading: SizedBox(
      width: _NearbyRow.pictureWidth,
      child: Center(
        child: SizedBox.square(
          dimension: 16,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: GrColors.of(context).t3,
          ),
        ),
      ),
    ),
    title: foundSome
        ? context.l10n.pairingStillLooking
        : context.l10n.pairingLookingForCameras,
  );
}

class _NearbyRow extends StatelessWidget {
  const new({
    required this.camera,
    required this.paired,
    required this.onPressed,
  });

  static const double pictureWidth = 52;

  final NearbyCamera camera;
  final bool paired;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    final off = camera.powerOn == false;
    final row = DesktopRow(
      key: Key('pair-add-${camera.key}'),
      leading: SizedBox(
        width: pictureWidth,
        child: CameraDrawing(body: camera.body, strokeWidth: 1),
      ),
      title: camera.model.shortName,
      subtitle: [
        if (camera.serial case final serial?) l10n.pairingSerialNumber(serial),
        if (off)
          l10n.pairingNearbyOff
        else if (paired)
          l10n.pairingNearbyPaired,
      ].join(' · '),
      trailing: [
        if (!off) Icon(Icons.chevron_right_rounded, size: 20, color: c.t3),
      ],
      onPressed: off ? null : onPressed,
    );
    return off ? Opacity(opacity: .6, child: row) : row;
  }
}

/// The way to a camera that no scan finds, as it has no Bluetooth.
class WifiOnlyCameras extends StatelessWidget {
  const new({required this.onSelect, super.key});

  final VoidCallback onSelect;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    return DesktopCard(
      label: l10n.pairingWifiOnlySection,
      color: c.s2,
      children: [
        DesktopRow(
          key: const Key('pairing-add-gr2'),
          leading: const SizedBox(
            width: _NearbyRow.pictureWidth,
            child: CameraDrawing(
              body: CameraBody(model: GrModel.gr2, firmware: null),
              strokeWidth: 1,
            ),
          ),
          title: l10n.pairingGr2Title,
          badge: const ExperimentalBadge(),
          subtitle: l10n.pairingGr2Subtitle,
          trailing: [Icon(Icons.chevron_right_rounded, size: 20, color: c.t3)],
          onPressed: onSelect,
        ),
      ],
    );
  }
}

/// What pairing does to the Mac's other Bluetooth devices.
class PairingEffects extends StatelessWidget {
  const new({required this.alreadyPaired, super.key});

  /// The app has the camera, which has to be forgotten on both sides first.
  final bool alreadyPaired;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        DesktopCard(
          color: GrColors.of(context).s2,
          children: [
            DesktopRow(
              icon: Icons.bluetooth_disabled_rounded,
              title: l10n.pairingDesktopDropTitle,
              subtitle: l10n.pairingDesktopDropBody,
            ),
            DesktopRow(
              icon: Icons.devices_other_rounded,
              title: l10n.pairingDesktopWaitTitle,
              subtitle: l10n.pairingDesktopWaitBody,
            ),
            DesktopRow(
              icon: Icons.lock_outline_rounded,
              title: l10n.pairingDesktopApprovalTitle,
              subtitle: l10n.pairingDesktopApprovalBody,
            ),
          ],
        ),
        if (alreadyPaired) const PairedBefore(),
      ],
    );
  }
}

/// A camera paired before has to be forgotten on both sides first.
class PairedBefore extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) => DesktopCard(
    color: GrColors.of(context).s2,
    children: [
      DesktopRow(
        icon: Icons.info_outline_rounded,
        title: context.l10n.pairingPairedBeforeTitle(thisDevice),
        subtitle: context.l10n.pairingPairedBeforeBody(thisDevice),
      ),
    ],
  );
}

/// The seconds until the camera accepts another attempt.
class PairingWait extends StatelessWidget {
  const new(this.seconds, {super.key});

  final int seconds;

  @override
  Widget build(BuildContext context) => DesktopCard(
    key: const Key('pairing-retry-wait'),
    color: GrColors.of(context).s2,
    children: [
      DesktopRow(
        icon: Icons.schedule_rounded,
        title: context.l10n.pairingRetryWait(seconds),
      ),
    ],
  );
}

/// A drawing of the camera's [screen] beside what to do.
class CameraScreenAndText extends StatelessWidget {
  const new({required this.screen, required this.text, super.key});

  final CameraScreenHero screen;

  /// Parts between `<b>` and `</b>` are drawn bold.
  final String text;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    return Row(
      spacing: 20,
      children: [
        screen,
        Expanded(
          child: Text.rich(
            TextSpan(
              children: boldSpans(
                text,
                TextStyle(color: c.t1, fontWeight: FontWeight.w700),
              ),
            ),
            style: TextStyle(fontSize: 13.5, height: 1.55, color: c.t2),
          ),
        ),
      ],
    );
  }
}

/// Why nothing was paired, and what to do about it.
@immutable
final class StoppedPairing {
  factory(
    GuardedPairingException stop, {
    required NearbyCamera camera,

    /// The temporary setting was on.
    required bool settingChanged,
    required AppLocalizations l10n,
  }) {
    switch (stop.failure) {
      // The page says that the setting is still on, so not that it went off
      // or never went on.
      case GuardedPairingFailure.settingUnavailable ||
              GuardedPairingFailure.overrideNotInEffect ||
              GuardedPairingFailure.overrideEnded
          when stop.settingLeftOn:
        return ._(
          title: l10n.pairingDesktopStoppedTitle,
          detail: l10n.pairingErrorCode(stop.failure.name),
        );
      case GuardedPairingFailure.cancelled:
        return ._(
          title: l10n.pairingDesktopStoppedTitle,
          body: !settingChanged
              ? l10n.pairingDesktopStoppedUnchanged
              : stop.settingLeftOn
              ? null
              : l10n.pairingDesktopStoppedBody,
          children: [
            if (settingChanged)
              _BeforeRetrying(l10n.pairingStepReopenExecutePairing),
          ],
        );
      case GuardedPairingFailure.approvalDeclined:
        return ._(
          title: l10n.pairingDesktopStoppedTitle,
          body: l10n.pairingDesktopDeclinedBody,
        );
      case GuardedPairingFailure.settingInUse:
        return ._(
          title: l10n.pairingDesktopInUseTitle,
          body: l10n.pairingDesktopInUseBody,
        );
      case GuardedPairingFailure.settingUnavailable ||
          GuardedPairingFailure.overrideNotInEffect:
        return ._(
          title: l10n.pairingDesktopUnavailableTitle,
          body: l10n.pairingDesktopUnavailableBody,
          detail: l10n.pairingErrorCode(stop.failure.name),
        );
      case GuardedPairingFailure.bluetoothNotOn:
        return ._(
          title: l10n.pairingBluetoothOffTitle,
          body: l10n.pairingBluetoothOffBody(thisDevice),
        );
      case GuardedPairingFailure.overrideEnded:
        return ._(
          title: l10n.pairingDesktopExpiredTitle,
          body: l10n.pairingDesktopExpiredBody,
        );
      case GuardedPairingFailure.pairingFailed ||
          // Only with a camera, which is then saved.
          GuardedPairingFailure.restoreFailed ||
          GuardedPairingFailure.proofFailed:
        final info = PairingFailureInfo.from(
          stop.cause ?? stop,
          camera: camera.model.shortName,
          body: camera.body,
          l10n: l10n,
        );
        return ._(
          title: info.title,
          body: info.body,
          children: [
            _NumberedSteps(info.steps),
            if (info.hintTitle != null) const PairedBefore(),
          ],
          detail: info.detail,
        );
    }
  }

  const new _({
    required this.title,
    this.body,
    this.children = const [],
    this.detail,
  });

  final String title;
  final String? body;
  final List<Widget> children;

  /// Shown small, for support.
  final String? detail;
}

class _BeforeRetrying extends StatelessWidget {
  const new(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => DesktopCard(
    color: GrColors.of(context).s2,
    children: [DesktopRow(icon: Icons.photo_camera_outlined, title: text)],
  );
}

class _NumberedSteps extends StatelessWidget {
  const new(this.steps);

  final List<String> steps;

  @override
  Widget build(BuildContext context) => DesktopCard(
    color: GrColors.of(context).s2,
    children: [
      for (final (i, step) in steps.indexed)
        DesktopRow(leading: NumberTile(i + 1), title: step),
    ],
  );
}
