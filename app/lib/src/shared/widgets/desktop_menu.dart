import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_pressable.dart';
import 'package:material_ui/material_ui.dart';

/// A menu of [values] with a check mark on [selected], opened by the control
/// the builder draws, such as a `DesktopChip` or `DesktopButton` with an
/// arrow. The arrow keys, Enter and Esc work in it.
class DesktopMenu<T> extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final onSelected = this.onSelected;
    return MenuAnchor(
      alignmentOffset: const Offset(0, 4),
      style: _menuStyle(c),
      menuChildren: [
        if (onSelected != null)
          for (final value in values)
            MenuItemButton(
              key: ValueKey(value),
              autofocus: value == (selected ?? values.first),
              style: _itemStyle(c),
              leadingIcon: SizedBox.square(
                dimension: 16,
                child: value == selected
                    ? Icon(Icons.check_rounded, size: 16, color: c.accent)
                    : null,
              ),
              onPressed: () => onSelected(value),
              child: Semantics(
                selected: value == selected,
                child: Text(labelOf(value)),
              ),
            ),
      ],
      builder: (context, menu, _) => builder(
        context,
        onSelected == null
            ? null
            : () => menu.isOpen ? menu.close() : menu.open(),
      ),
    );
  }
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

ButtonStyle _itemStyle(GrColors c) => MenuItemButton.styleFrom(
  foregroundColor: c.t1,
  minimumSize: const Size(140, 30),
  padding: const EdgeInsetsDirectional.fromSTEB(8, 0, 16, 0),
  visualDensity: VisualDensity.compact,
  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
  textStyle: const TextStyle(fontFamily: GrFonts.ui, fontSize: 13),
);

/// What a right click on something offers.
typedef DesktopMenuCommand = ({String label, VoidCallback run});

/// The menu of a right click, or a click with Ctrl, over what the builder
/// draws. It opens at the pointer with the [commands] there are when it is
/// shown; without any it stays closed.
class DesktopContextMenu extends StatelessWidget {
  const new({required this.commands, required this.builder, super.key});

  final List<DesktopMenuCommand> commands;

  /// `open` takes the pointer's place in the window.
  final Widget Function(BuildContext context, ValueChanged<Offset> open)
  builder;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    return MenuAnchor(
      style: _menuStyle(c),
      menuChildren: [
        for (final (i, command) in commands.indexed)
          MenuItemButton(
            autofocus: i == 0,
            style: _itemStyle(c),
            onPressed: command.run,
            child: Text(command.label),
          ),
      ],
      builder: (context, menu, _) => builder(context, (at) {
        final box = context.findRenderObject()! as RenderBox;
        menu.open(position: box.globalToLocal(at));
      }),
    );
  }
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
        builder: (context, press) => Container(
          height: 42,
          padding: const EdgeInsetsDirectional.fromSTEB(14, 0, 10, 0),
          color: press.hovered ? c.line : null,
          child: Row(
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
              Flexible(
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
    );
  }
}
