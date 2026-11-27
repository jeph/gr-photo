import 'dart:math' as math;
import 'dart:typed_data';

/// A picture decoded by [decodeBaselineJpeg].
final class DecodedJpeg {
  new(this.width, this.height, this.rgb, this.sampling, this.markers);

  final int width;
  final int height;

  /// Three bytes a pixel, rows from the top.
  final Uint8List rgb;

  /// The sampling byte (horizontal << 4 | vertical) of each component.
  final List<int> sampling;

  /// The marker bytes of the segments in file order (0xD8 first).
  final List<int> markers;

  int pixel(int x, int y) {
    final i = (y * width + x) * 3;
    return rgb[i] << 16 | rgb[i + 1] << 8 | rgb[i + 2];
  }
}

const List<int> _zigzag = [
  0, 1, 8, 16, 9, 2, 3, 10, 17, 24, 32, 25, 18, 11, 4, 5, //
  12, 19, 26, 33, 40, 48, 41, 34, 27, 20, 13, 6, 7, 14, 21, 28,
  35, 42, 49, 56, 57, 50, 43, 36, 29, 22, 15, 23, 30, 37, 44, 51,
  58, 59, 52, 45, 38, 31, 39, 46, 53, 60, 61, 54, 47, 55, 62, 63,
];

final class _Huffman {
  new(List<int> counts, List<int> values) {
    var code = 0;
    var index = 0;
    for (var length = 1; length <= 16; length++) {
      for (var n = 0; n < counts[length - 1]; n++) {
        symbols[length << 16 | code] = values[index++];
        code++;
      }
      code <<= 1;
    }
  }

  final Map<int, int> symbols = {};
}

final class _Component {
  new(this.id, this.h, this.v, this.table);

  final int id;
  final int h;
  final int v;
  final int table;
  int dcTable = 0;
  int acTable = 0;
  int predictor = 0;
  late Float64List plane;
  late int stride;
}

final class _Bits {
  new(this.bytes, this.at);

  final Uint8List bytes;
  int at;
  int _buffer = 0;
  int _count = 0;

  int bit() {
    if (_count == 0) {
      final byte = bytes[at++];
      if (byte == 0xFF) {
        final next = bytes[at++];
        if (next != 0) {
          throw FormatException('marker 0x${next.toRadixString(16)} in scan');
        }
      }
      _buffer = byte;
      _count = 8;
    }
    _count--;
    return _buffer >> _count & 1;
  }

  int receive(int n) {
    var value = 0;
    for (var i = 0; i < n; i++) {
      value = value << 1 | bit();
    }
    return value;
  }

  int symbol(_Huffman table) {
    var code = 0;
    for (var length = 1; length <= 16; length++) {
      code = code << 1 | bit();
      final found = table.symbols[length << 16 | code];
      if (found != null) return found;
    }
    throw const FormatException('no Huffman code matches');
  }
}

int _extend(int value, int size) =>
    size == 0 || value >= 1 << (size - 1) ? value : value - (1 << size) + 1;

