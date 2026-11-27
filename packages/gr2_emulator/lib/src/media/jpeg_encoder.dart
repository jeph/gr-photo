// Adapted code. The forward DCT (`_forwardDct`, `_transform`) is
// translated from `jfdctflt.c` of the Independent JPEG Group's libjpeg,
// release 6b (Copyright (C) 1994-1996, Thomas G. Lane), as libjpeg-turbo
// still carries it; the quality scaling of `_scaledTable` follows
// `jpeg_quality_scaling` and `jpeg_add_quant_table` of its `jcparam.c`.
// License: the IJG License, in `README.ijg` beside this file (as
// libjpeg-turbo 3.1.2 distributes it). This software is based in
// part on the work of the Independent JPEG Group. Changes from the
// original: Dart instead of C, one 1-D pass shared by rows and columns,
// renamed temporaries, and no integer or SIMD variants.

import 'dart:typed_data';

import 'package:gr2_emulator/src/media/raster.dart';

/// How the two colour difference components of a JPEG are sampled.
enum JpegSubsampling {
  /// Every component at full resolution (4:4:4).
  s444(1, 1),

  /// Colour at half the horizontal resolution (4:2:2).
  s422(2, 1),

  /// Colour at half the resolution both ways (4:2:0).
  s420(2, 2);

  new(this.horizontal, this.vertical);

  /// Luma samples per colour sample in a row.
  final int horizontal;

  /// Luma samples per colour sample in a column.
  final int vertical;
}

/// Encodes [image] as a baseline sequential JPEG (ITU-T T.81): three
/// components Y, Cb, Cr, the quantisation tables of T.81 annex K.1 scaled
/// by [quality] (1 to 100, the scaling libjpeg made common) and the
/// Huffman tables of annex K.3.
///
/// The file is SOI, one DQT with both
/// tables, SOF0, four DHT, SOS, the scan and EOI.
///
/// \[design\] Nothing in the firmware evidence says how the camera's own
/// encoder samples or quantises; the loader copies JPEG bytes without
/// looking at them (research/protocol/gr2-http-api.md §6.3).
Uint8List encodeJpeg(
  Raster image, {
  int quality = 85,
  JpegSubsampling subsampling = JpegSubsampling.s420,
}) {
  if (quality < 1 || quality > 100) {
    throw ArgumentError.value(quality, 'quality', 'must be 1..100');
  }
  if (image.width > 0xFFFF || image.height > 0xFFFF) {
    throw ArgumentError('a JPEG is at most 65535 pixels wide and high');
  }
  final lumaTable = _scaledTable(_lumaBase, quality);
  final chromaTable = _scaledTable(_chromaBase, quality);
  final out = _ByteSink()
    ..addAll(const [0xFF, 0xD8])
    ..addAll(const [0xFF, 0xDB, 0x00, 0x84, 0x00])
    ..addAll(lumaTable)
    ..add(0x01)
    ..addAll(chromaTable)
    ..addAll([
      0xFF, 0xC0, 0x00, 0x11, 0x08, //
      image.height >> 8, image.height & 0xFF,
      image.width >> 8, image.width & 0xFF,
      0x03,
      0x01, subsampling.horizontal << 4 | subsampling.vertical, 0x00,
      0x02, 0x11, 0x01,
      0x03, 0x11, 0x01,
    ]);
  _addHuffmanTable(out, 0x00, _dcLumaBits, _dcValues);
  _addHuffmanTable(out, 0x10, _acLumaBits, _acLumaValues);
  _addHuffmanTable(out, 0x01, _dcChromaBits, _dcValues);
  _addHuffmanTable(out, 0x11, _acChromaBits, _acChromaValues);
  out.addAll(const [
    0xFF, 0xDA, 0x00, 0x0C, 0x03, 0x01, 0x00, 0x02, 0x11, 0x03, 0x11, //
    0x00, 0x3F, 0x00,
  ]);
  _Scan(image, subsampling, lumaTable, chromaTable, out).write();
  out.addAll(const [0xFF, 0xD9]);
  return out.takeBytes();
}

/// A lower bound on the length of what [encodeJpeg] makes of a [width] ×
/// [height] image, found without drawing it: every luma block codes at
/// least a 2-bit DC difference (category 0, table K.3) and a 4-bit end of
/// block (table K.5); a block without an end of block codes more.
int leastJpegBytes(int width, int height) =>
    (width + 7) ~/ 8 * ((height + 7) ~/ 8) * 6 ~/ 8;

