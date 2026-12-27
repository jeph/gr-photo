import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_card.dart';
import 'package:grphoto/src/shared/widgets/desktop_pressable.dart';
import 'package:material_ui/material_ui.dart';

/// Turns something on and off.
class DesktopSwitch extends StatelessWidget {
  const new({
    required this.value,
    required this.onChanged,
    required this.label,
    super.key,
  });

  static const double _height = 22;
  static const _duration = Duration(milliseconds: 150);

  final bool value;

  /// Null disables it.
  final ValueChanged<bool>? onChanged;

  /// What a screen reader calls it.
  final String label;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final onChanged = this.onChanged;
    return Opacity(
      opacity: onChanged == null ? .45 : 1,
      child: DesktopPressable(
        onPressed: onChanged == null ? null : () => onChanged(!value),
        radius: _height / 2,
        label: label,
        toggled: value,
        builder: (context, press) => AnimatedContainer(
          duration: _duration,
          width: 38,
          height: _height,
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            color: value ? c.accent : c.s4,
            borderRadius: BorderRadius.circular(_height / 2),
          ),
          child: AnimatedAlign(
            duration: _duration,
            alignment: value
                ? AlignmentDirectional.centerEnd
                : AlignmentDirectional.centerStart,
            child: AspectRatio(
              aspectRatio: 1,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: value ? c.switchThumb : Colors.white,
                  boxShadow: [
                    if (press.hovered)
                      BoxShadow(
                        color: c.shadow,
                        blurRadius: 4,
                        offset: const Offset(0, 1),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A setting as a row of a [DesktopCard], with its switch.
class DesktopSwitchRow extends StatelessWidget {
  const new({
    required this.icon,
    required this.title,
    required this.value,
    required this.onChanged,
    super.key,
    this.subtitle,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final bool value;

  /// Null disables the switch.
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => DesktopRow(
    icon: icon,
    title: title,
    subtitle: subtitle,
    trailing: [DesktopSwitch(value: value, onChanged: onChanged, label: title)],
  );
}
