import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/looks/domain/saved_look.dart';
import 'package:grphoto/src/looks/presentation/look_spec.dart';
import 'package:grphoto/src/shared/widgets/group.dart';
import 'package:material_ui/material_ui.dart';

enum LooksFilter {
  all,
  mono,
  colour;

  /// A look whose base image is not known is neither mono nor colour.
  bool shows(SavedLook saved) {
    if (this == all) return true;
    final base = saved.look?.base;
    return base != null && isMonoBase(base) == (this == mono);
  }
}

/// A chip for each [LooksFilter], the first with how many [looks] there are.
class LooksFilterChips extends StatelessWidget {
  const new({
    required this.looks,
    required this.selected,
    required this.onSelect,
    super.key,
  });

  final List<SavedLook> looks;
  final LooksFilter selected;
  final ValueChanged<LooksFilter> onSelect;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 8,
      children: [
        for (final filter in LooksFilter.values)
          GrChip(
            key: ValueKey('looks-chip:${filter.name}'),
            label: switch (filter) {
              LooksFilter.all => l10n.looksFilterAll,
              LooksFilter.mono => l10n.looksFilterMono,
              LooksFilter.colour => l10n.looksFilterColour,
            },
            count: filter == LooksFilter.all ? looks.length : null,
            selected: filter == selected,
            onTap: () => onSelect(filter),
          ),
      ],
    );
  }
}
