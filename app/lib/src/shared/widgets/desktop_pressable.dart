import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:material_ui/material_ui.dart';

/// How a [DesktopPressable] is pointed at.
typedef DesktopPress = ({bool hovered, bool pressed});

final Set<LogicalKeyboardKey> _pressing = {
  LogicalKeyboardKey.space,
  LogicalKeyboardKey.enter,
  LogicalKeyboardKey.numpadEnter,
};

/// For a control's `onKeyEvent`: Space or Enter held down is one press. More
/// would take picture after picture, or open and close a menu.
KeyEventResult ignoreHeldPress(FocusNode _, KeyEvent event) =>
    event is KeyRepeatEvent && _pressing.contains(event.logicalKey)
    ? KeyEventResult.handled
    : KeyEventResult.ignored;

/// What every control of the desktop layout is made of: a click, Space or
/// Enter runs [onPressed], and focus from the keyboard shows as a ring round
/// it. [builder] draws the control and how it answers the pointer. Without
/// [onPressed] it is disabled.
class DesktopPressable extends StatefulWidget {
  const new({
    required this.onPressed,
    required this.builder,
    super.key,
    this.radius = 9,
    this.ringInside = false,
    this.label,
    this.tooltip,
    this.selected,
    this.toggled,
  });

  final VoidCallback? onPressed;
  final Widget Function(BuildContext context, DesktopPress press) builder;

  /// Of the control's corners, which the focus ring follows.
  final double radius;

  /// Draws the focus ring within the control's edge: for one that fills the
  /// width of a card, which cuts off what lies outside.
  final bool ringInside;

  /// Said by a screen reader instead of what [builder] draws.
  final String? label;

  final String? tooltip;

  /// For one of several choices, or a button that stays down.
  final bool? selected;

  /// For a switch, which a screen reader then calls that and not a button.
  final bool? toggled;

  @override
  State<DesktopPressable> createState() => _DesktopPressableState();
}

class _DesktopPressableState extends State<DesktopPressable> {
  bool _hovered = false;
  bool _pressed = false;
  bool _focused = false;
  final _focus = FocusNode(onKeyEvent: ignoreHeldPress);

  late final _actions = <Type, Action<Intent>>{
    ActivateIntent: CallbackAction<ActivateIntent>(
      onInvoke: (_) => widget.onPressed?.call(),
    ),
  };

  @override
  void didUpdateWidget(DesktopPressable old) {
    super.didUpdateWidget(old);
    if (widget.onPressed == null) _giveUpFocus();
  }

  @override
  void deactivate() {
    _giveUpFocus();
    super.deactivate();
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  /// Before the control is disabled or goes away, when the focus would pass
  /// back to the control that had it last, anywhere in the window, and Space
  /// or Enter would press that one.
  void _giveUpFocus() {
    if (_focus.hasFocus) _focus.unfocus();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null;
    final label = widget.label;
    final child = widget.builder(context, (
      hovered: enabled && _hovered,
      pressed: enabled && _pressed,
    ));
    final control = Semantics(
      container: true,
      button: widget.toggled == null,
      enabled: enabled,
      selected: widget.selected,
      toggled: widget.toggled,
      label: label,
      onTap: widget.onPressed,
      child: FocusableActionDetector(
        enabled: enabled,
        focusNode: _focus,
        actions: _actions,
        onShowHoverHighlight: (on) => setState(() => _hovered = on),
        onShowFocusHighlight: (on) => setState(() => _focused = on),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
          onTapUp: enabled ? (_) => setState(() => _pressed = false) : null,
          onTapCancel: enabled ? () => setState(() => _pressed = false) : null,
          onTap: widget.onPressed,
          child: CustomPaint(
            foregroundPainter: enabled && _focused
                ? _FocusRing(
                    GrColors.of(context).accent,
                    widget.radius,
                    inside: widget.ringInside,
                  )
                : null,
            child: label == null ? child : ExcludeSemantics(child: child),
          ),
        ),
      ),
    );
    final tooltip = widget.tooltip;
    if (tooltip == null) return control;
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 600),
      excludeFromSemantics: true,
      child: control,
    );
  }
}

class _FocusRing extends CustomPainter {
  const new(this.color, this.radius, {required this.inside});

  static const _width = 2.0;

  /// Between the control and the ring.
  static const _gap = 2.0;

  final Color color;
  final double radius;
  final bool inside;

  @override
  void paint(Canvas canvas, Size size) {
    final out = inside ? -_width / 2 : _gap + _width / 2;
    final corner = math.min(radius, size.shortestSide / 2) + out;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        (Offset.zero & size).inflate(out),
        Radius.circular(corner),
      ),
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = _width,
    );
  }

  @override
  bool shouldRepaint(_FocusRing old) =>
      old.color != color || old.radius != radius || old.inside != inside;
}
