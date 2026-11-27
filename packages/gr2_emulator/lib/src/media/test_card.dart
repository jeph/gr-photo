import 'package:gr2_emulator/src/media/raster.dart';

const List<int> _barColors = [
  0xFFFFFF,
  0xFFFF00,
  0x00FFFF,
  0x00FF00,
  0xFF00FF,
  0xFF0000,
  0x0000FF,
  0x000000,
];

const int _greySteps = 16;

/// Draws the picture every generated file and live view frame shows.
///
/// \[design\] Eight colour bars over the upper two thirds, a ramp of
/// sixteen greys under them, a dark strip at the bottom, a red square in
/// the top left corner (so that a rotated or mirrored display is seen at
/// once) and [lines] in white on a black panel in the middle, as large as
/// fits. With [frame], a line `FRAME 000042` is added and a white square
/// moves along the bottom strip, so that consecutive live view frames
/// differ visibly.
Raster drawTestCard({
  required int width,
  required int height,
  required List<String> lines,
  int? frame,
}) {
  final card = Raster(width, height);
  final barsBottom = height * 2 ~/ 3;
  final rampBottom = height * 5 ~/ 6;
  for (var i = 0; i < _barColors.length; i++) {
    final left = width * i ~/ _barColors.length;
    final right = width * (i + 1) ~/ _barColors.length;
    card.fillRect(left, 0, right - left, barsBottom, _barColors[i]);
  }
  for (var i = 0; i < _greySteps; i++) {
    final left = width * i ~/ _greySteps;
    final right = width * (i + 1) ~/ _greySteps;
    final grey = i * 255 ~/ (_greySteps - 1);
    card.fillRect(
      left,
      barsBottom,
      right - left,
      rampBottom - barsBottom,
      grey << 16 | grey << 8 | grey,
    );
  }
  final stripHeight = height - rampBottom;
  card.fillRect(0, rampBottom, width, stripHeight, 0x202020);

  final shorter = width < height ? width : height;
  final mark = shorter ~/ 16 < 2 ? 2 : shorter ~/ 16;
  card
    ..fillRect(0, 0, mark + 1, mark + 1, 0x000000)
    ..fillRect(0, 0, mark, mark, 0xFF0000);

  if (frame != null && stripHeight > 0 && width > stripHeight) {
    final travel = width - stripHeight + 1;
    final step = stripHeight ~/ 2 < 1 ? 1 : stripHeight ~/ 2;
    card.fillRect(
      frame * step % travel,
      rampBottom,
      stripHeight,
      stripHeight,
      0xFFFFFF,
    );
  }

  final text = [
    ...lines,
    if (frame != null) 'FRAME ${frame.toString().padLeft(6, '0')}',
  ];
  if (text.isNotEmpty) _drawPanel(card, text);
  return card;
}

/// The largest dot size at which [text] fits in nine tenths of the width
/// and half of the height of [card], at least 1.
int _scaleFor(Raster card, List<String> text) {
  var longest = 0;
  for (final line in text) {
    final w = Raster.textWidth(line);
    if (w > longest) longest = w;
  }
  final linePitch = Raster.textHeight() + 3;
  var scale = 1;
  while (longest * (scale + 1) * 10 <= card.width * 9 &&
      text.length * linePitch * (scale + 1) * 2 <= card.height) {
    scale++;
  }
  return scale;
}

void _drawPanel(Raster card, List<String> text) {
  final scale = _scaleFor(card, text);
  final linePitch = (Raster.textHeight() + 3) * scale;
  var panelWidth = 0;
  for (final line in text) {
    final w = Raster.textWidth(line, scale: scale);
    if (w > panelWidth) panelWidth = w;
  }
  final pad = 2 * scale;
  final panelHeight = text.length * linePitch - 3 * scale;
  final left = (card.width - panelWidth) ~/ 2;
  final top = (card.height - panelHeight) ~/ 2;
  card.fillRect(
    left - pad,
    top - pad,
    panelWidth + 2 * pad,
    panelHeight + 2 * pad,
    0x000000,
  );
  for (var i = 0; i < text.length; i++) {
    final w = Raster.textWidth(text[i], scale: scale);
    card.drawText(
      text[i],
      (card.width - w) ~/ 2,
      top + i * linePitch,
      scale: scale,
    );
  }
}