/// The zigzag order of T.81 figure 5: entry i is the row-major index of
/// the i-th coefficient of a block.
const List<int> _zigzag = [
  0, 1, 8, 16, 9, 2, 3, 10, //
  17, 24, 32, 25, 18, 11, 4, 5,
  12, 19, 26, 33, 40, 48, 41, 34,
  27, 20, 13, 6, 7, 14, 21, 28,
  35, 42, 49, 56, 57, 50, 43, 36,
  29, 22, 15, 23, 30, 37, 44, 51,
  58, 59, 52, 45, 38, 31, 39, 46,
  53, 60, 61, 54, 47, 55, 62, 63,
];

/// T.81 table K.1, row-major.
const List<int> _lumaBase = [
  16, 11, 10, 16, 24, 40, 51, 61, //
  12, 12, 14, 19, 26, 58, 60, 55,
  14, 13, 16, 24, 40, 57, 69, 56,
  14, 17, 22, 29, 51, 87, 80, 62,
  18, 22, 37, 56, 68, 109, 103, 77,
  24, 35, 55, 64, 81, 104, 113, 92,
  49, 64, 78, 87, 103, 121, 120, 101,
  72, 92, 95, 98, 112, 100, 103, 99,
];

/// T.81 table K.2, row-major.
const List<int> _chromaBase = [
  17, 18, 24, 47, 99, 99, 99, 99, //
  18, 21, 26, 66, 99, 99, 99, 99,
  24, 26, 56, 99, 99, 99, 99, 99,
  47, 66, 99, 99, 99, 99, 99, 99,
  99, 99, 99, 99, 99, 99, 99, 99,
  99, 99, 99, 99, 99, 99, 99, 99,
  99, 99, 99, 99, 99, 99, 99, 99,
  99, 99, 99, 99, 99, 99, 99, 99,
];

/// T.81 table K.3: number of DC luminance codes of each length 1..16.
const List<int> _dcLumaBits = [0, 1, 5, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0];

/// T.81 table K.4: number of DC chrominance codes of each length.
const List<int> _dcChromaBits = [
  0, 3, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0, //
];

/// The DC categories, in code order for both DC tables.
const List<int> _dcValues = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11];

/// T.81 table K.5: number of AC luminance codes of each length.
const List<int> _acLumaBits = [
  0, 2, 1, 3, 3, 2, 4, 3, 5, 5, 4, 4, 0, 0, 1, 0x7D, //
];

/// T.81 table K.5: the AC luminance symbols in code order.
const List<int> _acLumaValues = [
  0x01, 0x02, 0x03, 0x00, 0x04, 0x11, 0x05, 0x12, //
  0x21, 0x31, 0x41, 0x06, 0x13, 0x51, 0x61, 0x07,
  0x22, 0x71, 0x14, 0x32, 0x81, 0x91, 0xA1, 0x08,
  0x23, 0x42, 0xB1, 0xC1, 0x15, 0x52, 0xD1, 0xF0,
  0x24, 0x33, 0x62, 0x72, 0x82, 0x09, 0x0A, 0x16,
  0x17, 0x18, 0x19, 0x1A, 0x25, 0x26, 0x27, 0x28,
  0x29, 0x2A, 0x34, 0x35, 0x36, 0x37, 0x38, 0x39,
  0x3A, 0x43, 0x44, 0x45, 0x46, 0x47, 0x48, 0x49,
  0x4A, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58, 0x59,
  0x5A, 0x63, 0x64, 0x65, 0x66, 0x67, 0x68, 0x69,
  0x6A, 0x73, 0x74, 0x75, 0x76, 0x77, 0x78, 0x79,
  0x7A, 0x83, 0x84, 0x85, 0x86, 0x87, 0x88, 0x89,
  0x8A, 0x92, 0x93, 0x94, 0x95, 0x96, 0x97, 0x98,
  0x99, 0x9A, 0xA2, 0xA3, 0xA4, 0xA5, 0xA6, 0xA7,
  0xA8, 0xA9, 0xAA, 0xB2, 0xB3, 0xB4, 0xB5, 0xB6,
  0xB7, 0xB8, 0xB9, 0xBA, 0xC2, 0xC3, 0xC4, 0xC5,
  0xC6, 0xC7, 0xC8, 0xC9, 0xCA, 0xD2, 0xD3, 0xD4,
  0xD5, 0xD6, 0xD7, 0xD8, 0xD9, 0xDA, 0xE1, 0xE2,
  0xE3, 0xE4, 0xE5, 0xE6, 0xE7, 0xE8, 0xE9, 0xEA,
  0xF1, 0xF2, 0xF3, 0xF4, 0xF5, 0xF6, 0xF7, 0xF8,
  0xF9, 0xFA,
];

