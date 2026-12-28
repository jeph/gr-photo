import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:material_ui/material_ui.dart';

/// Round the shot looked at, within its edge.
class ActiveShotRing extends StatelessWidget {
  const new({required this.radius, super.key, this.width = 3});

  final BorderRadius radius;
  final double width;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    return DecoratedBox(
      // Between the ring and a photo of its colour.
      decoration: BoxDecoration(
        borderRadius: radius,
        border: Border.all(color: c.bg, width: width + 1.5),
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: radius,
          border: Border.all(color: c.t1, width: width),
        ),
      ),
    );
  }
}

/// Over a shot that is chosen, light enough to judge the photo by
/// \[design\].
class SelectedShotTint extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) =>
      ColoredBox(color: GrColors.of(context).accent.withValues(alpha: .16));
}

/// In the corner of a photo, where a click enlarges it.
class EnlargeMark extends StatelessWidget {
  const new({super.key, this.size = 28, this.hovered = false});

  final double size;
  final bool hovered;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(7),
      color: hovered ? const Color(0xE6333333) : const Color(0x99000000),
    ),
    child: const Icon(
      Icons.open_in_full_rounded,
      size: 15,
      color: Colors.white,
    ),
  );
}
