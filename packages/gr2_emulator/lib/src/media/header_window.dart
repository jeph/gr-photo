import 'dart:typed_data';

import 'package:gr2_emulator/src/media/byte_source.dart';

/// Firmware buffer type 0x1c: 96 KiB (`FUN_a00dfdac`, `FUN_a00df846`,
/// descriptor at `0xa0112518`, consumed by `FUN_a02b831a`).
const int headerWindowSize = 0x18000;

/// The start of a file as the loader's parsers see it, with their read
/// position and byte order (the cursor that `FUN_a031bd4c` sets up and
/// `FUN_a031be34`, `FUN_a031be82`, `FUN_a031bea4`, `FUN_a031bd58` and
/// `FUN_a031be6e` work on).
///
/// \[design\] Reads outside the available window are flagged and rejected
/// by the parsers, rather than exposing stale firmware memory.
final class HeaderWindow {
  /// Wraps the first bytes of a file.
  new(this._bytes);

  /// Reads the first [headerBytes] bytes; null on failed storage.
  ///
  /// An empty file gives an empty window, so the parsers find no header
  /// and answer the 404 page: the firmware's read helper reports the
  /// requested count whenever seek and read do not fail
  /// (`FUN_a02b22e8`), and the loader parses its cleared buffer.
  static HeaderWindow? load(
    ByteSource source, {
    int headerBytes = headerWindowSize,
  }) {
    if (headerBytes < 1) {
      throw ArgumentError.value(headerBytes, 'headerBytes', 'must be positive');
    }
    try {
      return HeaderWindow(source.read(0, headerBytes));
    } on ByteSourceException {
      return null;
    }
  }

  final Uint8List _bytes;

  /// Offset of the next byte read.
  int position = 0;

  /// Whether [u16] and [u32] read the low byte first. One flag serves the
  /// whole file: each TIFF header parsed sets it ([tiffHeader]).
  bool littleEndian = false;

  /// Whether a parser attempted to read outside the available bytes.
  bool invalidRead = false;

  /// Whether the complete range is available in the header window.
  bool contains(int offset, int count) =>
      offset >= 0 && count >= 0 && offset + count <= _bytes.length;

  /// The byte at [offset], flagging unavailable reads.
  int byteAt(int offset) {
    if (contains(offset, 1)) return _bytes[offset];
    invalidRead = true;
    return 0;
  }

  /// Whether [pattern] stands at [position]; if so the position moves
  /// past it (`FUN_a031be34`).
  bool match(List<int> pattern) {
    for (var i = 0; i < pattern.length; i++) {
      if (byteAt(position + i) != pattern[i]) return false;
    }
    position += pattern.length;
    return true;
  }

  /// The next 16-bit number in the current byte order (`FUN_a031be82`).
  int u16() {
    final a = byteAt(position);
    final b = byteAt(position + 1);
    position += 2;
    return littleEndian ? b << 8 | a : a << 8 | b;
  }

  /// The next 32-bit number in the current byte order (`FUN_a031bea4`).
  int u32() {
    final a = byteAt(position);
    final b = byteAt(position + 1);
    final c = byteAt(position + 2);
    final d = byteAt(position + 3);
    position += 4;
    return littleEndian
        ? d << 24 | c << 16 | b << 8 | a
        : a << 24 | b << 16 | c << 8 | d;
  }

  /// The big-endian 32-bit number at [offset], whatever the byte order
  /// (the readers that copy tag data with `FUN_a031beda` and use it as it
  /// lies in memory).
  int rawU32(int offset) =>
      byteAt(offset) << 24 |
      byteAt(offset + 1) << 16 |
      byteAt(offset + 2) << 8 |
      byteAt(offset + 3);

  /// A TIFF header at [position]: `MM` or `II` (which sets
  /// [littleEndian]), the number 42 and the offset of the first IFD,
  /// which is returned when it is at most 0x10000; null otherwise
  /// (`FUN_a0318eaa`).
  int? tiffHeader() {
    if (match(const [0x4D, 0x4D])) {
      littleEndian = false;
    } else if (match(const [0x49, 0x49])) {
      littleEndian = true;
    } else {
      return null;
    }
    if (u16() != 0x2A) return null;
    final first = u32();
    return first <= 0x10000 ? first : null;
  }
}

/// Whether [offset] is one the loader follows: 1 to 0xFFFF
/// (`FUN_a0318e9a`).
bool isReachableOffset(int offset) => offset >= 1 && offset <= 0xFFFF;

