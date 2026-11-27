import 'dart:typed_data';

import 'package:gr2_emulator/src/media/byte_source.dart';
import 'package:gr2_emulator/src/media/jpeg_header.dart';
import 'package:gr2_emulator/src/media/media_result.dart';
import 'package:gr2_emulator/src/media/metadata_reader.dart';
import 'package:gr2_emulator/src/media/shot_metadata.dart';
import 'package:gr2_emulator/src/media/tiff_builder.dart';

/// The maker text the firmware's EXIF writer uses (text at `0xa030e7a0`).
const String cameraMake = 'RICOH IMAGING COMPANY, LTD.';

/// The model text of the camera (text at `0xa00dd320`).
const String cameraModel = 'GR II';

/// What a generated file carries as its maker note.
enum MakerNoteKind {
  /// `Ricoh`, three NULs and an IFD without entries: what the loader
  /// asks of the camera's own files (`FUN_a030fdca`, `FUN_a0311f58`).
  /// \[design\] The camera's notes hold many entries; none of them
  /// reaches the web API.
  ricoh,

  /// A note of another maker. The loader then gives a JPEG no `view`
  /// (size 0, the connection is closed); a DNG is not affected.
  other,

  /// No maker note. The loader then refuses the file for `view`, `thumb`
  /// and `/info` alike (the 404 page).
  none,
}

/// A position for the GPS IFD, in signed decimal degrees: north and east
/// are positive.
final class ExifPosition {
  /// Creates the position.
  const new(this.latitude, this.longitude);

  /// Degrees north of the equator.
  final double latitude;

  /// Degrees east of Greenwich.
  final double longitude;
}

/// The metadata of a generated picture, in the terms of its EXIF tags.
final class ExifFields {
  /// Creates the fields; the defaults are a plain daylight exposure.
  const new({
    required this.width,
    required this.height,
    required this.dateTime,
    this.orientation = 1,
    this.exposureNumerator = 1,
    this.exposureDenominator = 250,
    this.fNumberTenths = 28,
    this.iso = 100,
    this.biasTenths = 0,
    this.position,
    this.makerNote = MakerNoteKind.ricoh,
  });

  /// PixelXDimension, and ImageWidth of a DNG's raw image.
  final int width;

  /// PixelYDimension, and ImageLength of a DNG's raw image.
  final int height;

  /// DateTime, DateTimeOriginal and DateTimeDigitized; its fields are
  /// written as they are, without a time zone.
  final DateTime dateTime;

  /// Orientation: 1 upright, 6 and 8 for the two portrait turns, 3 for
  /// upside down.
  final int orientation;

  /// Numerator of ExposureTime in seconds.
  final int exposureNumerator;

  /// Denominator of ExposureTime.
  final int exposureDenominator;

  /// FNumber × 10, written as that number over 10.
  final int fNumberTenths;

  /// ISOSpeedRatings.
  final int iso;

  /// ExposureBiasValue × 10, written as that number over 10.
  ///
  /// \[design\] Which fraction the camera writes is not known. With a
  /// denominator of 10 the firmware's reader, which works in tenths,
  /// gives the number back; with thirds it would not (-2/3 reads as
  /// -0.5).
  final int biasTenths;

  /// The position, or null for a file without GPS IFD.
  final ExifPosition? position;

  /// The maker note to write.
  final MakerNoteKind makerNote;

  /// `YYYY:MM:DD HH:MM:SS`, the form of the EXIF date tags.
  String get dateTimeText {
    String two(int n) => n.toString().padLeft(2, '0');
    final d = dateTime;
    return '${d.year.toString().padLeft(4, '0')}:${two(d.month)}:'
        '${two(d.day)} ${two(d.hour)}:${two(d.minute)}:${two(d.second)}';
  }
}

