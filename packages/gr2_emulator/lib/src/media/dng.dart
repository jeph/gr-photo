import 'dart:typed_data';

import 'package:gr2_emulator/src/media/byte_source.dart';
import 'package:gr2_emulator/src/media/exif.dart';
import 'package:gr2_emulator/src/media/header_window.dart';
import 'package:gr2_emulator/src/media/media_result.dart';
import 'package:gr2_emulator/src/media/metadata_reader.dart';
import 'package:gr2_emulator/src/media/raster.dart';
import 'package:gr2_emulator/src/media/shot_metadata.dart';
import 'package:gr2_emulator/src/media/tiff_builder.dart';

/// The firmware's numbers for the IFDs of a DNG (first column of the
/// table at `0xa038f7ec`).
abstract final class DngIfd {
  /// IFD0.
  static const int base = 0x13;

  /// The first IFD of SubIFDs: the raw image.
  static const int raw = 0x14;

  /// The second IFD of SubIFDs: the preview that `view` sends.
  static const int preview = 0x15;

  /// The third IFD of SubIFDs, when there is one.
  static const int third = 0x16;

  /// The EXIF IFD.
  static const int exif = 0x17;

  /// The GPS IFD.
  static const int gps = 0x18;

  /// The IFD of the maker note.
  static const int makerNote = 0x1A;
}

const Set<int> _baseTags = {
  Tag.model,
  Tag.orientation,
  Tag.subIfds,
  Tag.exifIfd,
  Tag.gpsIfd,
};
const Set<int> _rawTags = {Tag.imageWidth, Tag.imageLength};
const Set<int> _stripTags = {Tag.stripOffsets, Tag.stripByteCounts};
const Set<int> _exifTags = {
  Tag.exposureTime,
  Tag.fNumber,
  Tag.iso,
  Tag.dateTimeOriginal,
  Tag.exposureBias,
  Tag.makerNote,
};
const Set<int> _gpsTags = {
  Tag.gpsLatitudeRef,
  Tag.gpsLatitude,
  Tag.gpsLongitudeRef,
  Tag.gpsLongitude,
};