/// The loader's reading of the IFDs of one TIFF structure: where the
/// value of each tag it knows lies (`FUN_a0318d4c` fills the tables at
/// `0xa038d474` for a JPEG and `0xa038f7ec` for a DNG; `FUN_a0318c40`,
/// `FUN_a0318c78` and `FUN_a0318cce` read them).
final class IfdWalk {
  /// Starts with no tag seen, for the TIFF header at [tiffBase] of
  /// [window].
  new(this.window, this.tiffBase);

  /// The file's first bytes.
  final HeaderWindow window;

  /// Offset of the TIFF header in the file.
  final int tiffBase;

  final Map<int, int> _valueOffsets = {};

  /// Reads the IFD at [ifdOffset] (from the TIFF header) as the IFD the
  /// firmware numbers [group], noting where the value of each of [tags]
  /// lies: in the entry itself when it fits in four bytes, else where the
  /// entry points. Returns the offset of the next IFD, or null when the
  /// IFD claims more than 100 entries, at which the loader gives up, or
  /// when its entry count, entries or next-IFD offset lie outside the
  /// window.
  ///
  /// A value's declared size is not compared with the window, as in
  /// `FUN_a0318d4c`, which only records where the value lies: a value
  /// is refused only by the readers, when a byte they use lies outside
  /// the window ([HeaderWindow.invalidRead]).
  ///
  /// The caller checks [ifdOffset] where the firmware does: with
  /// [isReachableOffset] for an offset read from a tag, not for the first
  /// IFD (at most 0x10000, [HeaderWindow.tiffHeader]) nor for the maker
  /// note's IFD eight bytes after a checked maker note (`FUN_a030fdca`,
  /// `FUN_a0311f58`).
  ///
  /// Only the low byte of an entry's type counts, as in `FUN_a0318d4c`.
  /// Types 0, 1, 2 and 7 count bytes, 3 two bytes, 4 four, 5 and 10 eight;
  /// a value of any other type is taken to be in the entry. The size is
  /// a 32-bit number, as in `FUN_a0318d4c`: a count that overflows it
  /// wraps, and a value that wraps to at most four bytes is in the entry.
  int? read(int group, int ifdOffset, Set<int> tags) {
    if (!window.contains(tiffBase + ifdOffset, 2)) return null;
    window.position = tiffBase + ifdOffset;
    final count = window.u16();
    if (count > 100 || !window.contains(window.position, count * 12 + 4)) {
      return null;
    }
    for (var i = 0; i < count; i++) {
      final tag = window.u16();
      if (!tags.contains(tag)) {
        window.position += 10;
        continue;
      }
      final type = window.u16() & 0xFF;
      final values = window.u32();
      final pointer = window.u32();
      final size =
          switch (type) {
            0 || 1 || 2 || 7 => values,
            3 => values * 2,
            4 => values * 4,
            5 || 10 => values * 8,
            _ => 0,
          } &
          0xFFFFFFFF;
      _valueOffsets[group << 16 | tag] = size < 5
          ? ifdOffset + 2 + 12 * i + 8
          : pointer;
    }
    return window.u32();
  }

  /// Where the value of [tag] of IFD [group] lies, from the TIFF header;
  /// 0 when the tag was not seen (`FUN_a0318c40`).
  int valueOffset(int group, int tag) => _valueOffsets[group << 16 | tag] ?? 0;

  /// The 32-bit number [skip] bytes into the value of [tag] of IFD
  /// [group], 0 when the tag was not seen (`FUN_a0318c78`,
  /// `FUN_a0318cce`, `FUN_a031abf6`, `FUN_a031bc20`).
  int u32Of(int group, int tag, {int skip = 0}) {
    final offset = valueOffset(group, tag);
    if (offset == 0) return 0;
    window.position = tiffBase + offset + skip;
    return window.u32();
  }

  /// The 16-bit number at the start of the value of [tag] of IFD [group],
  /// 0 when the tag was not seen (`FUN_a031abc2`).
  int u16Of(int group, int tag) {
    final offset = valueOffset(group, tag);
    if (offset == 0) return 0;
    window.position = tiffBase + offset;
    return window.u16();
  }

  /// File offset of the value of [tag] of IFD [group], or null when the
  /// tag was not seen (`FUN_a031bbb6`, which then copies nothing).
  int? fileOffsetOf(int group, int tag) {
    final offset = valueOffset(group, tag);
    return offset == 0 ? null : tiffBase + offset;
  }
}
