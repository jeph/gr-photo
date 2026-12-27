import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/looks/presentation/look_spec.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/gr_segmented.dart';
import 'package:material_ui/material_ui.dart';

/// One parameter: a slider for a signed adjustment, a segmented control for a
/// choice, or just the value when its range is not known and it stays as the
/// camera set it.
class LookParameterRow extends StatelessWidget {
  const new({
    required this.parameter,
    required this.base,
    required this.value,
    required this.onChanged,
    super.key,
  });

  final LookParameter parameter;

  /// The look's base image, which decides the values on offer.
  final LookBase? base;
  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    final range = lookRange(parameter, base);
    final header = Row(
      children: [
        Expanded(
          child: Text(
            parameterLabel(l10n, parameter),
            style: const TextStyle(fontSize: 14),
          ),
        ),
        Text(
          valueLabel(l10n, parameter, value),
          style: GrFonts.monoStyle(context, size: 13, color: c.t2),
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          switch (range?.kind) {
            null => Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 4),
              child: Text(
                l10n.looksParamFixed,
                style: TextStyle(fontSize: 12, color: c.t3),
              ),
            ),
            LookValueKind.steps => _StepSlider(
              parameter: parameter,
              range: range!,
              value: value,
              onChanged: onChanged,
            ),
            LookValueKind.choice => Padding(
              padding: const EdgeInsets.only(top: 10),
              child: GrSegmented<int>(
                values: range!.values,
                selected: value,
                label: (v) => valueLabel(l10n, parameter, v),
                onSelect: onChanged,
              ),
            ),
          },
        ],
      ),
    );
  }
}

/// A slider for a signed adjustment whose fill runs from 0 to the knob.
class _StepSlider extends StatelessWidget {
  const new({
    required this.parameter,
    required this.range,
    required this.value,
    required this.onChanged,
  });

  final LookParameter parameter;
  final LookRange range;
  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    final span = range.max - range.min;
    return SliderTheme(
      data: SliderThemeData(
        trackHeight: 4,
        activeTrackColor: c.accent,
        inactiveTrackColor: c.s4,
        thumbColor: Colors.white,
        overlayShape: SliderComponentShape.noOverlay,
        showValueIndicator: ShowValueIndicator.never,
        tickMarkShape: SliderTickMarkShape.noTickMark,
        trackShape: _OriginTrackShape(
          origin: (range.initial - range.min) / span,
          mark: c.t3,
        ),
        padding: const EdgeInsets.symmetric(vertical: 12),
      ),
      child: Slider(
        value: value.clamp(range.min, range.max).toDouble(),
        min: range.min.toDouble(),
        max: range.max.toDouble(),
        divisions: span,
        semanticFormatterCallback: (v) =>
            valueLabel(l10n, parameter, v.round()),
        onChanged: (v) {
          if (v.round() != value) onChanged(v.round());
        },
      ),
    );
  }
}

/// A track filled between [origin] (a fraction of its length) and the
/// thumb, with a [mark] at the origin.
class _OriginTrackShape extends SliderTrackShape with BaseSliderTrackShape {
  const new({required this.origin, required this.mark});

  final double origin;
  final Color mark;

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
    final rect = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
      isEnabled: isEnabled,
      isDiscrete: isDiscrete,
    );
    final canvas = context.canvas;
    final radius = Radius.circular(rect.height / 2);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, radius),
      Paint()..color = sliderTheme.inactiveTrackColor!,
    );
    final x = textDirection == TextDirection.rtl
        ? rect.right - rect.width * origin
        : rect.left + rect.width * origin;
    final fill = Rect.fromLTRB(
      x < thumbCenter.dx ? x : thumbCenter.dx,
      rect.top,
      x < thumbCenter.dx ? thumbCenter.dx : x,
      rect.bottom,
    );
    canvas
      ..drawRRect(
        RRect.fromRectAndRadius(fill, radius),
        Paint()..color = sliderTheme.activeTrackColor!,
      )
      ..drawRect(
        Rect.fromCenter(
          center: Offset(x, rect.center.dy),
          width: 2,
          height: 12,
        ),
        Paint()..color = mark,
      );
  }
}