/// The entries of an EXIF IFD for [fields] (ExposureTime, FNumber, ISO,
/// the dates, ExposureBiasValue, the maker note), shared by the JPEG and
/// the DNG builder. [withPixelSize] adds the tags a JPEG has and a DNG
/// has not.
List<TiffEntry> exifIfdEntries(
  ExifFields fields, {
  required bool withPixelSize,
}) => [
  TiffEntry.rationals(Tag.exposureTime, [
    fields.exposureNumerator,
    fields.exposureDenominator,
  ]),
  TiffEntry.rationals(Tag.fNumber, [fields.fNumberTenths, 10]),
  TiffEntry.shorts(Tag.iso, [fields.iso]),
  TiffEntry.undefined(0x9000, '0230'.codeUnits),
  TiffEntry.ascii(Tag.dateTimeOriginal, fields.dateTimeText),
  TiffEntry.ascii(0x9004, fields.dateTimeText),
  TiffEntry.signedRationals(Tag.exposureBias, [fields.biasTenths, 10]),
  switch (fields.makerNote) {
    // The IFD after the head: no entries, no next IFD.
    MakerNoteKind.ricoh => TiffEntry.undefined(Tag.makerNote, [
      ...ricohMakerNoteHead,
      0, 0, 0, 0, 0, 0, //
    ]),
    MakerNoteKind.other => TiffEntry.undefined(
      Tag.makerNote,
      'EMULATOR\u0000\u0000\u0000\u0000\u0000\u0000'.codeUnits,
    ),
    MakerNoteKind.none => null,
  },
  if (withPixelSize) ...[
    TiffEntry.undefined(0x9101, const [1, 2, 3, 0]),
    TiffEntry.undefined(0xA000, '0100'.codeUnits),
    TiffEntry.shorts(0xA001, const [1]),
    TiffEntry.longs(Tag.pixelXDimension, [fields.width]),
    TiffEntry.longs(Tag.pixelYDimension, [fields.height]),
  ],
].nonNulls.toList();

/// The entries of a GPS IFD for [position]: version, the two hemisphere
/// letters and the two coordinates as degrees, minutes and seconds.
///
/// \[design\] Degrees and minutes are whole numbers over 1 and the
/// seconds hundredths over 100; which fractions the camera writes is not
/// known.
List<TiffEntry> gpsIfdEntries(ExifPosition position) => [
  TiffEntry.bytes(0x0000, const [2, 3, 0, 0]),
  TiffEntry.ascii(Tag.gpsLatitudeRef, position.latitude < 0 ? 'S' : 'N'),
  TiffEntry.rationals(Tag.gpsLatitude, _sexagesimal(position.latitude)),
  TiffEntry.ascii(Tag.gpsLongitudeRef, position.longitude < 0 ? 'W' : 'E'),
  TiffEntry.rationals(Tag.gpsLongitude, _sexagesimal(position.longitude)),
];

List<int> _sexagesimal(double degrees) {
  final hundredths = (degrees.abs() * 360000).round();
  return [
    hundredths ~/ 360000,
    1,
    hundredths ~/ 6000 % 60,
    1,
    hundredths % 6000,
    100,
  ];
}

/// The APP1 segment of a camera JPEG for [fields], from its marker to
/// its last byte: `Exif`, a big-endian TIFF header, IFD0 (make, model,
/// orientation, resolution, date, the pointers), the EXIF IFD
/// ([exifIfdEntries]), the GPS IFD when there is a position, and IFD1
/// with [thumbnail], a JPEG, when one is given.
///
/// IFD1 is written even without a thumbnail, because the loader refuses
/// a file that has none (`FUN_a030fdca`); `thumb` then has length 0.
/// Given [fileLength] instead of a thumbnail, IFD1 has that
/// JPEGInterchangeFormatLength and no JPEGInterchangeFormat, so the
/// loader sends [fileLength] bytes from file offset 0 ([locateThumbnail]).
///
/// Throws an [ArgumentError] when the segment would pass 65535 bytes
/// ([exifThumbnailRoom]), the most a JPEG segment holds and the reach of
/// the loader's offsets.
Uint8List buildExifApp1(
  ExifFields fields, {
  Uint8List? thumbnail,
  int? fileLength,
}) {
  final tiff = _exifTiff(fields, thumbnail: thumbnail, fileLength: fileLength);
  final length = 2 + 6 + tiff.length;
  if (length > 0xFFFF) {
    throw ArgumentError.value(
      thumbnail?.length,
      'thumbnail',
      'the APP1 segment would be $length bytes, more than 65535',
    );
  }
  return (BytesBuilder()
        ..add([0xFF, 0xE1, length >> 8, length & 0xFF])
        ..add(const [0x45, 0x78, 0x69, 0x66, 0, 0])
        ..add(tiff))
      .takeBytes();
}

/// The most bytes a thumbnail can take in [buildExifApp1] for [fields]:
/// what the 65535-byte segment length leaves after `Exif`, the TIFF
/// header and the IFDs (research/protocol/gr2-http-api.md §6.3).
int exifThumbnailRoom(ExifFields fields) =>
    0xFFFF - 2 - 6 - _exifTiff(fields, thumbnail: Uint8List(0)).length;