/// T.81 table K.6: number of AC chrominance codes of each length.
const List<int> _acChromaBits = [
  0, 2, 1, 2, 4, 4, 3, 4, 7, 5, 4, 4, 0, 1, 2, 0x77, //
];

/// T.81 table K.6: the AC chrominance symbols in code order.
const List<int> _acChromaValues = [
  0x00, 0x01, 0x02, 0x03, 0x11, 0x04, 0x05, 0x21, //
  0x31, 0x06, 0x12, 0x41, 0x51, 0x07, 0x61, 0x71,
  0x13, 0x22, 0x32, 0x81, 0x08, 0x14, 0x42, 0x91,
  0xA1, 0xB1, 0xC1, 0x09, 0x23, 0x33, 0x52, 0xF0,
  0x15, 0x62, 0x72, 0xD1, 0x0A, 0x16, 0x24, 0x34,
  0xE1, 0x25, 0xF1, 0x17, 0x18, 0x19, 0x1A, 0x26,
  0x27, 0x28, 0x29, 0x2A, 0x35, 0x36, 0x37, 0x38,
  0x39, 0x3A, 0x43, 0x44, 0x45, 0x46, 0x47, 0x48,
  0x49, 0x4A, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58,
  0x59, 0x5A, 0x63, 0x64, 0x65, 0x66, 0x67, 0x68,
  0x69, 0x6A, 0x73, 0x74, 0x75, 0x76, 0x77, 0x78,
  0x79, 0x7A, 0x82, 0x83, 0x84, 0x85, 0x86, 0x87,
  0x88, 0x89, 0x8A, 0x92, 0x93, 0x94, 0x95, 0x96,
  0x97, 0x98, 0x99, 0x9A, 0xA2, 0xA3, 0xA4, 0xA5,
  0xA6, 0xA7, 0xA8, 0xA9, 0xAA, 0xB2, 0xB3, 0xB4,
  0xB5, 0xB6, 0xB7, 0xB8, 0xB9, 0xBA, 0xC2, 0xC3,
  0xC4, 0xC5, 0xC6, 0xC7, 0xC8, 0xC9, 0xCA, 0xD2,
  0xD3, 0xD4, 0xD5, 0xD6, 0xD7, 0xD8, 0xD9, 0xDA,
  0xE2, 0xE3, 0xE4, 0xE5, 0xE6, 0xE7, 0xE8, 0xE9,
  0xEA, 0xF2, 0xF3, 0xF4, 0xF5, 0xF6, 0xF7, 0xF8,
  0xF9, 0xFA,
];

/// The factors by which the rows and columns of [_forwardDct] come out too
/// large (the scaled transform of Arai, Agui and Nakajima).
const List<double> _dctScale = [
  1,
  1.387039845,
  1.306562965,
  1.175875602,
  1,
  0.785694958,
  0.541196100,
  0.275899379,
];

/// [base] scaled for [quality], in zigzag order as a DQT segment holds it.
Uint8List _scaledTable(List<int> base, int quality) {
  final scale = quality < 50 ? 5000 ~/ quality : 200 - 2 * quality;
  final table = Uint8List(64);
  for (var i = 0; i < 64; i++) {
    final value = (base[_zigzag[i]] * scale + 50) ~/ 100;
    table[i] = value < 1 ? 1 : (value > 255 ? 255 : value);
  }
  return table;
}

void _addHuffmanTable(
  _ByteSink out,
  int classAndId,
  List<int> bits,
  List<int> values,
) {
  final length = 2 + 1 + 16 + values.length;
  out
    ..addAll([0xFF, 0xC4, length >> 8, length & 0xFF, classAndId])
    ..addAll(bits)
    ..addAll(values);
}

/// The code and code length of every symbol of one Huffman table (T.81
/// annex C).
final class _HuffmanCodes {
  new(List<int> bits, List<int> values) {
    var code = 0;
    var index = 0;
    for (var length = 1; length <= 16; length++) {
      for (var n = 0; n < bits[length - 1]; n++) {
        codes[values[index]] = code;
        lengths[values[index]] = length;
        index++;
        code++;
      }
      code <<= 1;
    }
  }

  final Uint16List codes = Uint16List(256);
  final Uint8List lengths = Uint8List(256);
}

/// A byte buffer that grows.
final class _ByteSink {
  Uint8List _bytes = Uint8List(1 << 16);
  int _length = 0;

  void add(int byte) {
    if (_length == _bytes.length) _grow(_length + 1);
    _bytes[_length++] = byte;
  }

