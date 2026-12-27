import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/services.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_card.dart';
import 'package:grphoto/src/shared/widgets/desktop_pressable.dart';
import 'package:material_ui/material_ui.dart';

/// A menu of [values] with a check mark on [selected], opened by the control
/// the builder draws, such as a `DesktopChip` or `DesktopButton` with an
/// arrow. The arrow keys, Enter and Esc work in it.
class DesktopMenu<T> extends StatefulWidget {
  const new({
    required this.values,
    required this.selected,
    required this.labelOf,
    required this.onSelected,
    required this.builder,
    super.key,
  });

  final List<T> values;
  final T? selected;
  final String Function(T value) labelOf;

  /// Null leaves the control nothing to open.
  final ValueChanged<T>? onSelected;

  /// `open` shows the menu, or closes it; null while there is none to show.
  final Widget Function(BuildContext context, VoidCallback? open) builder;

  @override
  State<DesktopMenu<T>> createState() => _DesktopMenuState<T>();
}

class _DesktopMenuState<T> extends State<DesktopMenu<T>> {
  /// Of the label of the value chosen.
  final GlobalKey _chosen = GlobalKey();

  /// A menu too long to show whole opens on the value chosen. Only then: the
  /// value can change while the menu is open, and the user is pointing at
  /// another.
  void _onOpen() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (_chosen.currentContext case final chosen?) {
      Scrollable.ensureVisible(chosen, alignment: .5);
    }
  });

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final DesktopMenu(:values, :selected, :labelOf, :onSelected) = widget;
    // The keyboard starts there. A camera may have a value it does not list.
    final first = values.contains(selected) ? selected : values.firstOrNull;
    return MenuAnchor(
      alignmentOffset: const Offset(0, 4),
      style: _menuStyle(c),
      onOpen: _onOpen,
      menuChildren: [
        if (onSelected != null)
          for (final value in values)
            _MenuItem(
              key: ValueKey(value),
              child: MenuItemButton(
                autofocus: value == first,
                style: _itemStyle(c),
                leadingIcon: SizedBox.square(
                  dimension: 16,
                  child: value == selected
                      ? Icon(Icons.check_rounded, size: 16, color: c.accent)
                      : null,
                ),
                onPressed: () => onSelected(value),
                child: Semantics(
                  key: value == selected ? _chosen : null,
                  selected: value == selected,
                  child: Text(labelOf(value)),
                ),
              ),
            ),
      ],
      builder: (context, menu, _) => widget.builder(
        context,
        onSelected == null
            ? null
            : () => menu.isOpen ? menu.close() : menu.open(),
      ),
    );
  }
}

/// The key held that opened the menu leaves it open, and what is first in it
/// alone.
class _MenuItem extends StatelessWidget {
  const new({required this.child, super.key});

  final MenuItemButton child;

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onKeyEvent: ignoreHeldPress,
    child: child,
  );
}

/// Longer menus scroll.
const double _maxHeight = 360;

MenuStyle _menuStyle(GrColors c) => MenuStyle(
  backgroundColor: WidgetStatePropertyAll(c.s2),
  surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
  shadowColor: WidgetStatePropertyAll(c.shadow),
  elevation: const WidgetStatePropertyAll(12),
  maximumSize: const WidgetStatePropertyAll(Size(double.infinity, _maxHeight)),
  padding: const WidgetStatePropertyAll(EdgeInsets.all(5)),
  shape: WidgetStatePropertyAll(
    RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(GrRadii.sm),
      side: BorderSide(color: c.line2),
    ),
  ),
);

ButtonStyle _itemStyle(GrColors c, {Color? color}) => MenuItemButton.styleFrom(
  foregroundColor: color ?? c.t1,
  disabledForegroundColor: c.t3,
  minimumSize: const Size(140, 30),
  padding: const EdgeInsetsDirectional.fromSTEB(8, 0, 16, 0),
  visualDensity: VisualDensity.compact,
  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
  textStyle: const TextStyle(fontFamily: GrFonts.ui, fontSize: 13),
);

/// One thing a [DesktopActionMenu] does.
@immutable
final class DesktopMenuAction {
  const new({
    required this.label,
    required this.onSelected,
    this.key,
    this.detail,
    this.danger = false,
  });

  final String label;

  /// At the end of its line.
  final String? detail;

  /// Null disables it.
  final VoidCallback? onSelected;
  final Key? key;

  /// It deletes something.
  final bool danger;
}

/// Opens a [DesktopActionMenu], or closes it: under what its builder draws, or
/// with [at], a place in the window, at the pointer.
typedef DesktopMenuOpener = void Function({Offset? at});

