import 'dart:math' as math;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_sidebar_mode.dart';
import 'package:grphoto/src/shared/widgets/window_drag_area.dart';
import 'package:material_ui/material_ui.dart';

/// Whether the desktop window is too narrow for everything: the sidebar is
/// always a rail of icons, side panels are narrower, and a page's toolbar puts
/// its filters in a menu. Every window is at least 960 x 640.
bool isNarrowDesktop(BuildContext context) =>
    MediaQuery.sizeOf(context).width <= 1040;

/// A page of the desktop window: a toolbar as wide as the window, [body] under
/// it, and beside that an optional [sidePanel] ([DesktopSidePanel]). It leaves
/// the room under the toolbar's start to the sidebar ([DesktopSidebarMode]).
class DesktopScaffold extends StatelessWidget {
  const new({
    required this.title,
    required this.body,
    super.key,
    this.leading,
    this.tools = const [],
    this.middle,
    this.actions = const [],
    this.banner,
    this.footer,
    this.sidePanel,
    this.sidePanelSizing,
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

  /// Between the toolbar and everything else, for what holds for the whole
  /// page.
  final Widget? banner;

  /// Under everything else, as wide as the page.
  final Widget? footer;

  final Widget body;
  final Widget? sidePanel;

  /// Lets the user drag the line beside [sidePanel]; null keeps its width.
  final DesktopPanelSizing? sidePanelSizing;

  /// The least that is left of [body] beside a panel dragged wide: two small
  /// thumbnails side by side \[design\].
  static const double _minBodyWidth = 270;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final sidebar = DesktopSidebarMode.maybeOf(context);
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
            child: DesktopTitleBar(child: _toolbar(sidebar)),
          ),
          Expanded(
            child: Padding(
              padding: EdgeInsetsDirectional.only(start: sidebar?.width ?? 0),
              child: _page(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _page() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      AnimatedSize(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
        alignment: Alignment.topCenter,
        child: banner ?? const SizedBox(width: double.infinity),
      ),
      Expanded(
        child: LayoutBuilder(
          builder: (context, box) => _content(context, box.maxWidth),
        ),
      ),
      AnimatedSize(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
        alignment: Alignment.topCenter,
        child: footer ?? const SizedBox(width: double.infinity),
      ),
    ],
  );

  /// The body stays at one place in the tree with and without a panel, or it
  /// would lose its state, such as how far it is scrolled, with each change.
  Widget _content(BuildContext context, double room) {
    final panel = sidePanel;
    final sizing = panel == null ? null : sidePanelSizing;
    const narrowest = DesktopSidePanel.narrowWidth;
    final widest = math.max(narrowest, room - _minBodyWidth);
    final width = (sizing?.width ?? DesktopSidePanel.widthIn(context)).clamp(
      narrowest,
      widest,
    );
    return Stack(
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: body),
            if (panel != null)
              SizedBox(width: sizing == null ? null : width, child: panel),
          ],
        ),
        if (sizing != null)
          PositionedDirectional(
            top: 0,
            bottom: 0,
            end: width - _ResizeHandle.width / 2,
            child: _ResizeHandle(
              panelWidth: width,
              onResize: (to) => sizing.onResize(to.clamp(narrowest, widest)),
              onResizeEnd: sizing.onResizeEnd,
            ),
          ),
      ],
    );
  }

  Widget _toolbar(DesktopSidebarMode? sidebar) => Row(
    children: [
      if (sidebar != null && sidebar.onToggle != null)
        DesktopSidebarButton(mode: sidebar),
      const SizedBox(width: 10),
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
  );
}

/// How wide a page's side panel is, and what to do when the user drags it.
@immutable
final class DesktopPanelSizing {
  const new({
    required this.width,
    required this.onResize,
    required this.onResizeEnd,
  });

  /// Null until the user has chosen one. The page may have less room.
  final double? width;

  /// With each movement, the width there is room for.
  final ValueChanged<double> onResize;
  final VoidCallback onResizeEnd;
}

/// The line between a page and its side panel, to drag. It reaches a little
/// over both, to be easy to catch.
class _ResizeHandle extends StatefulWidget {
  const new({
    required this.panelWidth,
    required this.onResize,
    required this.onResizeEnd,
  });

  static const double width = 9;

  final double panelWidth;
  final ValueChanged<double> onResize;
  final VoidCallback onResizeEnd;

  @override
  State<_ResizeHandle> createState() => _ResizeHandleState();
}

class _ResizeHandleState extends State<_ResizeHandle> {
  bool _hovered = false;

  /// Where a drag under way began: the pointer, and the panel's width.
  ({double x, double width})? _from;

  void _start(DragStartDetails details) => setState(
    () => _from = (x: details.globalPosition.dx, width: widget.panelWidth),
  );

  /// From where the drag began, so that past a limit the line waits for the
  /// pointer to come back to it.
  void _update(DragUpdateDetails details) {
    final from = _from;
    if (from == null) return;
    final moved = details.globalPosition.dx - from.x;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    widget.onResize(from.width + (rtl ? moved : -moved));
  }

  void _end() {
    setState(() => _from = null);
    widget.onResizeEnd();
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: SystemMouseCursors.resizeColumn,
    onEnter: (_) => setState(() => _hovered = true),
    onExit: (_) => setState(() => _hovered = false),
    child: GestureDetector(
      key: const Key('desktop-panel-resize'),
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      dragStartBehavior: DragStartBehavior.down,
      onHorizontalDragStart: _start,
      onHorizontalDragUpdate: _update,
      onHorizontalDragEnd: (_) => _end(),
      onHorizontalDragCancel: _end,
      child: SizedBox(
        width: _ResizeHandle.width,
        child: _hovered || _from != null
            ? Center(
                child: SizedBox(
                  width: 3,
                  height: double.infinity,
                  child: ColoredBox(color: GrColors.of(context).accent),
                ),
              )
            : null,
      ),
    ),
  );
}

/// Details or controls beside a page: a column that scrolls, with an
/// optional [footer] that stays at the bottom.
class DesktopSidePanel extends StatelessWidget {
  const new({required this.children, super.key, this.footer, this.gap = 14});

  /// The least a panel's content has room in; also the width of one in a
  /// narrow window ([isNarrowDesktop]).
  static const double narrowWidth = 264;

  /// How wide a panel is that the user has not resized.
  static double widthIn(BuildContext context) =>
      isNarrowDesktop(context) ? narrowWidth : 296;

  final List<Widget> children;
  final Widget? footer;

  /// Between two of [children].
  final double gap;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    return Container(
      width: widthIn(context),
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
