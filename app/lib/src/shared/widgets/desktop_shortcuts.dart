import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Keys that do something on the page that [child] is, whatever part of it
/// has the focus: Space, the arrows, Esc, Cmd-I.
///
/// They work only while the page is the one shown and nothing lies over it,
/// and never while the user types in a field or a menu is open. Space, Enter
/// and the arrows go to a button or slider that the user moved the focus to
/// instead. A key the menu bar has as well comes here first.
class DesktopShortcuts extends StatefulWidget {
  const new({required this.bindings, required this.child, super.key});

  final Map<ShortcutActivator, VoidCallback> bindings;
  final Widget child;

  @override
  State<DesktopShortcuts> createState() => _DesktopShortcutsState();
}

class _DesktopShortcutsState extends State<DesktopShortcuts> {
  @override
  void initState() {
    super.initState();
    // Before the focused widget: the app's own shortcuts would otherwise
    // take the arrows and Space.
    FocusManager.instance.addEarlyKeyEventHandler(_onKey);
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_onKey);
    super.dispose();
  }

  /// A page of the window that is not the chosen one, and a page under
  /// another, have their tickers off.
  bool get _inFront =>
      TickerMode.valuesOf(context).enabled &&
      (ModalRoute.of(context)?.isCurrent ?? true);

  KeyEventResult _onKey(KeyEvent event) {
    if (!_inFront) return KeyEventResult.ignored;
    for (final MapEntry(key: activator, value: run)
        in widget.bindings.entries) {
      if (!activator.accepts(event, HardwareKeyboard.instance)) continue;
      if (_focusedControlTakes(event.logicalKey)) continue;
      run();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  static final Set<LogicalKeyboardKey> _pressing = {
    LogicalKeyboardKey.space,
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
  };
  static final Set<LogicalKeyboardKey> _moving = {
    LogicalKeyboardKey.arrowLeft,
    LogicalKeyboardKey.arrowRight,
    LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.arrowDown,
  };

  static bool _focusedControlTakes(LogicalKeyboardKey key) {
    final focus = FocusManager.instance.primaryFocus;
    final focused = focus?.context;
    if (focused == null) return false;
    // Also with none of its items focused.
    if (MenuController.maybeOf(focused)?.isOpen ?? false) return true;
    if (focus is FocusScopeNode) return false;
    final typing = focused.findAncestorStateOfType<EditableTextState>() != null;
    if (typing) return true;
    if (_pressing.contains(key)) {
      return Actions.maybeFind<ActivateIntent>(focused) != null;
    }
    return _moving.contains(key) &&
        focused.findAncestorWidgetOfExactType<Slider>() != null;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
