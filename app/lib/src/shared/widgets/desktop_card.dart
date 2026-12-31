import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_pressable.dart';
import 'package:material_ui/material_ui.dart';

/// Rows with hairlines between them, under an optional [label].
class DesktopCard extends StatelessWidget {
  const new({required this.children, super.key, this.label, this.color});

  static const double radius = GrRadii.md;

  final List<Widget> children;
  final String? label;

  /// Defaults to the first raised surface (`s1`); a card on a sheet, which
  /// is that itself, takes `s2`.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final card = Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: color ?? c.s1,
        borderRadius: BorderRadius.circular(radius),
      ),
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: c.line),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, child) in children.indexed) ...[
            if (i > 0) const Divider(),
            child,
          ],
        ],
      ),
    );
    final label = this.label;
    if (label == null) return card;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [DesktopLabel(label), card],
    );
  }
}

/// The small heading above a [DesktopCard] or a group of controls.
class DesktopLabel extends StatelessWidget {
  const new(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(2, 0, 2, 7),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: GrColors.of(context).t2,
        ),
      ),
    ),
  );
}

/// One row of a [DesktopCard]: what it is about, and at its end what can be
/// done ([trailing]). With [onPressed] the whole row is the control.
class DesktopRow extends StatelessWidget {
  const new({
    required this.title,
    super.key,
    this.icon,
    this.leading,
    this.badge,
    this.subtitle,
    this.trailing = const [],
    this.onPressed,
  });

  final String title;

  /// After [title], and under it where there is no room.
  final Widget? badge;
  final IconData? icon;

  /// In place of [icon], such as a camera's drawing.
  final Widget? leading;
  final String? subtitle;
  final List<Widget> trailing;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final leading =
        this.leading ??
        (icon == null ? null : Icon(icon, size: 19, color: c.t2));
    final row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 50),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: Row(
          spacing: 12,
          children: [
            ?leading,
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 3,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: c.t1,
                        ),
                      ),
                      ?badge,
                    ],
                  ),
                  if (subtitle case final subtitle?)
                    Text(subtitle, style: TextStyle(fontSize: 12, color: c.t2)),
                ],
              ),
            ),
            ...trailing,
          ],
        ),
      ),
    );
    final onPressed = this.onPressed;
    if (onPressed == null) return row;
    return DesktopPressable(
      onPressed: onPressed,
      radius: DesktopCard.radius,
      ringInside: true,
      builder: (context, press) => ColoredBox(
        color: press.hovered ? c.line : Colors.transparent,
        child: row,
      ),
    );
  }
}
