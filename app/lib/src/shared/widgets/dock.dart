import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/pressable.dart';
import 'package:grphoto/src/shared/widgets/toast.dart';
import 'package:grphoto/src/shared/widgets/window_layout.dart';
import 'package:grphoto/src/shared/window/window_pose.dart';
import 'package:material_ui/material_ui.dart';

@immutable
final class DockItem<T> {
  const new(this.value, {required this.icon, required this.label, this.key});

  final T value;
  final IconData icon;
  final String label;

  final Key? key;
}

/// The floating capsule switching between pages. In a window with a
/// [VerticalBar] it stands upright in that, as the system's own tab bar
/// does there, and shows icons alone: the strip has no room for a name.
class Dock<T> extends StatelessWidget {
  const new({
    required this.items,
    required this.selected,
    required this.onSelect,
    super.key,
  });

  /// Across the capsule's length: its width when it stands upright.
  static const double height = 56;

  final List<DockItem<T>> items;
  final T selected;
  final ValueChanged<T> onSelect;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final upright = VerticalBar.of(context) != null;
    return Container(
      height: upright ? null : height,
      width: upright ? height : null,
      padding: const EdgeInsets.all(6),
      decoration: c.floating(radius: height / 2),
      // Floats over the pages' Scaffolds, so the labels' text style needs a
      // Material of its own.
      child: Material(
        type: MaterialType.transparency,
        child: Flex(
          direction: upright ? Axis.vertical : Axis.horizontal,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final item in items)
              // The named button gives up room for the others' icons; the
              // rest keep theirs (flex 0). Each is Flexible whether chosen
              // or not, so a button keeps its animation when it is.
              Flexible(
                flex: !upright && item.value == selected ? 1 : 0,
                child: _DockButton(
                  key: item.key,
                  icon: item.icon,
                  label: item.label,
                  selected: item.value == selected,
                  named: !upright,
                  onTap: () => onSelect(item.value),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// [child] with [dock] floating at the bottom. The pages keep their content
/// above the dock, and toasts float above it. In a window with a
/// [VerticalBar] the dock stands at the foot of that instead, and the pages
/// reach the bottom of the window. [child] keeps its place in the tree
/// with or without a [dock], so the pages keep their state.
class DockLayout extends StatelessWidget {
  const new({required this.dock, required this.child, super.key});

  final Widget? dock;
  final Widget child;

  /// Under a dock that stands in the [VerticalBar], which the system's
  /// home indicator stays clear of \[design\].
  static const _uprightBottom = 16.0;

  @override
  Widget build(BuildContext context) {
    final dock = this.dock;
    final media = MediaQuery.of(context);
    final bar = VerticalBar.of(context);
    const reserved = Dock.height + 8;
    return Stack(
      children: [
        MediaQuery(
          data: dock == null || bar != null
              ? media
              : media.copyWith(
                  padding: media.padding.copyWith(
                    bottom: media.padding.bottom + reserved,
                  ),
                ),
          child: child,
        ),
        if (dock != null && bar == null)
          Positioned(
            left: 0,
            right: 0,
            bottom: media.padding.bottom + 12,
            child: Center(child: ToastFloor(child: dock)),
          ),
        // Beside the pages, so toasts keep to the bottom of the window.
        if (dock != null && bar != null)
          Positioned(
            left: bar.side == BarSide.left ? 0 : null,
            right: bar.side == BarSide.right ? 0 : null,
            width: bar.width,
            bottom: _uprightBottom,
            child: Center(child: dock),
          ),
      ],
    );
  }
}

class _DockButton extends StatelessWidget {
  const new({
    required this.icon,
    required this.label,
    required this.selected,
    required this.named,
    required this.onTap,
    super.key,
  });

  final IconData icon;
  final String label;
  final bool selected;

  final bool named;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final color = selected ? c.invFg : c.t2;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      child: Pressable(
        onTap: onTap,
        shape: const StadiumBorder(),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
          height: 44,
          padding: named
              ? EdgeInsets.fromLTRB(
                  selected ? 15 : 16,
                  0,
                  selected ? 18 : 16,
                  0,
                )
              : EdgeInsets.zero,
          decoration: BoxDecoration(
            color: selected ? c.invBg : Colors.transparent,
            borderRadius: BorderRadius.circular(22),
          ),
          child: Row(
            // Standing upright, the button is as wide as the dock.
            mainAxisSize: named ? MainAxisSize.min : MainAxisSize.max,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 20, color: color),
              Flexible(
                child: AnimatedSize(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOut,
                  child: selected && named
                      ? Padding(
                          padding: const EdgeInsets.only(left: 8),
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: color,
                            ),
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
