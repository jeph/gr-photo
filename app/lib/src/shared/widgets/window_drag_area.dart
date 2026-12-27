import 'dart:async';

import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/window/desktop_window.dart';
import 'package:material_ui/material_ui.dart';

/// A part of the desktop window that stands for its title bar: dragging it
/// moves the window, and a double click does what the system does with a
/// title bar. What [child] does with the pointer itself, such as a button,
/// goes before that.
class WindowDragArea extends StatelessWidget {
  const new({super.key, this.child});

  /// The height of a page's toolbar, which the runner centres the window
  /// buttons in (`MainFlutterWindow.titleBarHeight`).
  static const double titleBarHeight = 52;

  /// From the window's left edge, what the window buttons take of it with
  /// the gap after them. They are there unless
  /// [DesktopWindow.fullScreen].
  static const double windowButtonsWidth = 84;

  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final window = Provided.of<DesktopWindow>(context);
    void perform(WindowAction action) => unawaited(window.perform(action));
    return Stack(
      fit: StackFit.passthrough,
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onPanStart: (_) => perform(WindowAction.drag),
            onDoubleTap: () => perform(WindowAction.titleBarDoubleClick),
          ),
        ),
        ?child,
      ],
    );
  }
}

/// The title bar of a page that covers the whole window: [child] beside the
/// window's buttons, which are on the left in every language.
class DesktopTitleBar extends StatelessWidget {
  const new({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: Provided.of<DesktopWindow>(context).fullScreen,
    builder: (context, full, child) => SizedBox(
      height: WindowDragArea.titleBarHeight,
      child: WindowDragArea(
        child: Padding(
          padding: EdgeInsets.only(
            left: full ? 14 : WindowDragArea.windowButtonsWidth,
            right: 14,
          ),
          child: child,
        ),
      ),
    ),
    child: child,
  );
}