/// A DNG file for [fields]: a big-endian TIFF with a small RGB
/// [thumbnail] in IFD0, the raw image as the first IFD of SubIFDs
/// ([rawSamples]: `fields.width` × `fields.height` bytes, one 8-bit
/// sample a pixel in a red, green / green, blue mosaic), the [preview]
/// JPEG of [previewWidth] × [previewHeight] pixels as the second, an
/// EXIF IFD and, with a position, a GPS IFD.
///
/// Every IFD lies before the image data, within the 65535 bytes the
/// loader follows offsets in (`FUN_a0311f58`).
///
/// \[design\] The camera's DNG holds 12-bit data and many more tags;
/// this is the smallest file that is a valid DNG and that the loader
/// accepts. \[unknown\] The pixel size of the camera's preview.
Uint8List buildDng({
  required ExifFields fields,
  required Uint8List rawSamples,
  required Uint8List preview,
  required int previewWidth,
  required int previewHeight,
  required Raster thumbnail,
}) {
  if (rawSamples.length != fields.width * fields.height) {
    throw ArgumentError.value(
      rawSamples.length,
      'rawSamples',
      'must hold ${fields.width} x ${fields.height} samples',
    );
  }
  final position = fields.position;
  final exif = TiffDirectory(exifIfdEntries(fields, withPixelSize: false));
  final gps = position == null ? null : TiffDirectory(gpsIfdEntries(position));

  TiffDirectory base({
    int rawAt = 0,
    int previewAt = 0,
    int exifAt = 0,
    int gpsAt = 0,
    int stripAt = 0,
  }) => TiffDirectory([
    TiffEntry.longs(0x00FE, const [1]),
    TiffEntry.longs(Tag.imageWidth, [thumbnail.width]),
    TiffEntry.longs(Tag.imageLength, [thumbnail.height]),
    TiffEntry.shorts(0x0102, const [8, 8, 8]),
    TiffEntry.shorts(0x0103, const [1]),
    TiffEntry.shorts(0x0106, const [2]),
    TiffEntry.ascii(0x010F, cameraMake),
    TiffEntry.ascii(Tag.model, cameraModel),
    TiffEntry.longs(Tag.stripOffsets, [stripAt]),
    TiffEntry.shorts(Tag.orientation, [fields.orientation]),
    TiffEntry.shorts(0x0115, const [3]),
    TiffEntry.longs(0x0116, [thumbnail.height]),
    TiffEntry.longs(Tag.stripByteCounts, [thumbnail.rgb.length]),
    TiffEntry.shorts(0x011C, const [1]),
    TiffEntry.ascii(0x0132, fields.dateTimeText),
    TiffEntry.longs(Tag.subIfds, [rawAt, previewAt]),
    TiffEntry.longs(Tag.exifIfd, [exifAt]),
    if (gps != null) TiffEntry.longs(Tag.gpsIfd, [gpsAt]),
    TiffEntry.bytes(0xC612, const [1, 4, 0, 0]),
    TiffEntry.bytes(0xC613, const [1, 1, 0, 0]),
    TiffEntry.ascii(0xC614, cameraModel),
    TiffEntry.signedRationals(0xC621, const [
      1, 1, 0, 1, 0, 1, //
      0, 1, 1, 1, 0, 1,
      0, 1, 0, 1, 1, 1,
    ]),
    TiffEntry.rationals(0xC628, const [1, 1, 1, 1, 1, 1]),
    TiffEntry.shorts(0xC65A, const [21]),
  ]);
  TiffDirectory raw(int stripAt) => TiffDirectory([
    TiffEntry.longs(0x00FE, const [0]),
    TiffEntry.longs(Tag.imageWidth, [fields.width]),
    TiffEntry.longs(Tag.imageLength, [fields.height]),
    TiffEntry.shorts(0x0102, const [8]),
    TiffEntry.shorts(0x0103, const [1]),
    TiffEntry.shorts(0x0106, const [32803]),
    TiffEntry.longs(Tag.stripOffsets, [stripAt]),
    TiffEntry.shorts(0x0115, const [1]),
    TiffEntry.longs(0x0116, [fields.height]),
    TiffEntry.longs(Tag.stripByteCounts, [rawSamples.length]),
    TiffEntry.shorts(0x011C, const [1]),
    TiffEntry.shorts(0x828D, const [2, 2]),
    TiffEntry.bytes(0x828E, const [0, 1, 1, 2]),
    TiffEntry.longs(0xC61D, const [255]),
  ]);
  TiffDirectory small(int stripAt) => TiffDirectory([
    TiffEntry.longs(0x00FE, const [1]),
    TiffEntry.longs(Tag.imageWidth, [previewWidth]),
    TiffEntry.longs(Tag.imageLength, [previewHeight]),
    TiffEntry.shorts(0x0102, const [8, 8, 8]),
    TiffEntry.shorts(0x0103, const [7]),
    TiffEntry.shorts(0x0106, const [6]),
    TiffEntry.longs(Tag.stripOffsets, [stripAt]),
    TiffEntry.shorts(0x0115, const [3]),
    TiffEntry.longs(0x0116, [previewHeight]),
    TiffEntry.longs(Tag.stripByteCounts, [preview.length]),
  ]);

  const baseAt = 8;
  final rawAt = baseAt + base().size;
  final previewAt = rawAt + raw(0).size;
  final exifAt = previewAt + small(0).size;
  final gpsAt = exifAt + exif.size;
  final thumbnailAt = gpsAt + (gps?.size ?? 0);
  if (thumbnailAt > 0xFFFF) {
    throw ArgumentError('the IFDs take $thumbnailAt bytes, more than 65535');
  }
  final thumbnailPad = thumbnail.rgb.length & 1;
  final previewDataAt = thumbnailAt + thumbnail.rgb.length + thumbnailPad;
  final rawDataAt = previewDataAt + preview.length + (preview.length & 1);
  final out = BytesBuilder()
    ..add(tiffHeader())
    ..add(
      base(
        rawAt: rawAt,
        previewAt: previewAt,
        exifAt: exifAt,
        gpsAt: gpsAt,
        stripAt: thumbnailAt,
      ).encode(offset: baseAt),
    )
    ..add(raw(rawDataAt).encode(offset: rawAt))
    ..add(small(previewDataAt).encode(offset: previewAt))
    ..add(exif.encode(offset: exifAt));
  if (gps != null) out.add(gps.encode(offset: gpsAt));
  out.add(thumbnail.rgb);
  if (thumbnailPad == 1) out.addByte(0);
  out.add(preview);
  if (preview.length.isOdd) out.addByte(0);
  out.add(rawSamples);
  return out.takeBytes();
}

/// [image] as the 8-bit mosaic [buildDng] stores: of every pixel the one
/// colour its place in the red, green / green, blue pattern keeps.
Uint8List mosaicOf(Raster image) {
  final out = Uint8List(image.width * image.height);
  for (var y = 0; y < image.height; y++) {
    for (var x = 0; x < image.width; x++) {
      final channel = (y & 1) + (x & 1);
      out[y * image.width + x] = image.rgb[(y * image.width + x) * 3 + channel];
    }
  }
  return out;
}

/// What the loader learns from the start of a DNG (`FUN_a0311f36`,
/// `FUN_a0311f58`).
final class DngHeader {
  new _(this.walk);

  /// The IFDs as read.
  final IfdWalk walk;

