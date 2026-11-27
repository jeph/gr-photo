import 'dart:typed_data';

import 'package:gr2_emulator/src/media/media.dart';
import 'package:test/test.dart';

/// A little-endian EXIF JPEG whose APP1 length field is 12, so the
/// segment walk starts at file offset 16, inside the TIFF header: on the
/// low half of the IFD0 offset 0xDBFF, which reads as a DQT marker.
Uint8List _shortApp1() {
  const tiffBase = 12;
  const ifd0 = 0xDBFF;
  const ifd1 = ifd0 + 18;
  const exif = ifd1 + 6;
  final out = Uint8List(tiffBase + exif + 18 + 2);
  final data = ByteData.sublistView(out)
    ..setUint16(0, 0xFFD8)
    ..setUint16(2, 0xFFE1)
    ..setUint16(4, 12);
  out.setRange(6, 12, const [0x45, 0x78, 0x69, 0x66, 0, 0]);
  data
    ..setUint16(tiffBase, 0x4949)
    ..setUint16(tiffBase + 2, 42, Endian.little)
    ..setUint32(tiffBase + 4, ifd0, Endian.little)
    // IFD0: the EXIF IFD pointer, then IFD1.
    ..setUint16(tiffBase + ifd0, 1, Endian.little)
    ..setUint16(tiffBase + ifd0 + 2, Tag.exifIfd, Endian.little)
    ..setUint16(tiffBase + ifd0 + 4, 4, Endian.little)
    ..setUint32(tiffBase + ifd0 + 6, 1, Endian.little)
    ..setUint32(tiffBase + ifd0 + 10, exif, Endian.little)
    ..setUint32(tiffBase + ifd0 + 14, ifd1, Endian.little)
    // IFD1 without entries.
    ..setUint16(tiffBase + ifd1, 0, Endian.little)
    ..setUint32(tiffBase + ifd1 + 2, 0, Endian.little)
    // The EXIF IFD: a four-byte maker note that is not Ricoh's.
    ..setUint16(tiffBase + exif, 1, Endian.little)
    ..setUint16(tiffBase + exif + 2, Tag.makerNote, Endian.little)
    ..setUint16(tiffBase + exif + 4, 7, Endian.little)
    ..setUint32(tiffBase + exif + 6, 4, Endian.little)
    ..setUint32(tiffBase + exif + 10, 0x58585858)
    ..setUint32(tiffBase + exif + 14, 0, Endian.little)
    ..setUint16(out.length - 2, 0xFFD9);
  return out;
}

/// A big-endian EXIF JPEG whose APP1 holds IFD0 (the EXIF IFD pointer),
/// an empty IFD1 and an EXIF IFD with a four-byte maker note that is not
/// Ricoh's, followed by [segments], a DQT and EOI.
Uint8List _withSegments(List<int> segments) {
  const tiffBase = 12;
  const ifd0 = 8;
  const ifd1 = ifd0 + 18;
  const exif = ifd1 + 6;
  const tiffLength = exif + 18;
  final app1 = Uint8List(tiffBase + tiffLength);
  final data = ByteData.sublistView(app1)
    ..setUint16(0, 0xFFD8)
    ..setUint16(2, 0xFFE1)
    ..setUint16(4, 2 + 6 + tiffLength);
  app1.setRange(6, 12, const [0x45, 0x78, 0x69, 0x66, 0, 0]);
  data
    ..setUint16(tiffBase, 0x4D4D)
    ..setUint16(tiffBase + 2, 42)
    ..setUint32(tiffBase + 4, ifd0)
    ..setUint16(tiffBase + ifd0, 1)
    ..setUint16(tiffBase + ifd0 + 2, Tag.exifIfd)
    ..setUint16(tiffBase + ifd0 + 4, 4)
    ..setUint32(tiffBase + ifd0 + 6, 1)
    ..setUint32(tiffBase + ifd0 + 10, exif)
    ..setUint32(tiffBase + ifd0 + 14, ifd1)
    ..setUint16(tiffBase + ifd1, 0)
    ..setUint32(tiffBase + ifd1 + 2, 0)
    ..setUint16(tiffBase + exif, 1)
    ..setUint16(tiffBase + exif + 2, Tag.makerNote)
    ..setUint16(tiffBase + exif + 4, 7)
    ..setUint32(tiffBase + exif + 6, 4)
    ..setUint32(tiffBase + exif + 10, 0x58585858)
    ..setUint32(tiffBase + exif + 14, 0);
  return Uint8List.fromList([
    ...app1,
    ...segments,
    0xFF, 0xDB, 0x00, 0x43, ...List.filled(0x41, 1), //
    0xFF, 0xD9,
  ]);
}

/// [count] empty APP3 segments.
List<int> _app3(int count) => [
  for (var i = 0; i < count; i++) ...const [0xFF, 0xE3, 0x00, 0x02],
];

MediaFailure? _walkFailure(List<int> segments) =>
    CameraJpegHeader.parse(MemoryByteSource(_withSegments(segments)))
        .failureOrNull;

void main() {
  test('an APP1 length below 16 is not refused (FUN_a030fc88)', () {
    final jpeg = _shortApp1();
    expect(jpeg.sublist(16, 18), [0xFF, 0xDB]);
    final header = CameraJpegHeader.parse(MemoryByteSource(jpeg));
    expect(header.failureOrNull, isNull);
    expect(header.valueOrNull!.app1Length, 12);
    expect(header.valueOrNull!.viewSize, 0);
    expect(readJpegMetadata(MemoryByteSource(jpeg)).failureOrNull, isNull);
  });

  test("a maker note that is not Ricoh's drops the MPF view", () {
    for (final (maker, viewed) in [
      (MakerNoteKind.ricoh, true),
      (MakerNoteKind.other, false),
    ]) {
      final source = MemoryByteSource(
        generateJpegFile(
          fileName: 'R0010001.JPG',
          fields: ExifFields(
            width: 96,
            height: 64,
            dateTime: DateTime.utc(2026, 11, 20),
            makerNote: maker,
          ),
          options: const MediaOptions(viewLongEdge: 48),
        ),
      );
      final header = CameraJpegHeader.parse(source).valueOrNull!;
      // Both files carry the MPF index: its view offset is read.
      expect(header.viewOffset, isPositive, reason: '$maker');
      expect(header.viewSize > 0, viewed, reason: '$maker');
      expect(
        locateView(source).failureOrNull,
        viewed ? isNull : MediaFailure.empty,
        reason: '$maker',
      );
    }
  });

  group('the segment walk after APP1 (FUN_a030fc88)', () {
    test('skips nine other segments to a DQT', () {
      expect(_walkFailure(_app3(9)), isNull);
    });

    test('fails on a segment that does not start with 0xFF', () {
      expect(
        _walkFailure(const [0x12, 0xE3, 0x00, 0x02]),
        MediaFailure.segmentWalk,
      );
    });

    test('fails after ten segments without an APP2 or a DQT', () {
      expect(_walkFailure(_app3(10)), MediaFailure.segmentWalk);
    });

    test('fails on an MPF APP2 whose TIFF header does not parse', () {
      expect(
        _walkFailure(const [
          0xFF, 0xE2, 0x00, 0x0E, 0x4D, 0x50, 0x46, 0x00, //
          0x58, 0x58, 0x00, 0x2A, 0x00, 0x00, 0x00, 0x08,
        ]),
        MediaFailure.segmentWalk,
      );
    });
  });
}
