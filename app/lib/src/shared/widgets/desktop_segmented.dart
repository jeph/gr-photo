import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_pressable.dart';
import 'package:material_ui/material_ui.dart';

/// One choice of a [DesktopSegmented]. With an [icon] and not [named], the
/// label is its tooltip.
@immutable
final class DesktopSegment<T> {
  const new(this.value, {required this.label, this.icon, this.named = true})
    : assert(named || icon != null, 'A segment shows its icon or its label');

  final T value;
  final String label;
  final IconData? icon;
  final bool named;
}

/// A few choices side by side, one of them chosen. With [fill] it takes the
/// width it is given and shares it equally.
class DesktopSegmented<T> extends StatelessWidget {
  const new({
    required this.segments,
    required this.selected,
    required this.onSelect,
    super.key,
    this.fill = false,
  });

  final List<DesktopSegment<T>> segments;
  final T? selected;

  /// Null disables it.
  final ValueChanged<T>? onSelect;
  final bool fill;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    return Opacity(
      opacity: onSelect == null ? .45 : 1,
      child: Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: c.s2,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: c.line),
        ),
        child: Row(
          mainAxisSize: fill ? MainAxisSize.max : MainAxisSize.min,
          children: [
            for (final segment in segments)
              if (fill)
                Expanded(child: _segment(c, segment))
              else
                _segment(c, segment),
          ],
        ),
      ),
    );
  }

  Widget _segment(GrColors c, DesktopSegment<T> segment) => _Segment(
    key: ValueKey(segment.value),
    segment: segment,
    selected: segment.value == selected,
    padding: fill
        ? 4
        : segment.named
        ? 13
        : 8,
    onPressed: switch (onSelect) {
      null => null,
      final onSelect => () => onSelect(segment.value),
    },
  );
}

class _Segment extends StatelessWidget {
  const new({
    required this.segment,
    required this.selected,
    required this.padding,
    required this.onPressed,
    super.key,
  });

  final DesktopSegment<Object?> segment;
  final bool selected;
  final double padding;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final raised = selected && c.brightness == Brightness.light;
    return DesktopPressable(
      onPressed: onPressed,
      selected: selected,
      label: segment.label,
      tooltip: segment.named ? null : segment.label,
      builder: (context, press) {
        final color = selected || press.hovered ? c.t1 : c.t2;
        return Container(
          height: 26,
          padding: EdgeInsets.symmetric(horizontal: padding),
          decoration: BoxDecoration(
            color: raised ? c.bg : (selected ? c.s4 : null),
            borderRadius: BorderRadius.circular(9),
            boxShadow: [
              if (raised)
                const BoxShadow(
                  color: Color(0x33000000),
                  blurRadius: 3,
                  offset: Offset(0, 1),
                ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: 6,
            children: [
              if (segment.icon != null)
                Icon(segment.icon, size: 15, color: color),
              if (segment.named)
                Flexible(
                  child: Text(
                    segment.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: color,
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