/// A menu of [actions], the ones there are when it is shown. A control its
/// [builder] draws opens it, or with [onSecondaryClick] a right click, or a
/// click with Ctrl, anywhere on what that draws.
class DesktopActionMenu extends StatefulWidget {
  const new({
    required this.actions,
    required this.builder,
    super.key,
    this.onSecondaryClick = false,
    this.onShown,
  });

  final List<DesktopMenuAction> actions;
  final Widget Function(BuildContext context, DesktopMenuOpener open) builder;

  /// A control under the pointer still gets a click with Ctrl, which it has
  /// to leave alone.
  final bool onSecondaryClick;

  /// The menu opened, or closed.
  final ValueChanged<bool>? onShown;

  @override
  State<DesktopActionMenu> createState() => _DesktopActionMenuState();
}

class _DesktopActionMenuState extends State<DesktopActionMenu> {
  final _menu = MenuController();

  void _open({Offset? at}) {
    if (at != null) {
      final box = context.findRenderObject()! as RenderBox;
      _menu.open(position: box.globalToLocal(at));
    } else if (_menu.isOpen) {
      _menu.close();
    } else {
      _menu.open();
    }
  }

  void _onPointerDown(PointerDownEvent down) {
    if (down.buttons == kSecondaryButton ||
        HardwareKeyboard.instance.isControlPressed) {
      _open(at: down.position);
    }
  }

  @override
  Widget build(BuildContext context) {
    final child = widget.builder(context, _open);
    return Stack(
      fit: StackFit.passthrough,
      children: [
        if (widget.onSecondaryClick)
          Listener(onPointerDown: _onPointerDown, child: child)
        else
          child,
        // Over the child, not around it: a click on what an anchor is around
        // counts as one in the menu and leaves it open.
        Positioned.fill(child: IgnorePointer(child: _anchor(context))),
      ],
    );
  }

  Widget _anchor(BuildContext context) {
    final c = GrColors.of(context);
    final actions = widget.actions;
    final first = actions.indexWhere((a) => a.onSelected != null);
    return MenuAnchor(
      controller: _menu,
      alignmentOffset: const Offset(0, 4),
      // A click beside the menu only closes it.
      consumeOutsideTap: true,
      style: _menuStyle(c),
      onOpen: () => widget.onShown?.call(true),
      onClose: () => widget.onShown?.call(false),
      menuChildren: [
        for (final (i, action) in actions.indexed)
          _MenuItem(
            child: MenuItemButton(
              key: action.key,
              autofocus: i == first,
              style: _itemStyle(c, color: action.danger ? c.danger : null),
              onPressed: action.onSelected,
              trailingIcon: action.detail == null ? null : _detail(c, action),
              child: Padding(
                padding: const EdgeInsetsDirectional.only(start: 8),
                child: Text(action.label),
              ),
            ),
          ),
      ],
      child: const SizedBox.expand(),
    );
  }

  static Widget _detail(GrColors c, DesktopMenuAction action) => Padding(
    padding: const EdgeInsetsDirectional.only(start: 20),
    child: Text(
      action.detail!,
      style: TextStyle(
        fontSize: 12,
        color: action.onSelected == null ? c.t3 : c.t2,
      ),
    ),
  );
}

/// A setting as a row of a `DesktopCard`: its [title], the value chosen and
/// the menu of the others.
class DesktopOptionRow<T> extends StatelessWidget {
  const new({
    required this.title,
    required this.values,
    required this.selected,
    required this.labelOf,
    required this.onSelected,
    super.key,
  });

  final String title;
  final List<T> values;
  final T? selected;
  final String Function(T value) labelOf;
  final ValueChanged<T>? onSelected;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final selected = this.selected;
    return DesktopMenu<T>(
      values: values,
      selected: selected,
      labelOf: labelOf,
      onSelected: onSelected,
      builder: (context, open) => DesktopPressable(
        onPressed: open,
        radius: DesktopCard.radius,
        ringInside: true,
        builder: (context, press) => Container(
          height: 42,
          padding: const EdgeInsetsDirectional.fromSTEB(14, 0, 10, 0),
          color: press.hovered ? c.line : null,
          child: LayoutBuilder(
            builder: (context, box) => Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, color: c.t2),
                  ),
                ),
                const SizedBox(width: 8),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: box.maxWidth * .6),
                  child: Text(
                    selected == null ? '' : labelOf(selected),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: open == null ? c.t3 : c.t1,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                Icon(
                  Icons.expand_more_rounded,
                  size: 18,
                  color: open == null ? c.t3 : c.t2,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