  /// Parses the start of [source]: a TIFF header, IFD0, the first two
  /// IFDs its SubIFDs tag lists (a third when there is one), the EXIF
  /// IFD, the IFD of a `Ricoh` maker note, and the GPS IFD when there is
  /// one. Each IFD holds at most 100 entries. IFD0 may be at 0x10000;
  /// pointers followed from tags must be at offsets 1 to 0xFFFF. The EXIF
  /// IFD must have a maker note, whose content is only walked when it is
  /// the camera's: its IFD is at the checked maker-note pointer + 8,
  /// without applying the pointer limit again (`FUN_a0318eaa`,
  /// `FUN_a0318e9a`, `FUN_a0311f58`).
  ///
  /// \[design\] Unavailable bytes in the fixed header window fail with
  /// [MediaFailure.ifd], rather than reading stale firmware memory.
  static MediaResult<DngHeader> parse(
    ByteSource source, {
    int headerBytes = headerWindowSize,
  }) {
    final window = HeaderWindow.load(source, headerBytes: headerBytes);
    if (window == null) return const MediaFailed(MediaFailure.readFailed);
    final first = window.tiffHeader();
    if (first == null) return const MediaFailed(MediaFailure.notTiff);
    final walk = IfdWalk(window, 0);
    const failed = MediaFailed<DngHeader>(MediaFailure.ifd);
    if (walk.read(DngIfd.base, first, _baseTags) == null) return failed;
    final raw = walk.u32Of(DngIfd.base, Tag.subIfds);
    if (!isReachableOffset(raw) ||
        walk.read(DngIfd.raw, raw, _rawTags) == null) {
      return failed;
    }
    final preview = walk.u32Of(DngIfd.base, Tag.subIfds, skip: 4);
    if (!isReachableOffset(preview) ||
        walk.read(DngIfd.preview, preview, _stripTags) == null) {
      return failed;
    }
    final third = walk.u32Of(DngIfd.base, Tag.subIfds, skip: 8);
    if (isReachableOffset(third) &&
        walk.read(DngIfd.third, third, _stripTags) == null) {
      return failed;
    }
    final exif = walk.u32Of(DngIfd.base, Tag.exifIfd);
    if (!isReachableOffset(exif) ||
        walk.read(DngIfd.exif, exif, _exifTags) == null) {
      return failed;
    }
    final makerNote = walk.valueOffset(DngIfd.exif, Tag.makerNote);
    if (!isReachableOffset(makerNote)) return failed;
    window.position = makerNote;
    if (window.match(ricohMakerNoteHead) &&
        walk.read(DngIfd.makerNote, makerNote + 8, const {}) == null) {
      return failed;
    }
    final gps = walk.u32Of(DngIfd.base, Tag.gpsIfd);
    if (isReachableOffset(gps) &&
        walk.read(DngIfd.gps, gps, _gpsTags) == null) {
      return failed;
    }
    if (window.invalidRead) return failed;
    return MediaFound(DngHeader._(walk));
  }
}

/// Where the preview JPEG of the DNG [source] lies, as the loader's
/// `LoadDNGView` finds it (research/protocol/gr2-http-api.md §6.3;
/// `FUN_a02b7d78`, `FUN_a03122d2`, `FUN_a03122e2`): StripOffsets and
/// StripByteCounts of the second IFD of SubIFDs, each the first 32-bit
/// number of the tag's value.
///
/// Fails with [MediaFailure.empty] when the length is 0 or the tag is
/// missing, and as [DngHeader.parse] does.
MediaResult<ByteSpan> locateDngPreview(ByteSource source) {
  final parsed = DngHeader.parse(source);
  final header = parsed.valueOrNull;
  if (header == null) return MediaFailed(parsed.failureOrNull!);
  final length = header.walk.u32Of(DngIfd.preview, Tag.stripByteCounts);
  final offset = header.walk.u32Of(DngIfd.preview, Tag.stripOffsets);
  if (header.walk.window.invalidRead) {
    return const MediaFailed(MediaFailure.ifd);
  }
  if (length == 0) return const MediaFailed(MediaFailure.empty);
  return MediaFound(ByteSpan(offset, length));
}

/// The metadata `/info` is built from, read from the DNG [source] as the
/// loader's `LoadDNGMeta` does (research/protocol/gr2-http-api.md §6.5;
/// `FUN_a02b7d78`, `FUN_a0312136`). The pixel size is the one of the raw
/// image.
MediaResult<ShotMetadata> readDngMetadata(
  ByteSource source, {
  int headerBytes = headerWindowSize,
}) {
  final parsed = DngHeader.parse(source, headerBytes: headerBytes);
  final header = parsed.valueOrNull;
  if (header == null) return MediaFailed(parsed.failureOrNull!);
  final metadata = readShotMetadata(
    header.walk,
    baseGroup: DngIfd.base,
    exifGroup: DngIfd.exif,
    gpsGroup: DngIfd.gps,
    sizeGroup: DngIfd.raw,
    widthTag: Tag.imageWidth,
    heightTag: Tag.imageLength,
  );
  if (header.walk.window.invalidRead) {
    return const MediaFailed(MediaFailure.ifd);
  }
  return MediaFound(metadata);
}
