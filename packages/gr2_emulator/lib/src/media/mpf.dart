import 'dart:typed_data';

import 'package:gr2_emulator/src/media/byte_source.dart';
import 'package:gr2_emulator/src/media/jpeg_header.dart';
import 'package:gr2_emulator/src/media/media_result.dart';
import 'package:gr2_emulator/src/media/tiff_builder.dart';

/// Length of the MPF APP2 segment [buildCameraJpeg] writes, marker
/// included: marker, length, `MPF\0`, a TIFF header, an IFD of three
/// entries and two image entries of 16 bytes.
const int mpfSegmentSize = 2 + 2 + 4 + 8 + (2 + 3 * 12 + 4) + 2 * 16;

/// Puts a camera-style JPEG together: SOI, the EXIF segment [app1] (from
/// its `FF E1` marker, as `buildExifApp1` makes it), an MPF APP2 segment
/// when there is a [view] image, the rest of [primary] (a JPEG, whose
/// SOI is dropped), and the [view] JPEG after its end.
///
/// The MPF segment follows APP1 at once and its index IFD has exactly
/// three entries (version, number of images, the image list), because
/// the loader finds the second image by fixed steps and counts its offset
/// from 12 bytes past the end of APP1 (`FUN_a030fc88`, `FUN_a030fb1a`).
/// \[design\] The attribute words of the two image entries (primary
/// image; large thumbnail, class 1) follow CIPA DC-007; the loader does
/// not read them.
Uint8List buildCameraJpeg({
  required Uint8List primary,
  required Uint8List app1,
  Uint8List? view,
}) {
  if (primary.length < 4 || primary[0] != 0xFF || primary[1] != 0xD8) {
    throw ArgumentError.value(primary.length, 'primary', 'not a JPEG');
  }
  final firstLength =
      2 +
      app1.length +
      (view == null ? 0 : mpfSegmentSize) +
      primary.length -
      2;
  final out = BytesBuilder()
    ..add(const [0xFF, 0xD8])
    ..add(app1);
  if (view != null) {
    // Offsets in the index count from the TIFF header of the segment.
    final headerAt = 2 + app1.length + 8;
    final images = ByteData(32)
      ..setUint32(0, 0x20030000)
      ..setUint32(4, firstLength)
      ..setUint32(16, 0x00010001)
      ..setUint32(20, view.length)
      ..setUint32(24, firstLength - headerAt);
    final index = TiffDirectory([
      TiffEntry.undefined(0xB000, '0100'.codeUnits),
      TiffEntry.longs(0xB001, const [2]),
      TiffEntry.undefined(0xB002, images.buffer.asUint8List()),
    ]);
    out
      ..add([0xFF, 0xE2, 0, mpfSegmentSize - 2, 0x4D, 0x50, 0x46, 0])
      ..add(tiffHeader())
      ..add(index.encode(offset: 8));
  }
  out.add(Uint8List.sublistView(primary, 2));
  if (view != null) out.add(view);
  return out.takeBytes();
}

/// Where the `view` image of the JPEG [source] lies, as the loader's
/// `LoadJPGView` finds it (research/protocol/gr2-http-api.md §6.3;
/// `FUN_a02b7d78`, `FUN_a030fc88`, `FUN_a030fb0c`, `FUN_a030fb1a`).
///
/// The size is the one of the second entry of the MPF index, and the
/// file offset is the length field of APP1 + that entry's offset + 12:
/// right when the MPF segment follows APP1 at once, as in the camera's
/// files, and off by the segments between them otherwise.
///
/// Fails with [MediaFailure.empty] (the connection is closed) when the
/// size is 0: no MPF segment before the first quantisation table,
/// another APP2 first, or a maker note that is not the camera's. Other
/// failures are the parser's ([CameraJpegHeader.parse]).
MediaResult<ByteSpan> locateView(ByteSource source) {
  final parsed = CameraJpegHeader.parse(source);
  final header = parsed.valueOrNull;
  if (header == null) return MediaFailed(parsed.failureOrNull!);
  if (header.viewSize == 0) return const MediaFailed(MediaFailure.empty);
  return MediaFound(
    ByteSpan(
      header.app1Length + header.viewOffset + 12 & 0xFFFFFFFF,
      header.viewSize,
    ),
  );
}