  void addAll(List<int> bytes) {
    if (_length + bytes.length > _bytes.length) _grow(_length + bytes.length);
    _bytes.setRange(_length, _length + bytes.length, bytes);
    _length += bytes.length;
  }

  void _grow(int needed) {
    var capacity = _bytes.length * 2;
    while (capacity < needed) {
      capacity *= 2;
    }
    _bytes = Uint8List(capacity)..setRange(0, _length, _bytes);
  }

  Uint8List takeBytes() =>
      Uint8List.fromList(Uint8List.sublistView(_bytes, 0, _length));
}

/// The entropy-coded data of the one scan.
final class _Scan {
  new(
    this._image,
    this._subsampling,
    Uint8List lumaTable,
    Uint8List chromaTable,
    this._out,
  ) : _lumaDivisors = _divisors(lumaTable),
      _chromaDivisors = _divisors(chromaTable);

  final Raster _image;
  final JpegSubsampling _subsampling;
  final _ByteSink _out;
  final Float64List _lumaDivisors;
  final Float64List _chromaDivisors;

  final _HuffmanCodes _dcLuma = _HuffmanCodes(_dcLumaBits, _dcValues);
  final _HuffmanCodes _acLuma = _HuffmanCodes(_acLumaBits, _acLumaValues);
  final _HuffmanCodes _dcChroma = _HuffmanCodes(_dcChromaBits, _dcValues);
  final _HuffmanCodes _acChroma = _HuffmanCodes(_acChromaBits, _acChromaValues);

  final Float64List _block = Float64List(64);
  final Int32List _quantised = Int32List(64);
  int _accumulator = 0;
  int _pending = 0;

  /// What a coefficient at each row-major position is multiplied by to
  /// undo the transform's scaling and divide by the table entry.
  static Float64List _divisors(Uint8List zigzagTable) {
    final divisors = Float64List(64);
    for (var i = 0; i < 64; i++) {
      final position = _zigzag[i];
      divisors[position] =
          1 /
          (zigzagTable[i] *
              _dctScale[position >> 3] *
              _dctScale[position & 7] *
              8);
    }
    return divisors;
  }

  void write() {
    final h = _subsampling.horizontal;
    final v = _subsampling.vertical;
    final mcuWidth = 8 * h;
    final mcuHeight = 8 * v;
    final width = _image.width;
    final height = _image.height;
    final rgb = _image.rgb;
    final luma = Float64List(mcuWidth * mcuHeight);
    final blue = Float64List(mcuWidth * mcuHeight);
    final red = Float64List(mcuWidth * mcuHeight);
    final share = 1 / (h * v);
    var lumaDc = 0;
    var blueDc = 0;
    var redDc = 0;
    for (var top = 0; top < height; top += mcuHeight) {
      for (var left = 0; left < width; left += mcuWidth) {
        // Blocks that reach past the picture repeat its last row and
        // column, so that the padding costs few bits.
        for (var y = 0; y < mcuHeight; y++) {
          final sourceY = top + y < height ? top + y : height - 1;
          for (var x = 0; x < mcuWidth; x++) {
            final sourceX = left + x < width ? left + x : width - 1;
            final i = (sourceY * width + sourceX) * 3;
            final r = rgb[i];
            final g = rgb[i + 1];
            final b = rgb[i + 2];
            final at = y * mcuWidth + x;
            luma[at] = 0.299 * r + 0.587 * g + 0.114 * b - 128;
            blue[at] = -0.168736 * r - 0.331264 * g + 0.5 * b;
            red[at] = 0.5 * r - 0.418688 * g - 0.081312 * b;
          }
        }
        for (var blockY = 0; blockY < v; blockY++) {
          for (var blockX = 0; blockX < h; blockX++) {
            for (var y = 0; y < 8; y++) {
              final row = (blockY * 8 + y) * mcuWidth + blockX * 8;
              for (var x = 0; x < 8; x++) {
                _block[y * 8 + x] = luma[row + x];
              }
            }
            lumaDc = _encodeBlock(lumaDc, _lumaDivisors, _dcLuma, _acLuma);
          }
        }
        _average(blue, h, v, mcuWidth, share);
        blueDc = _encodeBlock(blueDc, _chromaDivisors, _dcChroma, _acChroma);
        _average(red, h, v, mcuWidth, share);
        redDc = _encodeBlock(redDc, _chromaDivisors, _dcChroma, _acChroma);
      }
    }
    if (_pending > 0) {
      final fill = 8 - _pending;
      _put((1 << fill) - 1, fill);
    }
  }

