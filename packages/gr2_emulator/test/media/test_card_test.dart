import 'package:gr2_emulator/src/media/raster.dart';
import 'package:gr2_emulator/src/media/test_card.dart';
import 'package:test/test.dart';

const int _width = 320;
const int _height = 240;

/// The bottom strip starts here (five sixths of the height).
const int _stripTop = _height * 5 ~/ 6;

Raster _card(int? frame) => drawTestCard(
  width: _width,
  height: _height,
  lines: const ['LIVE VIEW'],
  frame: frame,
);

List<int> _rows(Raster raster, int from, int to) =>
    raster.rgb.sublist(from * _width * 3, to * _width * 3);

void main() {
  test('consecutive live view frames move the square in the strip', () {
    expect(
      _rows(_card(0), _stripTop, _height),
      isNot(orderedEquals(_rows(_card(1), _stripTop, _height))),
    );
  });

  test('a frame number adds the FRAME line above the strip', () {
    expect(
      _rows(_card(null), 0, _stripTop),
      isNot(orderedEquals(_rows(_card(0), 0, _stripTop))),
    );
  });

  test('without a frame the strip stays plain', () {
    final strip = _rows(_card(null), _stripTop, _height);
    expect(strip.every((sample) => sample == 0x20), isTrue);
  });
}
