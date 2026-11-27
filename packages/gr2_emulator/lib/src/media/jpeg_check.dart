import 'dart:typed_data';

/// \[design\] Whether [bytes] are a complete sequential Huffman JPEG
/// (baseline or extended, SOF0 or SOF1) with 8-bit samples that a
/// decoder can read to the end: start-of-image, in-bounds marker
/// segments, one frame with
/// nonzero dimensions inside libjpeg-turbo 3.2.1's limits (at most
/// 65500 pixels each way, sampling factors that divide the largest
/// factor) with one or three components, the quantization and Huffman tables
/// every scan uses, every frame component coded in exactly one scan,
/// every scan's
/// entropy-coded data decoding to exactly its blocks (restart markers in
/// order), then end-of-image. Table selectors, coefficient magnitudes and
/// table precision follow ITU-T T.81 for the frame's process. Markers
/// between segments are handled as libjpeg-turbo's `read_markers` does:
/// APPn, COM and DNL segments are skipped, DAC is checked and ignored,
/// stray RSTn and TEM are ignored, and other markers are refused.
///
/// The firmware's loader hands out any declared span; the directory
/// import uses this check to decide whether an embedded picture can be
/// served or needs a fallback (research/protocol/gr2-emulator.md §2).
/// Progressive, lossless and arithmetic-coded pictures are refused.
bool isDecodableJpeg(Uint8List bytes) {
  try {
    return _JpegCheck(bytes).run();
  } on _Invalid {
    return false;
  }
}

final class _Invalid implements Exception {
  const new();
}

final class _Component {
  new(this.id, this.h, this.v, this.table);
  final int id;
  final int h;
  final int v;
  final int table;
}

/// Canonical Huffman table: per code length, the largest code and the
/// index of its first value.
final class _Huffman {
  factory canonical(Uint8List counts, Uint8List values) {
    final maxCode = Int32List(18)..fillRange(0, 18, -1);
    final first = Int32List(17);
    final firstIndex = Int32List(17);
    var code = 0;
    var index = 0;
    for (var length = 1; length <= 16; length++) {
      final count = counts[length - 1];
      first[length] = code;
      firstIndex[length] = index;
      if (count > 0) {
        code += count;
        // The all-ones code of each length is reserved (T.81 Annex C).
        if (code >= 1 << length) throw const _Invalid();
        maxCode[length] = code - 1;
        index += count;
      }
      code <<= 1;
    }
    return _Huffman._(maxCode, first, firstIndex, values);
  }

  new _(this.maxCode, this.first, this.firstIndex, this.values);
  final Int32List maxCode;
  final Int32List first;
  final Int32List firstIndex;
  final Uint8List values;
}

final class _JpegCheck {
  new(this.bytes);
  final Uint8List bytes;
  int position = 0;

  /// Defined quantization tables: identifier to element precision.
  final quantization = <int, int>{};
  final dc = <int, _Huffman>{};
  final ac = <int, _Huffman>{};
  List<_Component>? components;
  final coded = <_Component>{};
  bool baseline = false;
  int width = 0;
  int height = 0;
  int restartInterval = 0;
  bool scanned = false;

  // Entropy-coded bit reader.
  int bitBuffer = 0;
  int bitCount = 0;

  bool run() {
    // The file starts with exactly FF D8, as libjpeg requires; fill
    // bytes are allowed only before later markers.
    if (bytes.length < 4 || bytes[0] != 0xff || bytes[1] != 0xd8) {
      return false;
    }
    position = 2;
    while (true) {
      final marker = nextMarker(skipStray: true);
      switch (marker) {
        case 0xd9:
          return scanned && coded.length == components!.length;
        case 0x01 || >= 0xd0 && <= 0xd7:
          // Parameterless TEM and stray RSTn are ignored.
          continue;
        case 0xd8:
          throw const _Invalid();
      }
      final length = u16(position);
      if (length < 2 || position + length > bytes.length) {
        throw const _Invalid();
      }
      final body = position + 2;
      final end = position + length;
      switch (marker) {
        case 0xdb:
          readQuantization(body, end);
        case 0xc4:
          readHuffman(body, end);
        case 0xc0 || 0xc1:
          baseline = marker == 0xc0;
          readFrame(body, end);
        case 0xdd:
          if (length != 4) throw const _Invalid();
          restartInterval = u16(body);
        case 0xda:
          position = end;
          readScan(body, end);
          continue;
        case 0xcc:
          readArithmeticConditioning(body, end);
        case >= 0xe0 && <= 0xef || 0xfe || 0xdc:
          // APPn and COM; DNL is ignored as libjpeg ignores it.
          break;
        default:
          // Other SOFn, JPG, DHP, EXP, JPGn and reserved markers.
          throw const _Invalid();
      }
      position = end;
    }
  }