/// A decoder for baseline sequential JPEG files of three components
/// (ITU-T T.81), written for these tests and independent of the encoder:
/// it reads the tables from the file and uses a direct cosine sum.
///
/// Throws a [FormatException] on anything it does not understand.
/// [smoothChroma] uses centered bilinear upsampling for smooth gradients;
/// otherwise chroma samples are replicated, preserving sharp block edges.
DecodedJpeg decodeBaselineJpeg(Uint8List bytes, {bool smoothChroma = false}) {
  if (bytes.length < 4 || bytes[0] != 0xFF || bytes[1] != 0xD8) {
    throw const FormatException('no SOI');
  }
  final markers = <int>[0xD8];
  final quantisation = <int, List<int>>{};
  final huffman = <int, _Huffman>{};
  final components = <_Component>[];
  var width = 0;
  var height = 0;
  var at = 2;
  while (true) {
    if (bytes[at] != 0xFF) throw FormatException('no marker at $at');
    final marker = bytes[at + 1];
    markers.add(marker);
    final length = bytes[at + 2] << 8 | bytes[at + 3];
    final body = at + 4;
    switch (marker) {
      case 0xDB:
        var p = body;
        while (p < at + 2 + length) {
          if (bytes[p] >> 4 != 0) {
            throw const FormatException('16-bit DQT');
          }
          final table = List<int>.filled(64, 0);
          for (var i = 0; i < 64; i++) {
            table[_zigzag[i]] = bytes[p + 1 + i];
          }
          quantisation[bytes[p] & 15] = table;
          p += 65;
        }
      case 0xC0:
        if (bytes[body] != 8) throw const FormatException('not 8 bits');
        height = bytes[body + 1] << 8 | bytes[body + 2];
        width = bytes[body + 3] << 8 | bytes[body + 4];
        if (bytes[body + 5] != 3) {
          throw const FormatException('not 3 parts');
        }
        for (var i = 0; i < 3; i++) {
          final c = body + 6 + i * 3;
          components.add(
            _Component(
              bytes[c],
              bytes[c + 1] >> 4,
              bytes[c + 1] & 15,
              bytes[c + 2],
            ),
          );
        }
      case 0xC4:
        var p = body;
        while (p < at + 2 + length) {
          final counts = bytes.sublist(p + 1, p + 17);
          final total = counts.fold(0, (a, b) => a + b);
          huffman[bytes[p]] = _Huffman(
            counts,
            bytes.sublist(p + 17, p + 17 + total),
          );
          p += 17 + total;
        }
      case 0xDA:
        for (var i = 0; i < bytes[body]; i++) {
          final component = components.firstWhere(
            (c) => c.id == bytes[body + 1 + i * 2],
          );
          final tables = bytes[body + 2 + i * 2];
          component
            ..dcTable = tables >> 4
            ..acTable = 0x10 | tables & 15;
        }
        final end = _scan(
          bytes,
          at + 2 + length,
          width,
          height,
          components,
          quantisation,
          huffman,
        );
        if (bytes[end] != 0xFF || bytes[end + 1] != 0xD9) {
          throw FormatException('no EOI after the scan at $end');
        }
        markers.add(0xD9);
        return DecodedJpeg(
          width,
          height,
          _toRgb(width, height, components, smoothChroma: smoothChroma),
          [for (final c in components) c.h << 4 | c.v],
          markers,
        );
      case >= 0xC1 && <= 0xCF:
        throw FormatException('frame type 0x${marker.toRadixString(16)}');
    }
    at += 2 + length;
  }
}

int _scan(
  Uint8List bytes,
  int start,
  int width,
  int height,
  List<_Component> components,
  Map<int, List<int>> quantisation,
  Map<int, _Huffman> huffman,
) {
  final hMax = components.map((c) => c.h).reduce(math.max);
  final vMax = components.map((c) => c.v).reduce(math.max);
  final mcuColumns = (width + 8 * hMax - 1) ~/ (8 * hMax);
  final mcuRows = (height + 8 * vMax - 1) ~/ (8 * vMax);
  for (final c in components) {
    c
      ..stride = mcuColumns * c.h * 8
      ..plane = Float64List(mcuColumns * c.h * 8 * mcuRows * c.v * 8);
  }
  final bits = _Bits(bytes, start);
  final block = Float64List(64);
  for (var row = 0; row < mcuRows; row++) {
    for (var column = 0; column < mcuColumns; column++) {
      for (final c in components) {
        final table = quantisation[c.table]!;
        for (var by = 0; by < c.v; by++) {
          for (var bx = 0; bx < c.h; bx++) {
            block.fillRange(0, 64, 0);
            final size = bits.symbol(huffman[c.dcTable]!);
            c.predictor += _extend(bits.receive(size), size);
            block[0] = (c.predictor * table[0]).toDouble();
            for (var k = 1; k < 64; k++) {
              final symbol = bits.symbol(huffman[c.acTable]!);
              final run = symbol >> 4;
              final bitsSize = symbol & 15;
              if (bitsSize == 0) {
                if (run != 15) break;
                k += 15;
                continue;
              }
              k += run;
              final place = _zigzag[k];
              block[place] =
                  (_extend(bits.receive(bitsSize), bitsSize) * table[place])
                      .toDouble();
            }
            _inverse(
              block,
              c.plane,
              (row * c.v + by) * 8 * c.stride + (column * c.h + bx) * 8,
              c.stride,
            );
          }
        }
      }
    }
  }
  // The last byte is padded with ones; the reader stands after it.
  return bits.at;
}

