import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';
import 'package:grphoto/src/settings/domain/settings.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_button.dart';
import 'package:grphoto/src/shared/widgets/desktop_pressable.dart';
import 'package:grphoto/src/shared/widgets/pressable.dart';
import 'package:grphoto/src/shared/widgets/window_layout.dart';
import 'package:grphoto/src/shared/window/desktop_layout.dart';
import 'package:grphoto/src/shoot/domain/shoot_drive.dart';
import 'package:grphoto/src/shoot/domain/shoot_model.dart';
import 'package:grphoto/src/shoot/presentation/shoot_format.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

/// Android delivers the volume buttons to the app as key events; iOS does
/// not, so the hint only promises them on Android.
bool get volumeShutter => defaultTargetPlatform == TargetPlatform.android;

/// Remote / Live view. Both modes put it in the same place ([inTopBar],
/// [shootPages]), so switching between them leaves it where it is.
class ShootModeSwitch extends StatelessWidget {
  const new({required this.mode, required this.onChanged, super.key});

  final ShootMode mode;
  final ValueChanged<ShootMode> onChanged;

  /// From this width of the top bar the switch stands in it \[design\].
  static const _inBarWidth = 600.0;

  /// Whether the switch stands in Shoot's top bar rather than in a row under
  /// it: where the bar is at least [_inBarWidth] wide. That is what the
  /// window's insets leave of it, the larger one taken on both sides (a phone
  /// on its side has its camera cutout at one), or the room beside the status
  /// in a [StatusBand]. [context] must have the window's insets.
  static bool inTopBar(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final insets = MediaQuery.paddingOf(context);
    final band = StatusBand.of(context);
    final double barWidth;
    if (band != null) {
      barWidth =
          width -
          math.max(insets.left, band.left) -
          math.max(insets.right, band.right);
    } else if (VerticalBar.of(context) != null) {
      // The vertical bar is the page's own, not a cutout.
      barWidth = width - insets.horizontal;
    } else {
      barWidth = width - 2 * math.max(insets.left, insets.right);
    }
    return barWidth >= _inBarWidth;
  }

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Container(
        key: const Key('shoot-mode'),
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: c.s2.withValues(alpha: .8),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: c.line),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (m, icon, label) in [
              (ShootMode.remote, Icons.bluetooth_rounded, l10n.shootModeRemote),
              (ShootMode.liveView, Icons.wifi_rounded, l10n.shootModeLiveView),
            ])
              Semantics(
                button: true,
                selected: m == mode,
                onTap: () => onChanged(m),
                excludeSemantics: true,
                label: label,
                child: Pressable(
                  key: Key('shoot-mode-${m.name}'),
                  onTap: () => onChanged(m),
                  shape: const StadiumBorder(),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    height: 32,
                    padding: const EdgeInsets.symmetric(horizontal: 15),
                    decoration: BoxDecoration(
                      color: m == mode ? c.s4 : Colors.transparent,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(icon, size: 15, color: m == mode ? c.t1 : c.t2),
                        const SizedBox(width: 7),
                        Text(
                          label,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: m == mode ? c.t1 : c.t2,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The two parts of Shoot's rows in a wide window with a [VerticalBar],
/// [width] wide: the pages either side of its fold where each is at least 280
/// wide ([WindowFold.book]), or else its two halves \[design\]. [context] must
/// have the window's insets.
BookFold shootPages(BuildContext context, double width) =>
    WindowFold.book(context, leastPage: 280) ??
    BookFold(first: width / 2, gap: 0, second: width / 2);

/// The shutter. While a self-timer runs it is a ring counting down the seconds
/// left, and tapping it cancels.
class ShutterButton extends StatefulWidget {
  const new({
    required this.model,
    required this.size,
    required this.color,
    required this.ringGap,
    super.key,
    this.ringWidth = 4,
  });

  final ShootModel model;
  final double size;
  final Color color;

  final double ringGap;
  final double ringWidth;

  @override
  State<ShutterButton> createState() => _ShutterButtonState();
}

class _ShutterButtonState extends State<ShutterButton> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    widget.model.addListener(_onModel);
    _onModel();
  }

  @override
  void didUpdateWidget(ShutterButton old) {
    super.didUpdateWidget(old);
    if (!identical(old.model, widget.model)) {
      old.model.removeListener(_onModel);
      widget.model.addListener(_onModel);
    }
  }

  @override
  void dispose() {
    widget.model.removeListener(_onModel);
    _tick?.cancel();
    super.dispose();
  }

  void _onModel() {
    final counting = widget.model.countdownEnds != null;
    if (counting && _tick == null) {
      _tick = Timer.periodic(
        const Duration(milliseconds: 100),
        (_) => setState(() {}),
      );
    } else if (!counting && _tick != null) {
      _tick!.cancel();
      _tick = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final model = widget.model;
    final ends = model.countdownEnds;
    final length = model.countdown;
    final size = widget.size;
    final enabled = model.canShoot;
    final onTap = enabled ? () => unawaited(model.shutter()) : null;
    final l10n = context.l10n;
    final Widget face;
    final String label;
    if (ends != null && length != null) {
      final left = ends.difference(DateTime.now());
      final fraction = length.inMilliseconds == 0
          ? 0.0
          : (left.inMilliseconds / length.inMilliseconds).clamp(0.0, 1.0);
      final seconds = math.max(0, (left.inMilliseconds / 1000).ceil());
      label = l10n.shootCancelTimerSemantics(seconds);
      face = CustomPaint(
        key: const Key('shoot-countdown'),
        painter: _RingPainter(
          fraction: fraction,
          color: widget.color,
          track: c.line2,
          width: 6,
        ),
        child: Center(
          child: Text(
            NumberFormat.decimalPattern(
              Localizations.localeOf(context).toString(),
            ).format(seconds),
            style: GrFonts.monoStyle(
              context,
              size: size * .3,
              color: widget.color,
              weight: FontWeight.w500,
            ),
          ),
        ),
      );
    } else {
      label = l10n.shootShutter;
      face = DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: widget.color, width: widget.ringWidth),
        ),
        child: Padding(
          padding: EdgeInsets.all(widget.ringGap),
          child: AnimatedScale(
            scale: model.capturing ? .88 : 1,
            duration: const Duration(milliseconds: 120),
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: model.capturing
                    ? widget.color.withValues(alpha: .6)
                    : widget.color,
              ),
            ),
          ),
        ),
      );
    }
    final button = AnimatedOpacity(
      opacity: enabled ? 1 : .35,
      duration: const Duration(milliseconds: 200),
      child: SizedBox.square(dimension: size, child: face),
    );
    if (usesDesktopLayout) {
      return DesktopPressable(
        key: const Key('shoot-shutter'),
        onPressed: onTap,
        radius: size / 2,
        label: label,
        builder: (context, press) => AnimatedScale(
          scale: press.pressed ? .95 : (press.hovered ? 1.02 : 1),
          duration: const Duration(milliseconds: 80),
          child: button,
        ),
      );
    }
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: Pressable(
        key: const Key('shoot-shutter'),
        onTap: onTap,
        shape: const CircleBorder(),
        child: button,
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  new({
    required this.fraction,
    required this.color,
    required this.track,
    required this.width,
  });

  final double fraction;
  final Color color;
  final Color track;
  final double width;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(width / 2);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round;
    canvas
      ..drawArc(rect, 0, math.pi * 2, false, paint..color = track)
      ..drawArc(
        rect,
        -math.pi / 2,
        math.pi * 2 * fraction,
        false,
        paint..color = color,
      );
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.fraction != fraction || old.color != color || old.track != track;
}

