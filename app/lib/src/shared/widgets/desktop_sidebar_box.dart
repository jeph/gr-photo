import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_sidebar_mode.dart';
import 'package:material_ui/material_ui.dart';

/// Something the foot of the desktop sidebar says while it goes on, such as a
/// download. [child] has the width of an icon where the sidebar is a rail
/// ([DesktopSidebarMode.rail]).
class DesktopSidebarBox extends StatelessWidget {
  const new({required this.child, super.key, this.hovered = false});

  static const double radius = 12;

  final Widget child;
  final bool hovered;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final color = c.brightness == Brightness.light ? c.bg : c.s2;
    return Container(
      padding: DesktopSidebarMode.of(context).rail
          ? const EdgeInsets.symmetric(horizontal: 8, vertical: 10)
          : const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: hovered ? c.s3 : color,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: c.line),
      ),
      child: DefaultTextStyle.merge(
        style: const TextStyle(fontSize: 12, height: 1.4),
        child: child,
      ),
    );
  }
}
