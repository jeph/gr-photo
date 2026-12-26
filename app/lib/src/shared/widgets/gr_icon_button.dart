import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:material_ui/material_ui.dart';

/// Round button of the mock top bars (`.iconbtn`), 36 px unless [size]
/// says otherwise.
class GrIconButton extends StatelessWidget {
  const new({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    super.key,
    this.size = 36,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    return Tooltip(
      message: tooltip,
      child: Material(
        color: c.s2,
        shape: CircleBorder(side: BorderSide(color: c.line)),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onPressed,
          child: SizedBox(
            width: size,
            height: size,
            child: Icon(icon, size: 18, color: c.t1),
          ),
        ),
      ),
    );
  }
}
