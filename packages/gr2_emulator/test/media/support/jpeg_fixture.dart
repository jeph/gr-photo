import 'dart:typed_data';

/// Builders for minimal literal JPEG files, segment by segment.

const soi = [0xff, 0xd8];
const eoi = [0xff, 0xd9];

/// A marker segment with its length field.
List<int> segment(int marker, List<int> body) => [
  0xff,
  marker,
  (body.length + 2) >> 8,
  (body.length + 2) & 0xff,
  ...body,
];

/// A quantization table of ones; [precision] 1 has 16-bit elements.
List<int> dqt({int id = 0, int precision = 0}) => segment(0xdb, [
  precision << 4 | id,
  for (var i = 0; i < 64; i++) ...[if (precision == 1) 0, 1],
]);

/// A frame header; [components] are (id, sampling, table) triples.
List<int> sof({
  int marker = 0xc0,
  int precision = 8,
  int width = 8,
  int height = 8,
  List<(int, int, int)> components = const [(1, 0x11, 0)],
}) => segment(marker, [
  precision,
  height >> 8,
  height & 0xff,
  width >> 8,
  width & 0xff,
  components.length,
  for (final (id, sampling, table) in components) ...[id, sampling, table],
]);

/// A Huffman table: [counts] per code length from one bit.
List<int> dht(int kind, int id, List<int> counts, List<int> values) => segment(
  0xc4,
  [kind << 4 | id, ...counts, ...List.filled(16 - counts.length, 0), ...values],
);

/// One-bit tables: DC code 0 is size 0, AC code 0 is end-of-block, so
/// every block is the bits `00`.
List<int> tables({int id = 0}) => [
  ...dht(0, id, [1], [0]),
  ...dht(1, id, [1], [0x00]),
];

List<int> dri(int interval) => segment(0xdd, [interval >> 8, interval & 255]);

/// A scan header; [components] are (id, DC << 4 | AC table) pairs.
List<int> sos([List<(int, int)> components = const [(1, 0)]]) => segment(0xda, [
  components.length,
  for (final (id, selectors) in components) ...[id, selectors],
  0,
  63,
  0,
]);

/// Entropy-coded bytes for [bits] ('0'/'1'), padded with ones, with
/// 0xFF stuffed.
List<int> entropy(String bits) {
  final padded = bits.padRight((bits.length + 7) ~/ 8 * 8, '1');
  return [
    for (var at = 0; at < padded.length; at += 8)
      ...switch (int.parse(padded.substring(at, at + 8), radix: 2)) {
        0xff => [0xff, 0x00],
        final byte => [byte],
      },
  ];
}

Uint8List jpeg(List<List<int>> parts) =>
    Uint8List.fromList([for (final part in parts) ...part]);

/// The valid 8x8 grayscale control: one block.
Uint8List grayJpeg() =>
    jpeg([soi, dqt(), sof(), tables(), sos(), entropy('00'), eoi]);

/// A 16x8 grayscale picture of two MCUs with a restart interval of one;
/// [restart] is written between the two intervals.
Uint8List restartJpeg(List<int> restart) => jpeg([
  soi,
  dqt(),
  sof(width: 16),
  tables(),
  dri(1),
  sos(),
  entropy('00'),
  restart,
  entropy('00'),
  eoi,
]);