/// Under the shutter: what to do, or why it can't be pressed yet.
class ShootPowerLine extends StatelessWidget {
  const new({required this.model, super.key});

  final ShootModel model;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final connection = model.connection;
    final l10n = context.l10n;
    final style = TextStyle(fontSize: 13, color: c.t2);
    final name = connection.camera?.name;
    Widget waiting(String text) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox.square(
          dimension: 12,
          child: CircularProgressIndicator(strokeWidth: 1.6, color: c.t2),
        ),
        const SizedBox(width: 8),
        Flexible(child: Text(text, style: style)),
      ],
    );
    final linking =
        connection.status == ConnectionStatus.connecting &&
        connection.step == ConnectStep.bluetooth;
    if (connection.status == ConnectionStatus.connecting && !linking) {
      return waiting(l10n.connectionPillConnectingWifi);
    }
    if (linking || !model.linked) {
      return waiting(
        name == null
            ? l10n.shootConnectingBluetoothUnnamed
            : l10n.shootConnectingBluetooth(name),
      );
    }
    return switch (model.power) {
      ShootPower.idle || ShootPower.waking => waiting(
        name == null ? l10n.shootTurningOnUnnamed : l10n.shootTurningOn(name),
      ),
      ShootPower.ready when model.countdownEnds != null => Text(
        l10n.shootTapToCancelTimer(thisDevice),
        style: style,
      ),
      ShootPower.ready => Text(
        volumeShutter
            ? l10n.shootTapToShootVolume
            : l10n.shootTapToShoot(thisDevice),
        style: style,
      ),
      ShootPower.off || ShootPower.failed => Column(
        key: const Key('shoot-off'),
        children: [
          Text(switch ((model.power, name)) {
            (ShootPower.off, null) => l10n.shootCameraOffUnnamed,
            (ShootPower.off, final name?) => l10n.shootCameraOff(name),
            (_, null) => l10n.shootTurnOnFailedUnnamed,
            (_, final name?) => l10n.shootTurnOnFailed(name),
          }, style: style),
          if (model.powerFailure case final failure?)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                shootPowerFailureMessage(l10n, failure),
                key: const Key('shoot-power-failure'),
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: c.t3),
              ),
            ),
          const SizedBox(height: 10),
          if (usesDesktopLayout)
            DesktopButton.primary(
              key: const Key('shoot-turn-on'),
              label: l10n.shootTurnOn,
              onPressed: model.turnOn,
            )
          else
            FilledButton(
              key: const Key('shoot-turn-on'),
              onPressed: model.turnOn,
              child: Text(l10n.shootTurnOn),
            ),
        ],
      ),
    };
  }
}

