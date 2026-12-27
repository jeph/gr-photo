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

/// How a page pushed over the whole desktop window comes in: it fades, and
/// keeps clear of the title bar, by which the window can still be moved.
class DesktopPageTransitionsBuilder extends PageTransitionsBuilder {
  const new();

  @override
  Duration get transitionDuration => const Duration(milliseconds: 160);

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    // The window's own pages have their toolbar there.
    if (route.isFirst) return child;
    return FadeTransition(
      opacity: animation,
      child: _UnderTitleBar(child: child),
    );
  }
}

class _UnderTitleBar extends StatelessWidget {
  const new({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return Stack(
      children: [
        MediaQuery(
          data: media.copyWith(
            padding: media.padding.copyWith(top: WindowDragArea.titleBarHeight),
          ),
          child: child,
        ),
        const Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: WindowDragArea.titleBarHeight,
          child: WindowDragArea(),
        ),
      ],
    );
  }
}
