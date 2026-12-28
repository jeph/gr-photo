import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/library/domain/shot_selection.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_pressable.dart';
import 'package:material_ui/material_ui.dart';

/// Chooses the shot looked at, or leaves it out.
class DesktopPickButton extends StatelessWidget {
  const new({required this.selection}) : super(key: const Key('photo-pick'));

  final ShotSelection selection;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    final shot = selection.current;
    final picked = shot != null && selection.contains(shot);
    final label = picked
        ? l10n.libraryDesktopSelected
        : l10n.libraryDesktopSelect;
    return DesktopPressable(
      onPressed: shot == null ? null : () => selection.toggle(shot.key),
      radius: 16,
      label: label,
      selected: picked,
      builder: (context, press) => Container(
        height: 32,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: picked
              ? c.accentSoft
              : press.hovered
              ? c.s3
              : c.s2,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: picked ? c.accent : c.line2),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 7,
          children: [
            Icon(
              picked
                  ? Icons.check_circle_rounded
                  : Icons.radio_button_unchecked_rounded,
              size: 16,
              color: picked ? c.accent : c.t2,
            ),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            Text('S', style: GrFonts.monoStyle(context, color: c.t3)),
          ],
        ),
      ),
    );
  }
}
