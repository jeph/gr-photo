import 'package:gr2_emulator/src/media/byte_source.dart';
import 'package:gr2_emulator/src/media/header_window.dart';
import 'package:gr2_emulator/src/media/media_result.dart';
import 'package:gr2_emulator/src/media/metadata_reader.dart';

/// The firmware's numbers for the IFDs of a JPEG (first column of the
/// table at `0xa038d474`).
abstract final class JpegIfd {
  /// IFD0.
  static const int base = 0x01;

  /// The EXIF IFD.
  static const int exif = 0x02;

  /// The GPS IFD.
  static const int gps = 0x03;

  /// The IFD of the maker note.
  static const int makerNote = 0x05;

  /// IFD1, the thumbnail's.
  static const int thumbnail = 0x0B;
}

const Set<int> _baseTags = {
  Tag.model,
  Tag.orientation,
  Tag.exifIfd,
  Tag.gpsIfd,
};
const Set<int> _thumbnailTags = {Tag.thumbnailOffset, Tag.thumbnailLength};
const Set<int> _exifTags = {
  Tag.exposureTime,
  Tag.fNumber,
  Tag.iso,
  Tag.dateTimeOriginal,
  Tag.exposureBias,
  Tag.makerNote,
  Tag.pixelXDimension,
  Tag.pixelYDimension,
};
const Set<int> _gpsTags = {
  Tag.gpsLatitudeRef,
  Tag.gpsLatitude,
  Tag.gpsLongitudeRef,
  Tag.gpsLongitude,
};

/// What the loader learns from the start of a JPEG before it serves
/// `view`, `thumb` or `/info` (`FUN_a02b831a`: `FUN_a030fc88` for the
/// segments, then `FUN_a030fdca` for the IFDs). All three need the whole
/// parse to succeed.
final class CameraJpegHeader {
  new _(this.walk, this.app1Length, this.viewSize, this.viewOffset);

  /// The IFDs as read: IFD0, IFD1, the EXIF IFD and, when the file has
  /// one, the GPS IFD.
  final IfdWalk walk;

  /// The length field of the APP1 segment.
  final int app1Length;

  /// The size of the second MPF image, 0 when the file has none or when
  /// its maker note is not the camera's.
  final int viewSize;

  /// The offset of the second MPF image as its index entry gives it.
  final int viewOffset;

  /// Parses the start of [source].
  ///
  /// The file must begin with SOI, an APP1 with `Exif\0` and a TIFF
  /// header. Then up to ten segments are looked at, from the APP1 length
  /// field plus 4 whatever that length is, even inside the TIFF header:
  /// an APP2 ends the search (an `MPF\0` one gives the second image), a
  /// DQT ends it without one, and anything else is skipped by its length.
  ///
  /// The MPF index is not walked as an IFD: after its TIFF header the
  /// code steps to the IFD, 42 bytes on (a count, three entries and the
  /// next-IFD offset) and 20 more (the first 16-byte image entry and the
  /// attribute of the second), and takes the two numbers there as size
  /// and offset.
  ///
  /// IFD0, IFD1, the EXIF IFD and a maker note in it must exist, with at
  /// most 100 entries per IFD. IFD0 may be at 0x10000; IFD1 and pointers
  /// followed from tags must be at offsets 1 to 0xFFFF. A maker note that
  /// does not begin with `Ricoh` and three NULs sets the view size to 0;
  /// one that does must hold an IFD at the checked maker-note pointer + 8,
  /// without applying the pointer limit again (`FUN_a0318eaa`,
  /// `FUN_a0318e9a`, `FUN_a030fdca`).
  static MediaResult<CameraJpegHeader> parse(ByteSource source) {
    final window = HeaderWindow.load(source);
    if (window == null) return const MediaFailed(MediaFailure.readFailed);
    if (!window.match(const [0xFF, 0xD8]) ||
        !window.match(const [0xFF, 0xE1])) {
      return const MediaFailed(MediaFailure.notExifJpeg);
    }
    final app1Length = window.u16();
    if (!window.match(const [0x45, 0x78, 0x69, 0x66, 0x00])) {
      return const MediaFailed(MediaFailure.notExifJpeg);
    }
    window.position += 1;
    final tiffBase = window.position;
    final firstIfd = window.tiffHeader();
    if (firstIfd == null || window.invalidRead) {
      return const MediaFailed(MediaFailure.notExifJpeg);
    }

    var viewSize = 0;
    var viewOffset = 0;
    window.position = app1Length + 4;
    var searching = true;
    for (var segment = 0; searching; segment++) {
      if (segment == 10) return const MediaFailed(MediaFailure.segmentWalk);
      if (window.match(const [0xFF, 0xE2])) {
        // The length is read in the byte order of the EXIF header and
        // not used.
        window.u16();
        if (window.match(const [0x4D, 0x50, 0x46, 0x00])) {
          final index = window.tiffHeader();
          if (index == null) {
            return const MediaFailed(MediaFailure.segmentWalk);
          }
          window.position += index - 8 + 0x2A + 0x14;
          viewSize = window.u32();
          viewOffset = window.u32();
        }
        searching = false;
      } else if (window.match(const [0xFF, 0xDB])) {
        searching = false;
      } else {
        if (window.byteAt(window.position) != 0xFF) {
          return const MediaFailed(MediaFailure.segmentWalk);
        }
        window.position += 2;
        // Segment lengths are big-endian whatever the TIFF header said.
        window.position +=
            window.byteAt(window.position) << 8 |
            window.byteAt(window.position + 1);
      }
    }
    if (window.invalidRead) {
      return const MediaFailed(MediaFailure.segmentWalk);
    }

    // From here on the byte order is the one of the last TIFF header
    // parsed: the MPF one when the file has an MPF segment.
    final walk = IfdWalk(window, tiffBase);
    final second = walk.read(JpegIfd.base, firstIfd, _baseTags);
    if (second == null || !isReachableOffset(second)) {
      return const MediaFailed(MediaFailure.ifd);
    }
    if (walk.read(JpegIfd.thumbnail, second, _thumbnailTags) == null) {
      return const MediaFailed(MediaFailure.ifd);
    }
    final exif = walk.u32Of(JpegIfd.base, Tag.exifIfd);
    if (!isReachableOffset(exif) ||
        walk.read(JpegIfd.exif, exif, _exifTags) == null) {
      return const MediaFailed(MediaFailure.ifd);
    }
    final makerNote = walk.valueOffset(JpegIfd.exif, Tag.makerNote);
    if (!isReachableOffset(makerNote)) {
      return const MediaFailed(MediaFailure.ifd);
    }
    window.position = tiffBase + makerNote;
    if (!window.match(ricohMakerNoteHead)) {
      viewSize = 0;
    } else if (walk.read(JpegIfd.makerNote, makerNote + 8, const {}) == null) {
      return const MediaFailed(MediaFailure.ifd);
    }
    final gps = walk.u32Of(JpegIfd.base, Tag.gpsIfd);
    if (isReachableOffset(gps) &&
        walk.read(JpegIfd.gps, gps, _gpsTags) == null) {
      return const MediaFailed(MediaFailure.ifd);
    }
    if (window.invalidRead) return const MediaFailed(MediaFailure.ifd);
    return MediaFound(
      CameraJpegHeader._(walk, app1Length, viewSize, viewOffset),
    );
  }
}