Future<void> showDrivePicker(BuildContext context, ShootModel model) async {
  final current = model.driveAndTimer?.$1;
  final picked = await showModalBottomSheet<ShootDrive>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: ListView(
        key: const Key('shoot-drive-sheet'),
        shrinkWrap: true,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text(
              context.l10n.shootDrive,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
            ),
          ),
          for (final d in ShootDrive.values)
            ListTile(
              key: Key('shoot-drive-${d.name}'),
              title: Text(d.label(context.l10n)),
              trailing: d == current ? const Icon(Icons.check_rounded) : null,
              onTap: () => Navigator.of(context).pop(d),
            ),
        ],
      ),
    ),
  );
  if (picked != null) await model.setDrive(picked);
}

Future<String?> showSettingPicker(
  BuildContext context, {
  required String title,
  required String key,
  required List<String> options,
  required String? current,
}) => showModalBottomSheet<String>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (context) => SafeArea(
    child: ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .6,
      ),
      child: ListView(
        key: Key('shoot-setting-sheet-$key'),
        shrinkWrap: true,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text(
              title,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
            ),
          ),
          for (final o in options)
            ListTile(
              key: Key('shoot-option-$key-$o'),
              title: Text(settingLabel(context.l10n, key, o)),
              trailing: o == current ? const Icon(Icons.check_rounded) : null,
              onTap: () => Navigator.of(context).pop(o),
            ),
        ],
      ),
    ),
  ),
);
