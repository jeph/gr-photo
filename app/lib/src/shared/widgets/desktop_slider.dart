import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:material_ui/material_ui.dart';

/// A thin slider. With an [origin] the track is coloured from there to the
/// value, as for a setting that goes both ways from 0; without one it has no
/// colour, as for a size.
class DesktopSlider extends StatelessWidget {
  const new({
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    required this.label,
    super.key,
    this.divisions,
    this.origin,
    this.onChangeEnd,
    this.valueLabel,
  });

  final double value;
  final double min;
  final double max;
  final int? divisions;
  final double? origin;

  /// What a screen reader calls it.
  final String label;

  /// How a screen reader says a value; a percentage of the range without it.
  final String Function(double value)? valueLabel;

  /// Null disables it.
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeEnd;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final origin = this.origin;
    return Semantics(
      label: label,
      child: SliderTheme(
        data: SliderThemeData(
          trackHeight: 4,
          padding: const EdgeInsets.symmetric(horizontal: 7),
          activeTrackColor: c.accent,
          inactiveTrackColor: c.s4,
          disabledActiveTrackColor: c.s4,
          disabledInactiveTrackColor: c.s4,
          thumbColor: Colors.white,
          disabledThumbColor: c.t3,
          overlayColor: c.accent.withValues(alpha: .3),
          overlayShape: const RoundSliderOverlayShape(overlayRadius: 11),
          thumbShape: const _Thumb(),
          tickMarkShape: SliderTickMarkShape.noTickMark,
          showValueIndicator: ShowValueIndicator.never,
          trackShape: _Track(
            origin: origin == null ? null : (origin - min) / (max - min),
          ),
        ),
        child: Slider(
          value: value.clamp(min, max),
          min: min,
          max: max,
          divisions: divisions,
          semanticFormatterCallback: valueLabel,
          onChanged: onChanged,
          onChangeEnd: onChangeEnd,
        ),
      ),
    );
  }
}

/// Outlined, so that it shows on a light panel too.
class _Thumb extends RoundSliderThumbShape {
  const new()
    : super(enabledThumbRadius: 7, disabledThumbRadius: 7, elevation: 2);

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    super.paint(
      context,
      center,
      activationAnimation: activationAnimation,
      enableAnimation: enableAnimation,
      isDiscrete: isDiscrete,
      labelPainter: labelPainter,
      parentBox: parentBox,
      sliderTheme: sliderTheme,
      textDirection: textDirection,
      value: value,
      textScaleFactor: textScaleFactor,
      sizeWithOverflow: sizeWithOverflow,
    );
    context.canvas.drawCircle(
      center,
      enabledThumbRadius,
      Paint()
        ..style = PaintingStyle.stroke
        ..color = Colors.black.withValues(alpha: .15),
    );
  }
}

class _Track extends SliderTrackShape with BaseSliderTrackShape {
  const new({required this.origin});

  /// From 0 at the start of the track to 1 at its end; null for a track
  /// without colour.
  final double? origin;

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required Offset thumbCenter,
    required TextDirection textDirection,
    Offset? secondaryOffset,
    bool isEnabled = false,
    bool isDiscrete = false,
  }) {
    final track = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
      isEnabled: isEnabled,
      isDiscrete: isDiscrete,
    );
    final corner = Radius.circular(track.height / 2);
    context.canvas.drawRRect(
      RRect.fromRectAndRadius(track, corner),
      Paint()..color = sliderTheme.inactiveTrackColor!,
    );
    final origin = this.origin;
    if (origin == null || !isEnabled) return;
    final along = textDirection == TextDirection.ltr ? origin : 1 - origin;
    final from = track.left + track.width * along;
    context.canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromPoints(
          Offset(from, track.top),
          Offset(thumbCenter.dx, track.bottom),
        ),
        corner,
      ),
      Paint()..color = sliderTheme.activeTrackColor!,
    );
  }
}