  /// A DAC segment: unused by Huffman coding, but its entries must be
  /// valid (index below 32, DC lower bound at most the upper bound).
  void readArithmeticConditioning(int start, int end) {
    if ((end - start).isOdd) throw const _Invalid();
    for (var at = start; at < end; at += 2) {
      final index = bytes[at];
      final value = bytes[at + 1];
      if (index >= 32 || index < 16 && value & 15 > value >> 4) {
        throw const _Invalid();
      }
    }
  }

  int u16(int at) {
    if (at + 2 > bytes.length) throw const _Invalid();
    return bytes[at] << 8 | bytes[at + 1];
  }

  /// The next marker code, skipping fill bytes. Between segments,
  /// [skipStray] also skips other bytes and FF 00 pairs, as libjpeg-turbo's
  /// `next_marker` does with a warning; at a restart boundary anything
  /// else is invalid.
  int nextMarker({bool skipStray = false}) {
    while (true) {
      if (position >= bytes.length) throw const _Invalid();
      if (bytes[position] != 0xff) {
        if (!skipStray) throw const _Invalid();
        position++;
        continue;
      }
      while (position < bytes.length && bytes[position] == 0xff) {
        position++;
      }
      if (position >= bytes.length) throw const _Invalid();
      final marker = bytes[position++];
      if (marker != 0) return marker;
      if (!skipStray) throw const _Invalid();
    }
  }

  void readQuantization(int start, int end) {
    var at = start;
    while (at < end) {
      final precision = bytes[at] >> 4;
      final id = bytes[at] & 15;
      if (precision > 1 || id > 3) throw const _Invalid();
      at += 1 + 64 * (precision + 1);
      quantization[id] = precision;
    }
    if (at != end) throw const _Invalid();
  }

  void readHuffman(int start, int end) {
    var at = start;
    while (at < end) {
      if (at + 17 > end) throw const _Invalid();
      final kind = bytes[at] >> 4;
      final id = bytes[at] & 15;
      if (kind > 1 || id > 3) throw const _Invalid();
      final counts = Uint8List.sublistView(bytes, at + 1, at + 17);
      final total = counts.fold(0, (sum, count) => sum + count);
      if (total == 0 || total > 256 || at + 17 + total > end) {
        throw const _Invalid();
      }
      final values = Uint8List.sublistView(bytes, at + 17, at + 17 + total);
      (kind == 0 ? dc : ac)[id] = _Huffman.canonical(counts, values);
      at += 17 + total;
    }
  }

  void readFrame(int at, int end) {
    if (components != null || at + 6 > end) throw const _Invalid();
    height = u16(at + 1);
    width = u16(at + 3);
    final count = bytes[at + 5];
    // 8-bit samples only: extended sequential also allows 12-bit ones,
    // but libjpeg-turbo 3.2.1 reads those only through its separate
    // 12-bit API (jpeg_read_scanlines raises JERR_BAD_PRECISION), which
    // the app's image decoders do not use.
    if (bytes[at] != 8) throw const _Invalid();
    if (width == 0 || height == 0) throw const _Invalid();
    // libjpeg-turbo 3.2.1's initial_setup refuses dimensions above
    // JPEG_MAX_DIMENSION (65500).
    if (width > 65500 || height > 65500) throw const _Invalid();
    // Grayscale or YCbCr/RGB only: default_decompress_parms gives two
    // components no colour space (JCS_UNKNOWN), which TurboJPEG, Skia and
    // ImageIO refuse, and four (CMYK or YCCK) decode only to CMYK or their
    // own colour space, never to grayscale or RGB.
    if (count != 1 && count != 3) throw const _Invalid();
    if (at + 6 + 3 * count != end) throw const _Invalid();
    components = [
      for (var i = 0; i < count; i++)
        _Component(
          bytes[at + 6 + 3 * i],
          bytes[at + 7 + 3 * i] >> 4,
          bytes[at + 7 + 3 * i] & 15,
          bytes[at + 8 + 3 * i],
        ),
    ];
    for (final c in components!) {
      if (c.h < 1 || c.h > 4 || c.v < 1 || c.v > 4 || c.table > 3) {
        throw const _Invalid();
      }
    }
    // jinit_upsampler only expands a component by an integer ratio to
    // the largest factor; anything else is "Fractional sampling not
    // implemented yet".
    final hMax = components!.fold(1, (m, c) => c.h > m ? c.h : m);
    final vMax = components!.fold(1, (m, c) => c.v > m ? c.v : m);
    if (components!.any((c) => hMax % c.h != 0 || vMax % c.v != 0)) {
      throw const _Invalid();
    }
  }

