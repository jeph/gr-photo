import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/window_drag_area.dart';
import 'package:material_ui/material_ui.dart';

/// Whether the desktop window is too narrow for everything: the sidebar is a
/// rail of icons, side panels are narrower, and a page's toolbar puts its
/// filters in a menu. Every window is at least 960 x 640.
bool isNarrowDesktop(BuildContext context) =>
    MediaQuery.sizeOf(context).width <= 1040;

/// A page of the desktop window: a toolbar, [body] under it, and beside that
/// an optional [sidePanel] ([DesktopSidePanel]).
class DesktopScaffold extends StatelessWidget {
  const new({
    required this.title,
    required this.body,
    super.key,
    this.leading,
    this.tools = const [],
    this.middle,
    this.actions = const [],
    this.sidePanel,
  });

  final String title;

  /// Before the title, such as Back on a page opened from another.
  final Widget? leading;

  /// After the title, such as filters. They scroll sideways where the
  /// toolbar is too short for them.
  final List<Widget> tools;

  /// In the middle between the title and [actions].
  final Widget? middle;

  /// At the end of the toolbar, the main one last.
  final List<Widget> actions;

  final Widget body;
  final Widget? sidePanel;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final sidePanel = this.sidePanel;
    return Material(
      color: c.bg,
      textStyle: TextStyle(
        fontFamily: GrFonts.ui,
        fontSize: 13,
        height: 1.4,
        color: c.t1,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: c.line)),
            ),
            child: SizedBox(
              height: WindowDragArea.titleBarHeight,
              child: WindowDragArea(child: _toolbar()),
            ),
          ),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: body),
                ?sidePanel,
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _toolbar() => Padding(
    padding: const EdgeInsetsDirectional.fromSTEB(18, 0, 14, 0),
    child: Row(
      children: [
        if (leading case final leading?) ...[leading, const SizedBox(width: 8)],
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 280),
          child: IgnorePointer(
            child: Semantics(
              header: true,
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -.2,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: tools.isEmpty
              ? const SizedBox.shrink()
              : Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(spacing: 6, children: tools),
                  ),
                ),
        ),
        if (middle case final middle?) ...[
          middle,
          const Expanded(child: SizedBox.shrink()),
        ],
        for (final action in actions) ...[const SizedBox(width: 8), action],
      ],
    ),
  );
}

/// Details or controls beside a page: a column that scrolls, with an
/// optional [footer] that stays at the bottom.
class DesktopSidePanel extends StatelessWidget {
  const new({required this.children, super.key, this.footer, this.gap = 14});

  final List<Widget> children;
  final Widget? footer;

  /// Between two of [children].
  final double gap;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    return Container(
      width: isNarrowDesktop(context) ? 264 : 296,
      decoration: BoxDecoration(
        border: BorderDirectional(start: BorderSide(color: c.line)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: gap,
                children: children,
              ),
            ),
          ),
          if (footer case final footer?)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              child: footer,
            ),
        ],
      ),
    );
  }
}
