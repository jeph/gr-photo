import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:material_ui/material_ui.dart';

/// Caps a row's trailing control or value so the row title keeps room at
/// large text sizes: values ellipsize, controls shrink.
class TrailingFit extends StatelessWidget {
  const new({required this.child, super.key, this.maxWidth = 130});

  /// A trailing value shown in the secondary text colour, ellipsized.
  static Widget value(BuildContext context, String text) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 130),
    child: Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: 13.5, color: GrColors.of(context).t2),
    ),
  );

  final Widget child;
  final double maxWidth;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(maxWidth: maxWidth),
    child: FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerRight,
      child: child,
    ),
  );
}