  void readScan(int at, int end) {
    final frame = components;
    if (frame == null || at >= end) throw const _Invalid();
    final count = bytes[at];
    if (count < 1 || count > 4 || at + 1 + 2 * count + 3 != end) {
      throw const _Invalid();
    }
    final selected = <_Component>[];
    final tableLimit = baseline ? 1 : 3;
    final dcTables = <_Huffman>[];
    final acTables = <_Huffman>[];
    for (var i = 0; i < count; i++) {
      final id = bytes[at + 1 + 2 * i];
      final tables = bytes[at + 2 + 2 * i];
      final index = frame.indexWhere((c) => c.id == id);
      final dcTable = dc[tables >> 4];
      final acTable = ac[tables & 15];
      // Scan components follow frame order and are coded only once.
      if (index < 0 ||
          (selected.isNotEmpty && index <= frame.indexOf(selected.last)) ||
          coded.contains(frame[index]) ||
          tables >> 4 > tableLimit ||
          tables & 15 > tableLimit ||
          dcTable == null ||
          acTable == null ||
          // Every DC symbol is a size category of at most 15, used or
          // not, as libjpeg checks; decoded sizes meet the 8-bit limit.
          dcTable.values.any((size) => size > 15)) {
        throw const _Invalid();
      }
      final component = frame[index];
      // Baseline needs 8-bit quantization tables; extended sequential
      // allows 16-bit tables with 8-bit samples, as libjpeg writes them.
      final tablePrecision = quantization[component.table];
      if (tablePrecision == null || tablePrecision > 0 && baseline) {
        throw const _Invalid();
      }
      selected.add(component);
      dcTables.add(dcTable);
      acTables.add(acTable);
    }
    final spectral = at + 1 + 2 * count;
    if (bytes[spectral] != 0 ||
        bytes[spectral + 1] != 63 ||
        bytes[spectral + 2] != 0) {
      throw const _Invalid();
    }
    final hMax = frame.fold(1, (m, c) => c.h > m ? c.h : m);
    final vMax = frame.fold(1, (m, c) => c.v > m ? c.v : m);
    final int mcus;
    final List<int> blocksPerMcu;
    if (count == 1) {
      final c = selected.single;
      final columns = ((width * c.h + hMax - 1) ~/ hMax + 7) ~/ 8;
      final rows = ((height * c.v + vMax - 1) ~/ vMax + 7) ~/ 8;
      mcus = columns * rows;
      blocksPerMcu = [1];
    } else {
      mcus =
          ((width + 8 * hMax - 1) ~/ (8 * hMax)) *
          ((height + 8 * vMax - 1) ~/ (8 * vMax));
      blocksPerMcu = [for (final c in selected) c.h * c.v];
      // At most ten blocks in an interleaved MCU (T.81 B.2.3).
      if (blocksPerMcu.fold(0, (sum, n) => sum + n) > 10) {
        throw const _Invalid();
      }
    }
    bitBuffer = 0;
    bitCount = 0;
    for (var mcu = 0; mcu < mcus; mcu++) {
      if (restartInterval > 0 && mcu > 0 && mcu % restartInterval == 0) {
        expectRestart((mcu ~/ restartInterval - 1) & 7);
      }
      for (var i = 0; i < count; i++) {
        for (var block = 0; block < blocksPerMcu[i]; block++) {
          decodeBlock(dcTables[i], acTables[i]);
        }
      }
    }
    // The remaining bits are padding; the next marker follows.
    bitCount = 0;
    coded.addAll(selected);
    scanned = true;
  }

  void expectRestart(int index) {
    bitBuffer = 0;
    bitCount = 0;
    // Fill bytes may precede any marker (T.81 B.1.1.2).
    if (nextMarker() != 0xd0 + index) throw const _Invalid();
  }

  int bit() {
    if (bitCount == 0) {
      if (position >= bytes.length) throw const _Invalid();
      final byte = bytes[position];
      if (byte == 0xff) {
        if (position + 1 >= bytes.length || bytes[position + 1] != 0) {
          // A marker inside the scan: the data ends early.
          throw const _Invalid();
        }
        position += 2;
      } else {
        position++;
      }
      bitBuffer = byte;
      bitCount = 8;
    }
    bitCount--;
    return bitBuffer >> bitCount & 1;
  }

  int bits(int count) {
    var value = 0;
    for (var i = 0; i < count; i++) {
      value = value << 1 | bit();
    }
    return value;
  }

  int decode(_Huffman table) {
    var code = 0;
    for (var length = 1; length <= 16; length++) {
      code = code << 1 | bit();
      if (code <= table.maxCode[length]) {
        return table.values[table.firstIndex[length] +
            code -
            table.first[length]];
      }
    }
    throw const _Invalid();
  }

  void decodeBlock(_Huffman dcTable, _Huffman acTable) {
    // Magnitude categories for 8-bit samples: at most 11 (DC) and 10 (AC)
    // (T.81 F.1.2).
    const limit = 10;
    final size = decode(dcTable);
    if (size > limit + 1) throw const _Invalid();
    bits(size);
    var k = 1;
    while (k < 64) {
      final symbol = decode(acTable);
      final run = symbol >> 4;
      final magnitude = symbol & 15;
      if (magnitude == 0) {
        if (run == 0) return;
        // Only EOB and ZRL have a zero magnitude.
        if (run != 15) throw const _Invalid();
        k += 16;
        continue;
      }
      k += run;
      if (k > 63 || magnitude > limit) throw const _Invalid();
      bits(magnitude);
      k++;
    }
    if (k > 64) throw const _Invalid();
  }
}
