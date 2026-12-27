import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_pressable.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

/// A filter in the toolbar, with how many things it leaves. With
/// [opensMenu] it stands for the row of filters in a window too narrow for
/// them (`isNarrowDesktop`), and carries an arrow.
class DesktopChip extends StatelessWidget {
  const new({
    required this.label,
    required this.onPressed,
    super.key,
    this.selected = false,
    this.count,
    this.opensMenu = false,
  });

  static const double _height = 28;

  final String label;
  final VoidCallback? onPressed;
  final bool selected;
  final int? count;
  final bool opensMenu;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final color = selected ? c.invFg : c.t2;
    final locale = Localizations.localeOf(context).toString();
    return DesktopPressable(
      onPressed: onPressed,
      radius: _height / 2,
      selected: opensMenu ? null : selected,
      builder: (context, press) => Container(
        height: _height,
        padding: const EdgeInsets.symmetric(horizontal: 11),
        decoration: BoxDecoration(
          color: selected ? c.invBg : (press.hovered ? c.s3 : c.s2),
          borderRadius: BorderRadius.circular(_height / 2),
          border: Border.all(color: selected ? Colors.transparent : c.line),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 5,
          children: [
            Text(
              label,
              maxLines: 1,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
                color: color,
              ),
            ),
            if (count != null)
              Text(
                NumberFormat.decimalPattern(locale).format(count),
                style: TextStyle(
                  fontSize: 11,
                  color: selected ? c.invFg2 : c.t3,
                ),
              ),
            if (opensMenu)
              Icon(Icons.expand_more_rounded, size: 16, color: color),
          ],
        ),
      ),
    );
  }
}