  /// Fills [_block] with the means of [plane] over [h] × [v] samples.
  void _average(Float64List plane, int h, int v, int mcuWidth, double share) {
    for (var y = 0; y < 8; y++) {
      for (var x = 0; x < 8; x++) {
        var sum = 0.0;
        for (var dy = 0; dy < v; dy++) {
          final row = (y * v + dy) * mcuWidth + x * h;
          for (var dx = 0; dx < h; dx++) {
            sum += plane[row + dx];
          }
        }
        _block[y * 8 + x] = sum * share;
      }
    }
  }

  /// Transforms, quantises and codes [_block]; returns its DC value, the
  /// predictor of the component's next block.
  int _encodeBlock(
    int previousDc,
    Float64List divisors,
    _HuffmanCodes dc,
    _HuffmanCodes ac,
  ) {
    _forwardDct(_block);
    for (var i = 0; i < 64; i++) {
      final position = _zigzag[i];
      _quantised[i] = (_block[position] * divisors[position]).round();
    }
    final difference = _quantised[0] - previousDc;
    final category = difference.abs().bitLength;
    _put(dc.codes[category], dc.lengths[category]);
    if (category > 0) {
      _putValue(difference, category);
    }

    var run = 0;
    for (var i = 1; i < 64; i++) {
      final value = _quantised[i];
      if (value == 0) {
        run++;
        continue;
      }
      while (run > 15) {
        _put(ac.codes[0xF0], ac.lengths[0xF0]);
        run -= 16;
      }
      final size = value.abs().bitLength;
      final symbol = run << 4 | size;
      _put(ac.codes[symbol], ac.lengths[symbol]);
      _putValue(value, size);
      run = 0;
    }
    if (run > 0) _put(ac.codes[0x00], ac.lengths[0x00]);
    return _quantised[0];
  }

  /// The additional bits of [value] in its [category] (T.81 F.1.2.1): the
  /// value itself, or for a negative one its low bits minus one.
  void _putValue(int value, int category) {
    _put(value >= 0 ? value : value + (1 << category) - 1, category);
  }

  void _put(int code, int length) {
    _accumulator = _accumulator << length | code;
    _pending += length;
    while (_pending >= 8) {
      final byte = _accumulator >> (_pending - 8) & 0xFF;
      _out.add(byte);
      // A 0xFF in the scan is followed by a zero so that it is not taken
      // for a marker (T.81 B.1.1.5).
      if (byte == 0xFF) _out.add(0);
      _pending -= 8;
    }
    _accumulator &= (1 << _pending) - 1;
  }
}

/// The 8×8 forward cosine transform of [d] in place, row-major; the result
/// is larger than the transform of T.81 A.3.3 by 8 and the [_dctScale]
/// factors of its row and column.
void _forwardDct(Float64List d) {
  for (var i = 0; i < 64; i += 8) {
    _transform(d, i, 1);
  }
  for (var i = 0; i < 8; i++) {
    _transform(d, i, 8);
  }
}

void _transform(Float64List d, int start, int step) {
  final i1 = start + step;
  final i2 = i1 + step;
  final i3 = i2 + step;
  final i4 = i3 + step;
  final i5 = i4 + step;
  final i6 = i5 + step;
  final i7 = i6 + step;
  final sum07 = d[start] + d[i7];
  final difference07 = d[start] - d[i7];
  final sum16 = d[i1] + d[i6];
  final difference16 = d[i1] - d[i6];
  final sum25 = d[i2] + d[i5];
  final difference25 = d[i2] - d[i5];
  final sum34 = d[i3] + d[i4];
  final difference34 = d[i3] - d[i4];

  final even0 = sum07 + sum34;
  final even3 = sum07 - sum34;
  final even1 = sum16 + sum25;
  final even2 = sum16 - sum25;
  d[start] = even0 + even1;
  d[i4] = even0 - even1;
  final rotated = (even2 + even3) * 0.707106781;
  d[i2] = even3 + rotated;
  d[i6] = even3 - rotated;

  final odd0 = difference34 + difference25;
  final odd1 = difference25 + difference16;
  final odd2 = difference16 + difference07;
  final shared = (odd0 - odd2) * 0.382683433;
  final z2 = 0.541196100 * odd0 + shared;
  final z4 = 1.306562965 * odd2 + shared;
  final z3 = odd1 * 0.707106781;
  final z11 = difference07 + z3;
  final z13 = difference07 - z3;
  d[i5] = z13 + z2;
  d[i3] = z13 - z2;
  d[i1] = z11 + z4;
  d[i7] = z11 - z4;
}
