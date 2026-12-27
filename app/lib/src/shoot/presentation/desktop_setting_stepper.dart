import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_card.dart';
import 'package:grphoto/src/shared/widgets/desktop_menu.dart';
import 'package:grphoto/src/shared/widgets/desktop_pressable.dart';
import 'package:grphoto/src/shoot/domain/live_view_controller.dart';
import 'package:grphoto/src/shoot/presentation/shoot_actions.dart';
import 'package:grphoto/src/shoot/presentation/shoot_format.dart';
import 'package:material_ui/material_ui.dart';

/// Aperture, shutter, ISO or EV beside live view: the value, and under it the
/// values next to it with an arrow at each end. A click elsewhere on it opens
/// the menu of all its values. A setting the exposure mode leaves to the
/// camera shows its value only.
///
/// It is one stop for the keyboard: the arrow keys step through the values,
/// Space and Enter open the menu.
class DesktopSettingStepper extends StatelessWidget {
  const new({required this.live, required this.settingKey, super.key});

  final LiveViewController live;

  /// The `/v1/props` key.
  final String settingKey;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final name = settingName(l10n, settingKey);
    final current = live.props?.setting(settingKey)?.current;
    final setting = live.editableSetting(settingKey);
    if (setting == null) {
      final setByCamera = current != null && live.modeSettled;
      return MergeSemantics(
        child: Padding(
          padding: _padding,
          child: _Value(
            title: setByCamera ? l10n.shootDesktopSetByCamera(name) : name,
            value: _label(l10n, current),
            editable: false,
          ),
        ),
      );
    }
    void select(String value) {
      if (value == current) return;
      unawaited(changeLiveSetting(context, live, settingKey, value));
    }

    return DesktopMenu<String>(
      values: setting.options!,
      selected: current,
      labelOf: (value) => _label(l10n, value),
      onSelected: select,
      builder: (context, open) => _Steps(
        name: name,
        setting: setting,
        labelOf: (value) => _label(l10n, value),
        onSelect: select,
        onOpen: open,
      ),
    );
  }

  static const _padding = EdgeInsets.symmetric(horizontal: 14, vertical: 10);

  String _label(AppLocalizations l10n, String? value) =>
      value == null ? '—' : settingLabel(l10n, settingKey, value);
}

class _Steps extends StatelessWidget {
  const new({
    required this.name,
    required this.setting,
    required this.labelOf,
    required this.onSelect,
    required this.onOpen,
  });

  final String name;
  final GrSetting setting;
  final String Function(String? value) labelOf;
  final ValueChanged<String> onSelect;
  final VoidCallback? onOpen;

  /// How many values show at once.
  static const _shown = 3;

  @override
  Widget build(BuildContext context) {
    final options = setting.options!;
    final current = setting.current;
    // -1 for a value the camera does not list.
    final index = options.indexOf(current ?? '');
    final lower = index > 0 ? options[index - 1] : null;
    final higher = index >= 0 && index + 1 < options.length
        ? options[index + 1]
        : null;
    VoidCallback? to(String? value) =>
        value == null ? null : () => onSelect(value);
    final onLower = to(lower);
    final onHigher = to(higher);
    final last = math.max(0, options.length - _shown);
    final first = math.min(math.max(0, index - 1), last);
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, event) => _onKey(
        event,
        rightToLeft: Directionality.of(context) == TextDirection.rtl,
        onLower: onLower,
        onHigher: onHigher,
      ),
      child: MergeSemantics(
        child: Semantics(
          value: labelOf(current),
          decreasedValue: lower == null ? null : labelOf(lower),
          increasedValue: higher == null ? null : labelOf(higher),
          onDecrease: onLower,
          onIncrease: onHigher,
          child: DesktopPressable(
            onPressed: onOpen,
            label: name,
            radius: DesktopCard.radius,
            ringInside: true,
            builder: (context, press) => Container(
              padding: DesktopSettingStepper._padding,
              color: press.hovered ? GrColors.of(context).line : null,
              child: Column(
                children: [
                  _Value(title: name, value: labelOf(current), editable: true),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      _Arrow(Icons.chevron_left_rounded, onLower),
                      for (final value in options.skip(first).take(_shown))
                        Expanded(
                          child: _Option(
                            label: labelOf(value),
                            selected: value == current,
                            onPressed: () => onSelect(value),
                          ),
                        ),
                      _Arrow(Icons.chevron_right_rounded, onHigher),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// A key held down steps once: each step is a request to the camera.
  static KeyEventResult _onKey(
    KeyEvent event, {
    required bool rightToLeft,
    required VoidCallback? onLower,
    required VoidCallback? onHigher,
  }) {
    final step = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowUp => onHigher,
      LogicalKeyboardKey.arrowDown => onLower,
      LogicalKeyboardKey.arrowRight => rightToLeft ? onLower : onHigher,
      LogicalKeyboardKey.arrowLeft => rightToLeft ? onHigher : onLower,
      _ => null,
    };
    if (!_arrows.contains(event.logicalKey)) return KeyEventResult.ignored;
    if (event is KeyDownEvent) step?.call();
    // At either end too, where the app would move the focus away.
    return KeyEventResult.handled;
  }

  static final Set<LogicalKeyboardKey> _arrows = {
    LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.arrowDown,
    LogicalKeyboardKey.arrowRight,
    LogicalKeyboardKey.arrowLeft,
  };
}

class _Value extends StatelessWidget {
  const new({required this.title, required this.value, required this.editable});

  final String title;
  final String value;
  final bool editable;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    return Row(
      spacing: 8,
      children: [
        Expanded(
          child: Text(title, style: TextStyle(fontSize: 12, color: c.t2)),
        ),
        Text(
          value,
          // Keeps the sign in front of the number.
          textDirection: TextDirection.ltr,
          style: GrFonts.monoStyle(
            context,
            size: 17,
            weight: FontWeight.w500,
            color: editable ? c.t1 : c.t3,
          ),
        ),
      ],
    );
  }
}

class _Arrow extends StatelessWidget {
  const new(this.icon, this.onPressed);

  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    return _Part(
      onPressed: onPressed,
      builder: (hovered) => SizedBox.square(
        dimension: 28,
        child: Icon(
          icon,
          size: 18,
          color: onPressed == null ? c.t3 : (hovered ? c.t1 : c.t2),
        ),
      ),
    );
  }
}

class _Option extends StatelessWidget {
  const new({
    required this.label,
    required this.selected,
    required this.onPressed,
  });

  final String label;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    return _Part(
      onPressed: selected ? null : onPressed,
      builder: (hovered) => SizedBox(
        height: 28,
        child: Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              label,
              textDirection: TextDirection.ltr,
              style: GrFonts.monoStyle(
                context,
                size: 12,
                weight: selected ? FontWeight.w500 : FontWeight.w400,
                color: selected || hovered ? c.t1 : c.t2,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A part of the stepper for the mouse only: the keyboard and a screen reader
/// have the stepper as a whole.
class _Part extends StatefulWidget {
  const new({required this.onPressed, required this.builder});

  /// Null does nothing, rather than open the menu.
  final VoidCallback? onPressed;
  final Widget Function(bool hovered) builder;

  @override
  State<_Part> createState() => _PartState();
}

class _PartState extends State<_Part> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) => setState(() => _hovered = true),
    onExit: (_) => setState(() => _hovered = false),
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onPressed ?? () {},
      child: widget.builder(_hovered),
    ),
  );
}
