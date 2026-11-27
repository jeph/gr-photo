import 'package:gr2_emulator/src/media/jpeg_encoder.dart';

/// The choices the firmware evidence leaves open for generated files.
///
/// The picture loader copies the bytes of a `view` image without looking
/// at them, so nothing in the code says how large the camera makes them
/// (research/protocol/gr2-http-api.md §6.3; `FUN_a02b7d78`).
final class MediaOptions {
  /// The defaults.
  const new({
    this.viewLongEdge = 720,
    this.dngPreviewLongEdge = 720,
    this.movieViewLongEdge = 640,
    this.thumbnailWidth = 160,
    this.thumbnailHeight = 120,
    this.quality = 85,
    this.subsampling = JpegSubsampling.s422,
    this.fullSizeDivisor = 1,
  });

  /// Pixels along the longer side of the second MPF image of a JPEG, the
  /// one `size=view` sends; the shorter side keeps the picture's shape.
  ///
  /// \[unknown\] The firmware does not reveal the size. 720 (720×480 for
  /// a 3:2 picture) is a guess at a screen-sized preview.
  final int viewLongEdge;

  /// Pixels along the longer side of the preview JPEG of a DNG, which
  /// `size=view` sends for a DNG.
  ///
  /// \[unknown\] As [viewLongEdge].
  final int dngPreviewLongEdge;

  /// Pixels along the longer side of the JPEG in a movie's `RTHU` atom,
  /// which `size=view` sends for a movie.
  ///
  /// \[unknown\] As [viewLongEdge]; 640 gives 640×360 for a 16:9 movie.
  final int movieViewLongEdge;

  /// Width of the EXIF thumbnail, which `size=thumb` sends.
  ///
  /// \[inferred\] 160×120: the constant `0x007800a0` of the camera's
  /// resize job (`FUN_a02a2d80`) and the usual EXIF thumbnail size.
  final int thumbnailWidth;

  /// Height of the EXIF thumbnail; see [thumbnailWidth].
  final int thumbnailHeight;

  /// Quality, 1 to 100, of every JPEG the generator encodes.
  ///
  /// \[design\] The camera's quantisation tables are not known.
  final int quality;

  /// Colour sampling of every JPEG the generator encodes.
  ///
  /// \[inferred\] The firmware's own JPEG header check (`FUN_a030fb8a`)
  /// accepts 4:2:2 first and 4:2:0 second, and nothing else.
  final JpegSubsampling subsampling;

  /// By how much the full-size image of a generated file is smaller,
  /// along each side, than the pixel size its metadata states.
  ///
  /// \[design\] 1 makes files like the camera's: 16 megapixels take a
  /// moment to draw and encode. Tests use a larger number. `/info` of a
  /// JPEG reads the metadata, which keeps the stated size; for a DNG the
  /// raw image itself is that much smaller, and so is the size its
  /// metadata states.
  final int fullSizeDivisor;
}