Uint8List _exifTiff(
  ExifFields fields, {
  Uint8List? thumbnail,
  int? fileLength,
}) {
  final position = fields.position;
  final exif = TiffDirectory(exifIfdEntries(fields, withPixelSize: true));
  final gps = position == null ? null : TiffDirectory(gpsIfdEntries(position));

  TiffDirectory base(int exifAt, int gpsAt) => TiffDirectory([
    TiffEntry.ascii(0x010F, cameraMake),
    TiffEntry.ascii(Tag.model, cameraModel),
    TiffEntry.shorts(Tag.orientation, [fields.orientation]),
    TiffEntry.rationals(0x011A, const [72, 1]),
    TiffEntry.rationals(0x011B, const [72, 1]),
    TiffEntry.shorts(0x0128, const [2]),
    TiffEntry.ascii(0x0132, fields.dateTimeText),
    TiffEntry.shorts(0x0213, const [2]),
    TiffEntry.longs(Tag.exifIfd, [exifAt]),
    if (gps != null) TiffEntry.longs(Tag.gpsIfd, [gpsAt]),
  ]);
  TiffDirectory first(int thumbnailAt) => TiffDirectory([
    TiffEntry.shorts(0x0103, const [6]),
    TiffEntry.rationals(0x011A, const [72, 1]),
    TiffEntry.rationals(0x011B, const [72, 1]),
    TiffEntry.shorts(0x0128, const [2]),
    if (thumbnail != null) ...[
      TiffEntry.longs(Tag.thumbnailOffset, [thumbnailAt]),
      TiffEntry.longs(Tag.thumbnailLength, [thumbnail.length]),
    ] else if (fileLength != null)
      TiffEntry.longs(Tag.thumbnailLength, [fileLength]),
  ]);

  const baseAt = 8;
  final exifAt = baseAt + base(0, 0).size;
  final gpsAt = exifAt + exif.size;
  final firstAt = gpsAt + (gps?.size ?? 0);
  final thumbnailAt = firstAt + first(0).size;
  final tiff = BytesBuilder()
    ..add(tiffHeader())
    ..add(base(exifAt, gpsAt).encode(offset: baseAt, next: firstAt))
    ..add(exif.encode(offset: exifAt));
  if (gps != null) tiff.add(gps.encode(offset: gpsAt));
  tiff.add(first(thumbnailAt).encode(offset: firstAt));
  if (thumbnail != null) tiff.add(thumbnail);
  return tiff.takeBytes();
}

/// The metadata `/info` is built from, read from the JPEG [source] as
/// the loader's `LoadJPGMeta` does (research/protocol/gr2-http-api.md
/// §6.5; `FUN_a02b831a` with `FUN_a030ffe8`).
///
/// A file the parser refuses fails with the 404 page
/// ([CameraJpegHeader.parse]).
/// \[design\] A metadata callback that reads beyond the available header
/// bytes fails with [MediaFailure.ifd]; stale memory is not emulated.
MediaResult<ShotMetadata> readJpegMetadata(ByteSource source) {
  final parsed = CameraJpegHeader.parse(source);
  final header = parsed.valueOrNull;
  if (header == null) return MediaFailed(parsed.failureOrNull!);
  final metadata = readShotMetadata(
    header.walk,
    baseGroup: JpegIfd.base,
    exifGroup: JpegIfd.exif,
    gpsGroup: JpegIfd.gps,
    sizeGroup: JpegIfd.exif,
    widthTag: Tag.pixelXDimension,
    heightTag: Tag.pixelYDimension,
  );
  if (header.walk.window.invalidRead) {
    return const MediaFailed(MediaFailure.ifd);
  }
  return MediaFound(metadata);
}

/// Where the EXIF thumbnail of the JPEG [source] lies, as the loader's
/// `LoadJPGThumb` finds it (research/protocol/gr2-http-api.md §6.3;
/// `FUN_a02b7d78`, `FUN_a030fb50`, `FUN_a030fb74`).
///
/// The length is JPEGInterchangeFormatLength of IFD1. The offset is
/// JPEGInterchangeFormat counted from the TIFF header when that number
/// is 1 to 0xFFFF; for any other number the firmware uses file offset 0,
/// so it would send the start of the file.
///
/// Fails with [MediaFailure.empty] when the length is 0 or the tag is
/// missing, and as [CameraJpegHeader.parse] does.
MediaResult<ByteSpan> locateThumbnail(ByteSource source) {
  final parsed = CameraJpegHeader.parse(source);
  final header = parsed.valueOrNull;
  if (header == null) return MediaFailed(parsed.failureOrNull!);
  final walk = header.walk;
  final length = walk.u32Of(JpegIfd.thumbnail, Tag.thumbnailLength);
  final offset = walk.u32Of(JpegIfd.thumbnail, Tag.thumbnailOffset);
  if (walk.window.invalidRead) return const MediaFailed(MediaFailure.ifd);
  if (length == 0) return const MediaFailed(MediaFailure.empty);
  return MediaFound(
    ByteSpan(
      offset >= 1 && offset <= 0xFFFF ? walk.tiffBase + offset : 0,
      length,
    ),
  );
}
