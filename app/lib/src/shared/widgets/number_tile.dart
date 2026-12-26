import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

/// Small square tile holding a step number (failure checklists).
class NumberTile extends StatelessWidget {
  const new(this.number, {super.key});

  final int number;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    return Container(
      width: 32,
      height: 32,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: c.s3,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Text(
        NumberFormat.decimalPattern(Localizations.localeOf(context).toString())
            .format(number),
        style: GrFonts.monoStyle(context, size: 13, color: c.t1),
      ),
    );
  }
}
