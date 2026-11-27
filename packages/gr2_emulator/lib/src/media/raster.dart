import 'dart:typed_data';

import 'package:gr2_emulator/src/media/bitmap_font.dart';

/// An RGB picture in memory, three bytes a pixel, rows from the top.
///
/// \[design\] The emulator's pictures are drawn, never photographed; this
/// is the canvas they are drawn on.
final class Raster {
  /// Creates a black picture of [width] × [height] pixels.
  new(this.width, this.height)
    : assert(width > 0 && height > 0, 'a raster has at least one pixel'),
      rgb = Uint8List(width * height * 3);

  /// Pixels in a row.
  final int width;

  /// Number of rows.
  final int height;

  /// The samples: red, green, blue of the top left pixel first.
  final Uint8List rgb;

  /// Fills the rectangle at [x], [y] of [w] × [h] pixels with [color]
  /// (0xRRGGBB); the part outside the picture is ignored.
  void fillRect(int x, int y, int w, int h, int color) {
    final left = x < 0 ? 0 : x;
    final top = y < 0 ? 0 : y;
    final right = x + w > width ? width : x + w;
    final bottom = y + h > height ? height : y + h;
    if (left >= right || top >= bottom) return;
    final r = color >> 16 & 0xFF;
    final g = color >> 8 & 0xFF;
    final b = color & 0xFF;
    for (var row = top; row < bottom; row++) {
      var i = (row * width + left) * 3;
      for (var column = left; column < right; column++) {
        rgb[i] = r;
        rgb[i + 1] = g;
        rgb[i + 2] = b;
        i += 3;
      }
    }
  }

  /// Draws [text] in white in the test card's dot font with its top left
  /// corner at [x], [y]; every dot is a square of [scale] pixels.
  void drawText(String text, int x, int y, {required int scale}) {
    var left = x;
    for (var i = 0; i < text.length; i++) {
      final rows = glyphRows(text[i]);
      for (var row = 0; row < glyphHeight; row++) {
        final bits = rows[row];
        for (var column = 0; column < glyphWidth; column++) {
          if (bits & (0x10 >> column) != 0) {
            fillRect(
              left + column * scale,
              y + row * scale,
              scale,
              scale,
              0xFFFFFF,
            );
          }
        }
      }
      left += glyphAdvance * scale;
    }
  }

  /// Width in pixels of [text] drawn by [drawText] at [scale].
  static int textWidth(String text, {int scale = 1}) =>
      text.isEmpty ? 0 : (text.length * glyphAdvance - 1) * scale;

  /// Height in pixels of a line drawn by [drawText] at scale 1.
  static int textHeight() => glyphHeight;
}
