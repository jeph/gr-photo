import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/shared/widgets/desktop_button.dart';
import 'package:material_ui/material_ui.dart';

/// Tells the window's sidebar and pages how the sidebar is shown.
class DesktopSidebarMode extends InheritedWidget {
  const new({
    required this.rail,
    required this.onToggle,
    required super.child,
    super.key,
  });

  /// Only icons: the user collapsed the sidebar, or the window is too narrow
  /// for more (`isNarrowDesktop`).
  final bool rail;

  /// Collapses or expands it; null where the window has no room for that.
  final VoidCallback? onToggle;

  /// What the sidebar takes of the window's width.
  double get width => rail ? 78 : 224;

  static DesktopSidebarMode of(BuildContext context) => maybeOf(context)!;

  /// Null outside the window's pages, such as over them.
  static DesktopSidebarMode? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType();

  @override
  bool updateShouldNotify(DesktopSidebarMode old) =>
      rail != old.rail || (onToggle == null) != (old.onToggle == null);
}

/// Collapses or expands the sidebar. It is on every page's toolbar, which runs
/// over the sidebar, so it stays where it is when that changes.
class DesktopSidebarButton extends StatelessWidget {
  const new({required this.mode, super.key});

  final DesktopSidebarMode mode;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Transform.flip(
      // The icon has its bar at the right.
      flipX: Directionality.of(context) == TextDirection.ltr,
      child: DesktopIconButton(
        key: const Key('sidebar-toggle'),
        icon: Icons.view_sidebar_outlined,
        tooltip: mode.rail ? l10n.sidebarExpand : l10n.sidebarCollapse,
        onPressed: mode.onToggle,
      ),
    );
  }
}
