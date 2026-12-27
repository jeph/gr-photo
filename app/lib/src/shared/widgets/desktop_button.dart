import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_pressable.dart';
import 'package:material_ui/material_ui.dart';

enum DesktopButtonSize {
  /// In a row of a card.
  small(height: 28, padding: 13, fontSize: 13),
  regular(height: 32, padding: 16, fontSize: 13),

  /// The one thing to do on a page that has nothing else yet.
  large(height: 40, padding: 22, fontSize: 14);

  new({required this.height, required this.padding, required this.fontSize});

  final double height;
  final double padding;
  final double fontSize;
}

enum _ButtonRole { plain, primary, danger }

/// A button with a label. [DesktopButton.primary] does what the page or sheet
/// is about; [DesktopButton.danger] deletes something.
class DesktopButton extends StatelessWidget {
  const new({
    required this.label,
    required this.onPressed,
    super.key,
    this.icon,
    this.trailingIcon,
    this.size = DesktopButtonSize.regular,
    this.semanticsLabel,
  }) : _role = _ButtonRole.plain;

  const new primary({
    required this.label,
    required this.onPressed,
    super.key,
    this.icon,
    this.trailingIcon,
    this.size = DesktopButtonSize.regular,
    this.semanticsLabel,
  }) : _role = _ButtonRole.primary;

  const new danger({
    required this.label,
    required this.onPressed,
    super.key,
    this.icon,
    this.trailingIcon,
    this.size = DesktopButtonSize.regular,
    this.semanticsLabel,
  }) : _role = _ButtonRole.danger;

  final String label;

  /// Null disables it.
  final VoidCallback? onPressed;

  final IconData? icon;

  /// After the label, such as the arrow of a button that opens a menu.
  final IconData? trailingIcon;

  final DesktopButtonSize size;

  /// Said by a screen reader instead of [label], where that alone does not
  /// say what the button is for.
  final String? semanticsLabel;
  final _ButtonRole _role;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final primary = _role == _ButtonRole.primary;
    final foreground = switch (_role) {
      _ButtonRole.plain => c.t1,
      _ButtonRole.primary => c.accentInk,
      _ButtonRole.danger => c.danger,
    };
    final radius = size.height / 2;
    return Opacity(
      opacity: onPressed == null ? .45 : 1,
      child: DesktopPressable(
        onPressed: onPressed,
        radius: radius,
        label: semanticsLabel,
        builder: (context, press) {
          final lit = press.hovered && !press.pressed;
          final color = primary
              ? Color.lerp(c.accent, Colors.white, lit ? .1 : 0)
              : (press.hovered ? c.s3 : c.s2);
          return Container(
            height: size.height,
            padding: EdgeInsets.symmetric(horizontal: size.padding),
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(color: primary ? Colors.transparent : c.line2),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              spacing: 7,
              children: [
                if (icon != null) Icon(icon, size: 17, color: foreground),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: size.fontSize,
                      fontWeight: FontWeight.w600,
                      color: foreground,
                    ),
                  ),
                ),
                if (trailingIcon != null)
                  Icon(trailingIcon, size: 17, color: foreground),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Words to press, for something beside what a page or card is about.
class DesktopTextButton extends StatelessWidget {
  const new({
    required this.label,
    required this.onPressed,
    super.key,
    this.tooltip,
    this.icon,
  });

  final String label;
  final VoidCallback? onPressed;
  final String? tooltip;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    return DesktopPressable(
      onPressed: onPressed,
      radius: 5,
      tooltip: tooltip,
      builder: (context, press) => Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 3,
        children: [
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                color: press.hovered ? c.t1 : c.t2,
              ),
            ),
          ),
          if (icon != null)
            Icon(icon, size: 13, color: press.hovered ? c.t1 : c.t2),
        ],
      ),
    );
  }
}

/// A button with only an icon, for the toolbar and beside values.
class DesktopIconButton extends StatelessWidget {
  const new({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    super.key,
    this.selected,
  });

  static const double size = 32;

  final IconData icon;

  /// Also what a screen reader says.
  final String tooltip;
  final VoidCallback? onPressed;

  /// For a button that switches something on and off.
  final bool? selected;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final on = selected ?? false;
    return Opacity(
      opacity: onPressed == null ? .45 : 1,
      child: DesktopPressable(
        onPressed: onPressed,
        label: tooltip,
        tooltip: tooltip,
        selected: selected,
        builder: (context, press) => Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: on || press.hovered ? c.s3 : null,
            borderRadius: BorderRadius.circular(9),
          ),
          child: Icon(
            icon,
            size: 18,
            color: on ? c.accent : (press.hovered ? c.t1 : c.t2),
          ),
        ),
      ),
    );
  }
}
