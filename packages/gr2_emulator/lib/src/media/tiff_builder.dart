import 'dart:typed_data';

/// One entry of a TIFF image file directory, its value already in
/// big-endian bytes.
///
/// \[found\] The camera writes its TIFF structures big-endian: the EXIF
/// writer puts `MM` (`FUN_a031a33e`, bytes at `0xa031a3e4`), and the
/// position reader uses the rationals as they lie in the file
/// (`FUN_a031b680`).
final class TiffEntry {
  new _(this.tag, this.type, this.count, this.data);

  /// An ASCII text (type 2); the closing NUL is added.
  factory ascii(int tag, String text) => TiffEntry._(
    tag,
    2,
    text.length + 1,
    Uint8List.fromList([...text.codeUnits, 0]),
  );

  /// Bytes (type 1).
  factory bytes(int tag, List<int> values) =>
      TiffEntry._(tag, 1, values.length, Uint8List.fromList(values));

  /// Untyped bytes (type 7).
  factory undefined(int tag, List<int> values) =>
      TiffEntry._(tag, 7, values.length, Uint8List.fromList(values));

  /// 16-bit numbers (type 3).
  factory shorts(int tag, List<int> values) {
    final data = ByteData(values.length * 2);
    for (var i = 0; i < values.length; i++) {
      data.setUint16(i * 2, values[i]);
    }
    return TiffEntry._(tag, 3, values.length, data.buffer.asUint8List());
  }

  /// 32-bit numbers (type 4).
  factory longs(int tag, List<int> values) =>
      TiffEntry._(tag, 4, values.length, _words(values, signed: false));

  /// Unsigned fractions (type 5) from numerator, denominator pairs.
  factory rationals(int tag, List<int> pairs) =>
      TiffEntry._(tag, 5, pairs.length ~/ 2, _words(pairs, signed: false));

  /// Signed fractions (type 10) from numerator, denominator pairs.
  factory signedRationals(int tag, List<int> pairs) =>
      TiffEntry._(tag, 10, pairs.length ~/ 2, _words(pairs, signed: true));

  /// The tag number.
  final int tag;

  /// The TIFF type number.
  final int type;

  /// The number of values.
  final int count;

  /// The values, big-endian.
  final Uint8List data;

  static Uint8List _words(List<int> values, {required bool signed}) {
    final data = ByteData(values.length * 4);
    for (var i = 0; i < values.length; i++) {
      if (signed) {
        data.setInt32(i * 4, values[i]);
      } else {
        data.setUint32(i * 4, values[i]);
      }
    }
    return data.buffer.asUint8List();
  }
}

/// A directory to be written: its entries in tag order.
final class TiffDirectory {
  /// Sorts [entries] by tag, as TIFF asks.
  new(List<TiffEntry> entries)
    : entries = [...entries]..sort((a, b) => a.tag.compareTo(b.tag));

  /// The entries, by rising tag number.
  final List<TiffEntry> entries;

  /// Bytes the directory takes with the values that do not fit in their
  /// entries, each of those padded to an even length.
  int get size {
    var total = 2 + 12 * entries.length + 4;
    for (final entry in entries) {
      if (entry.data.length > 4) total += entry.data.length + 1 & ~1;
    }
    return total;
  }

  /// The directory as it lies at [offset] from the TIFF header, [size]
  /// bytes: the count, the entries, the offset of the [next] directory
  /// (0 for none) and the values that did not fit.
  Uint8List encode({required int offset, int next = 0}) {
    final out = Uint8List(size);
    final view = ByteData.sublistView(out)..setUint16(0, entries.length);
    var overflow = 2 + 12 * entries.length + 4;
    for (var i = 0; i < entries.length; i++) {
      final entry = entries[i];
      final at = 2 + 12 * i;
      view
        ..setUint16(at, entry.tag)
        ..setUint16(at + 2, entry.type)
        ..setUint32(at + 4, entry.count);
      if (entry.data.length <= 4) {
        out.setRange(at + 8, at + 8 + entry.data.length, entry.data);
      } else {
        view.setUint32(at + 8, offset + overflow);
        out.setRange(overflow, overflow + entry.data.length, entry.data);
        overflow += entry.data.length + 1 & ~1;
      }
    }
    view.setUint32(2 + 12 * entries.length, next);
    return out;
  }
}

/// The eight bytes of a big-endian TIFF header whose first directory is
/// at offset 8.
Uint8List tiffHeader() {
  final out = Uint8List(8);
  ByteData.sublistView(out)
    ..setUint16(0, 0x4D4D)
    ..setUint16(2, 42)
    ..setUint32(4, 8);
  return out;
}