final List<Float64List> _cosine = [
  for (var x = 0; x < 8; x++)
    Float64List.fromList([
      for (var u = 0; u < 8; u++)
        (u == 0 ? math.sqrt1_2 : 1.0) *
            math.cos((2 * x + 1) * u * math.pi / 16) /
            2,
    ]),
];

void _inverse(Float64List block, Float64List plane, int origin, int stride) {
  final rows = Float64List(64);
  for (var v = 0; v < 8; v++) {
    for (var x = 0; x < 8; x++) {
      var sum = 0.0;
      for (var u = 0; u < 8; u++) {
        sum += block[v * 8 + u] * _cosine[x][u];
      }
      rows[v * 8 + x] = sum;
    }
  }
  for (var y = 0; y < 8; y++) {
    for (var x = 0; x < 8; x++) {
      var sum = 0.0;
      for (var v = 0; v < 8; v++) {
        sum += rows[v * 8 + x] * _cosine[y][v];
      }
      plane[origin + y * stride + x] = sum + 128;
    }
  }
}

Uint8List _toRgb(
  int width,
  int height,
  List<_Component> components, {
  required bool smoothChroma,
}) {
  final hMax = components.map((c) => c.h).reduce(math.max);
  final vMax = components.map((c) => c.v).reduce(math.max);
  double sample(_Component c, int x, int y) {
    if (!smoothChroma || (c.h == hMax && c.v == vMax)) {
      return c.plane[(y * c.v ~/ vMax) * c.stride + x * c.h ~/ hMax];
    }
    final maxX = (width * c.h + hMax - 1) ~/ hMax - 1;
    final maxY = (height * c.v + vMax - 1) ~/ vMax - 1;
    final sx = ((x + 0.5) * c.h / hMax - 0.5).clamp(0, maxX);
    final sy = ((y + 0.5) * c.v / vMax - 0.5).clamp(0, maxY);
    final x0 = sx.floor();
    final y0 = sy.floor();
    final x1 = math.min(x0 + 1, maxX);
    final y1 = math.min(y0 + 1, maxY);
    final dx = sx - x0;
    final dy = sy - y0;
    final top =
        c.plane[y0 * c.stride + x0] * (1 - dx) +
        c.plane[y0 * c.stride + x1] * dx;
    final bottom =
        c.plane[y1 * c.stride + x0] * (1 - dx) +
        c.plane[y1 * c.stride + x1] * dx;
    return top * (1 - dy) + bottom * dy;
  }

  int clamp(double v) => v < 0 ? 0 : (v > 255 ? 255 : v.round());
  final rgb = Uint8List(width * height * 3);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final luma = sample(components[0], x, y);
      final blue = sample(components[1], x, y) - 128;
      final red = sample(components[2], x, y) - 128;
      final i = (y * width + x) * 3;
      rgb[i] = clamp(luma + 1.402 * red);
      rgb[i + 1] = clamp(luma - 0.344136 * blue - 0.714136 * red);
      rgb[i + 2] = clamp(luma + 1.772 * blue);
    }
  }
  return rgb;
}
