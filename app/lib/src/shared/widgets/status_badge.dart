import 'package:material_ui/material_ui.dart';

/// Tinted round badge with an icon (success check, failure cross).
class StatusBadge extends StatelessWidget {
  const new({
    required this.icon,
    required this.color,
    super.key,
    this.size = 84,
  });

  final IconData icon;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: color.withValues(alpha: .17),
    ),
    child: Icon(icon, size: size * .42, color: color),
  );
}
