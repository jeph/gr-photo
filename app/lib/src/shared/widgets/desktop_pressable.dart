import 'dart:math' as math;

import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:material_ui/material_ui.dart';

/// How a [DesktopPressable] is pointed at.
typedef DesktopPress = ({bool hovered, bool pressed});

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
    this.label,
    this.tooltip,
    this.selected,
  });

  final VoidCallback? onPressed;
  final Widget Function(BuildContext context, DesktopPress press) builder;

  /// Of the control's corners, which the focus ring follows.
  final double radius;

  /// Said by a screen reader instead of what [builder] draws.
  final String? label;

  final String? tooltip;

  /// For one of several choices, or a control that is on or off.
  final bool? selected;

  @override
  State<DesktopPressable> createState() => _DesktopPressableState();
}

class _DesktopPressableState extends State<DesktopPressable> {
  bool _hovered = false;
  bool _pressed = false;
  bool _focused = false;

  late final _actions = <Type, Action<Intent>>{
    ActivateIntent: CallbackAction<ActivateIntent>(
      onInvoke: (_) => widget.onPressed?.call(),
    ),
  };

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
      button: true,
      enabled: enabled,
      selected: widget.selected,
      label: label,
      onTap: widget.onPressed,
      child: FocusableActionDetector(
        enabled: enabled,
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
                ? _FocusRing(GrColors.of(context).accent, widget.radius)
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
  const new(this.color, this.radius);

  static const _width = 2.0;

  /// Between the control and the ring.
  static const _gap = 2.0;

  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    const out = _gap + _width / 2;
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
      old.color != color || old.radius != radius;
}
