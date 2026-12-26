import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:grphoto/src/connection/domain/idle_disconnect.dart';

/// Reports touches, scrolls and key presses under [child] to [idle].
class IdleInput extends StatefulWidget {
  const new({required this.idle, required this.child, super.key});

  final IdleDisconnect idle;
  final Widget child;

  @override
  State<IdleInput> createState() => _IdleInputState();
}

class _IdleInputState extends State<IdleInput> {
  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  bool _onKey(KeyEvent event) {
    widget.idle.touch();
    return false;
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerDown: (_) => widget.idle.touch(),
    onPointerSignal: (_) => widget.idle.touch(),
    onPointerPanZoomStart: (_) => widget.idle.touch(),
    child: widget.child,
  );
}

/// Counts every route change as use.
final class IdleNavigatorObserver extends NavigatorObserver {
  new(this._idle);

  final IdleDisconnect _idle;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _idle.touch();

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _idle.touch();

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) =>
      _idle.touch();

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _idle.touch();
}
