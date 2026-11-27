import 'dart:typed_data';

import 'package:gr2_emulator/src/media/jpeg_encoder.dart';
import 'package:gr2_emulator/src/media/raster.dart';
import 'package:gr2_emulator/src/media/test_card.dart';
import 'package:test/test.dart';

import 'support/baseline_decoder.dart';

/// The largest difference of any colour sample between [image] and
/// [decoded].
int _worst(Raster image, DecodedJpeg decoded) {
  var worst = 0;
  for (var i = 0; i < image.rgb.length; i++) {
    final d = (image.rgb[i] - decoded.rgb[i]).abs();
    if (d > worst) worst = d;
  }
  return worst;
}

double _mean(Raster image, DecodedJpeg decoded) {
  var sum = 0;
  for (var i = 0; i < image.rgb.length; i++) {
    sum += (image.rgb[i] - decoded.rgb[i]).abs();
  }
  return sum / image.rgb.length;
}

/// Flat squares of 32 pixels, so that no block of any sampling mixes two
/// colours and the decoded picture must match almost exactly.
Raster _squares() {
  const colors = [
    0xFF0000, 0x00FF00, 0x0000FF, 0xFFFF00, //
    0x00FFFF, 0xFF00FF, 0xFFFFFF, 0x000000,
    0x808080, 0x123456, 0xFEDCBA, 0x336699,
  ];
  final image = Raster(128, 96);
  for (var i = 0; i < colors.length; i++) {
    image.fillRect(i % 4 * 32, i ~/ 4 * 32, 32, 32, colors[i]);
  }
  return image;
}

void main() {
  // The encoder is checked by decoding its output with the baseline
  // decoder of test/media/support, which shares no code or table with it.
  group('encodeJpeg', () {
    for (final subsampling in JpegSubsampling.values) {
      test('flat squares decode to their colours, ${subsampling.name}', () {
        final image = _squares();
        final decoded = decodeBaselineJpeg(
          encodeJpeg(image, quality: 95, subsampling: subsampling),
        );
        expect(decoded.width, 128);
        expect(decoded.height, 96);
        expect(decoded.sampling, [
          subsampling.horizontal << 4 | subsampling.vertical,
          0x11,
          0x11,
        ]);
        expect(_worst(image, decoded), lessThanOrEqualTo(3));
      });

      test('a size that fills no block decodes, ${subsampling.name}', () {
        final image = Raster(37, 21);
        for (var y = 0; y < 21; y++) {
          for (var x = 0; x < 37; x++) {
            image.fillRect(x, y, 1, 1, x * 6 << 16 | y * 12 << 8 | 0x40);
          }
        }
        final decoded = decodeBaselineJpeg(
          encodeJpeg(image, quality: 95, subsampling: subsampling),
          smoothChroma: true,
        );
        expect(decoded.width, 37);
        expect(decoded.height, 21);
        expect(_mean(image, decoded), lessThan(3));
      });
    }

    test('the test card with text decodes close to the drawing', () {
      final image = drawTestCard(
        width: 320,
        height: 212,
        lines: ['R0010001.JPG', 'VIEW 320X212'],
        frame: 7,
      );
      final decoded = decodeBaselineJpeg(encodeJpeg(image));
      expect(_mean(image, decoded), lessThan(4));
      // The middle of the white bar and of the blue one.
      expect(decoded.pixel(20, 20) >> 16, greaterThan(250));
      expect(decoded.pixel(260, 20) & 0xFF, greaterThan(240));
      expect(decoded.pixel(260, 20) >> 16, lessThan(12));
    });

    test('the segments are those of a baseline file, in order', () {
      final decoded = decodeBaselineJpeg(encodeJpeg(_squares()));
      expect(decoded.markers, [
        0xD8, 0xDB, 0xC0, 0xC4, 0xC4, 0xC4, 0xC4, 0xDA, 0xD9, //
      ]);
    });

    test('the frame header is the one the firmware recognises', () {
      // FUN_a030fb8a looks for FF C0 00 11 08, the size, and then one of
      // its component layouts; this is the third, 4:2:2 with tables 0,
      // 1, 1.
      final bytes = encodeJpeg(_squares(), subsampling: JpegSubsampling.s422);
      final at = _find(bytes, const [0xFF, 0xC0]);
      expect(bytes.sublist(at, at + 19), [
        0xFF, 0xC0, 0x00, 0x11, 0x08, 0x00, 96, 0x00, 128, //
        0x03, 0x01, 0x21, 0x00, 0x02, 0x11, 0x01, 0x03, 0x11, 0x01,
      ]);
    });

    test('a 0xFF in the scan is followed by a zero', () {
      final image = drawTestCard(width: 160, height: 120, lines: ['FF']);
      final bytes = encodeJpeg(image, quality: 100);
      final scan = _find(bytes, const [0xFF, 0xDA]) + 14;
      var stuffed = 0;
      for (var i = scan; i < bytes.length - 2; i++) {
        if (bytes[i] == 0xFF) {
          expect(bytes[i + 1], 0, reason: 'at $i');
          stuffed++;
        }
      }
      expect(stuffed, greaterThan(0));
      expect(bytes.sublist(bytes.length - 2), [0xFF, 0xD9]);
    });

    test('a higher quality gives a larger and closer file', () {
      final image = drawTestCard(width: 160, height: 120, lines: ['Q']);
      final low = encodeJpeg(image, quality: 20);
      final high = encodeJpeg(image, quality: 95);
      expect(high.length, greaterThan(low.length));
      expect(
        _mean(image, decodeBaselineJpeg(high)),
        lessThan(_mean(image, decodeBaselineJpeg(low))),
      );
    });

    test('quality outside 1..100 is refused', () {
      expect(() => encodeJpeg(_squares(), quality: 0), throwsArgumentError);
      expect(() => encodeJpeg(_squares(), quality: 101), throwsArgumentError);
    });

    test('the same picture gives the same bytes', () {
      expect(encodeJpeg(_squares()), encodeJpeg(_squares()));
    });
  });
}

int _find(Uint8List bytes, List<int> pattern) {
  for (var i = 0; i + pattern.length <= bytes.length; i++) {
    var same = true;
    for (var j = 0; j < pattern.length && same; j++) {
      same = bytes[i + j] == pattern[j];
    }
    if (same) return i;
  }
  throw StateError('pattern not found');
}
