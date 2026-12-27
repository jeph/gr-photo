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
