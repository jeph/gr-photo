import 'package:gr2_emulator/src/media/apex.dart';
import 'package:gr2_emulator/src/media/header_window.dart';
import 'package:gr2_emulator/src/media/shot_metadata.dart';

/// TIFF and EXIF tag numbers the metadata readers use.
abstract final class Tag {
  /// ImageWidth.
  static const int imageWidth = 0x0100;

  /// ImageLength.
  static const int imageLength = 0x0101;

  /// Model.
  static const int model = 0x0110;

  /// StripOffsets.
  static const int stripOffsets = 0x0111;

  /// Orientation.
  static const int orientation = 0x0112;

  /// StripByteCounts.
  static const int stripByteCounts = 0x0117;

  /// SubIFDs.
  static const int subIfds = 0x014A;

  /// JPEGInterchangeFormat.
  static const int thumbnailOffset = 0x0201;

  /// JPEGInterchangeFormatLength.
  static const int thumbnailLength = 0x0202;

  /// ExposureTime.
  static const int exposureTime = 0x829A;

  /// FNumber.
  static const int fNumber = 0x829D;

  /// The pointer to the EXIF IFD.
  static const int exifIfd = 0x8769;

  /// The pointer to the GPS IFD.
  static const int gpsIfd = 0x8825;

  /// ISOSpeedRatings.
  static const int iso = 0x8827;

  /// DateTimeOriginal.
  static const int dateTimeOriginal = 0x9003;

  /// ExposureBiasValue.
  static const int exposureBias = 0x9204;

  /// MakerNote.
  static const int makerNote = 0x927C;

  /// PixelXDimension.
  static const int pixelXDimension = 0xA002;

  /// PixelYDimension.
  static const int pixelYDimension = 0xA003;

  /// GPSLatitudeRef.
  static const int gpsLatitudeRef = 0x0001;

  /// GPSLatitude.
  static const int gpsLatitude = 0x0002;

  /// GPSLongitudeRef.
  static const int gpsLongitudeRef = 0x0003;

  /// GPSLongitude.
  static const int gpsLongitude = 0x0004;
}

/// The eight bytes a maker note of the camera starts with; its IFD
/// follows them (`FUN_a030fdca`, `FUN_a0311f58`, text at `0xa031019c`).
const List<int> ricohMakerNoteHead = [0x52, 0x69, 0x63, 0x6F, 0x68, 0, 0, 0];

/// Fills a [ShotMetadata] from the IFDs [walk] has read, the way the
/// tag callbacks of the loader do for a JPEG (`FUN_a030ffe8`) and for a
/// DNG (`FUN_a0312136`). The two differ only in the numbers of their
/// IFDs and in where the pixel size comes from: [baseGroup] holds model
/// and orientation, [exifGroup] the exposure and the capture time,
/// [gpsGroup] the position, and [sizeGroup] the tags [widthTag] and
/// [heightTag].
///
/// A tag that is missing reads as 0, as in the firmware, except for the
/// capture time: there the firmware parses 19 bytes of its stack that it
/// never filled, which is \[unknown\]; here they are 0.
///
/// \[design\] The caller must reject the record if the window's
/// `invalidRead` flag is set: callbacks retain the firmware's fixed-size
/// copies, even when a tag declares fewer bytes than a callback consumes.
ShotMetadata readShotMetadata(
  IfdWalk walk, {
  required int baseGroup,
  required int exifGroup,
  required int gpsGroup,
  required int sizeGroup,
  required int widthTag,
  required int heightTag,
}) {
  final latitude = _position(
    walk,
    gpsGroup,
    refTag: Tag.gpsLatitudeRef,
    valueTag: Tag.gpsLatitude,
    negativeRef: 0x5300,
  );
  final longitude = _position(
    walk,
    gpsGroup,
    refTag: Tag.gpsLongitudeRef,
    valueTag: Tag.gpsLongitude,
    negativeRef: 0x5700,
  );
  final date = _dateTime(walk, exifGroup);
  return ShotMetadata(
    tv: _tv(walk, exifGroup),
    av: _av(walk, exifGroup),
    sv: apexFromIso(walk.u16Of(exifGroup, Tag.iso)),
    xv: _xv(walk, exifGroup),
    orientationCode: orientationCodeOfExif(
      walk.u16Of(baseGroup, Tag.orientation),
    ),
    pixelSize: packPixelSize(
      _dimension(walk.u32Of(sizeGroup, widthTag)),
      _dimension(walk.u32Of(sizeGroup, heightTag)),
    ),
    model: _model(walk, baseGroup),
    // The four callbacks run in tag order and each sets or clears the
    // flag, so the longitude, the last one, decides.
    hasPosition: longitude.stored,
    latitudeWord: latitude.word,
    longitudeWord: longitude.word,
    year: date[0],
    month: date[1],
    day: date[2],
    hour: date[3],
    minute: date[4],
    second: date[5],
  );
}

/// A 16-bit value read as 32 bits: a SHORT of a big-endian file lies in
/// the upper half, so anything above 0xFFFF is shifted down
/// (`FUN_a030ffe8`, `FUN_a0312136`).
int _dimension(int value) => value > 0xFFFF ? value >> 16 : value;

/// ExposureTime: the low 16 bits of the numerator and of the denominator,
/// both unsigned (`FUN_a031b1dc`, `FUN_a031766a`).
int _tv(IfdWalk walk, int group) {
  final denominator = walk.u32Of(group, Tag.exposureTime, skip: 4) & 0xFFFF;
  final numerator = walk.u32Of(group, Tag.exposureTime) & 0xFFFF;
  return denominator == 0 ? 0 : exposureTv(numerator, denominator);
}

/// FNumber: ten times the low 16 bits of the numerator divided by the low
/// 16 bits of the denominator, unsigned (`FUN_a031b272`, `FUN_a0317688`).
int _av(IfdWalk walk, int group) {
  final denominator = walk.u32Of(group, Tag.fNumber, skip: 4) & 0xFFFF;
  final numerator = walk.u32Of(group, Tag.fNumber) & 0xFFFF;
  if (denominator == 0) return 0;
  return apexFromFNumberTenths(numerator * 10 ~/ denominator);
}

/// ExposureBiasValue: both numbers cut to signed 16 bits, ten times the
/// numerator divided by the denominator toward zero (`FUN_a031b146`,
/// `FUN_a031760a`).
int _xv(IfdWalk walk, int group) {
  final denominator = walk.u32Of(group, Tag.exposureBias, skip: 4).toSigned(16);
  final numerator = walk.u32Of(group, Tag.exposureBias).toSigned(16);
  if (denominator == 0) return 0;
  return apexFromBiasTenths(numerator * 10 ~/ denominator);
}

/// Model: 64 bytes from where the value lies, up to the first NUL, with
/// trailing spaces cut (`FUN_a031b010`). The firmware's backward scan
/// stops one byte early, so a text of one character keeps its spaces.
String _model(IfdWalk walk, int group) {
  final bytes = List<int>.filled(0x44, 0);
  final offset = walk.fileOffsetOf(group, Tag.model);
  if (offset != null) {
    for (var i = 0; i < 0x40; i++) {
      bytes[i] = walk.window.byteAt(offset + i);
    }
  }
  var last = 0x41;
  while (last > 0 && (bytes[last] == 0x20 || bytes[last] == 0)) {
    last--;
  }
  if (last > 0) bytes[last + 1] = 0;
  final end = bytes.indexOf(0);
  return String.fromCharCodes(bytes, 0, end);
}

/// DateTimeOriginal: the two-character fields of `YYYY:MM:DD HH:MM:SS`
/// by position, each through the firmware's number reader and cut to a
/// byte (`FUN_a031ac58`, `FUN_a0317532`). Year, month, day, hour, minute,
/// second.
List<int> _dateTime(IfdWalk walk, int group) {
  final offset = walk.fileOffsetOf(group, Tag.dateTimeOriginal);
  int field(int at) {
    if (offset == null) return 0;
    final window = walk.window;
    return _number(window.byteAt(offset + at), window.byteAt(offset + at + 1)) &
        0xFF;
  }

  return [
    field(0) * 100 + field(2),
    field(5),
    field(8),
    field(11),
    field(14),
    field(17),
  ];
}

/// The firmware's text-to-number routine on a text of two characters
/// (`FUN_a0044866`): an optional minus sign, then decimal digits, or
/// after a leading `0` the rest taken as octal without checking the
/// digits (so `08` is 8), or nothing after `0x` and `0b`.
///
/// A text starting with `$` gives a pointer in the firmware, which is
/// \[unknown\]; here it is 0.
int _number(int first, int second) {
  final text = [first, second, 0, 0];
  var at = 0;
  var sign = 1;
  if (text[at] == 0x2D) {
    sign = -1;
    at++;
  }
  var value = 0;
  if (text[at] == 0x30) {
    final next = text[at + 1];
    if (next != 0x78 && next != 0x58 && next != 0x62 && next != 0x42) {
      for (var i = at + 1; text[i] != 0; i++) {
        value = (value << 3 | (text[i] - 0x30) & 0xFFFFFFFF) & 0xFFFFFFFF;
      }
    }
  } else if (text[at] != 0x24) {
    for (var i = at; text[i] >= 0x30 && text[i] <= 0x39; i++) {
      value = value * 10 + text[i] - 0x30;
    }
  }
  return sign * value;
}

/// One coordinate: the hemisphere callback, then the value callback
/// (`FUN_a031b8a4` and `FUN_a031b680` for the latitude, their twins at
/// `0xa031b8e6` and `0xa031b7b2` for the longitude).
///
/// The hemisphere is the first two bytes of the tag's value read as one
/// number in the file's byte order and compared with [negativeRef] (`S`
/// or `W` followed by a NUL, as a big-endian file stores it), so a
/// little-endian file matches only when its value is a NUL followed by
/// `S` or `W`, and the usual `S\0` or `W\0` is never negated there. The
/// three rationals are used as they lie in the file, big-endian.
({bool stored, int word}) _position(
  IfdWalk walk,
  int group, {
  required int refTag,
  required int valueTag,
  required int negativeRef,
}) {
  final hasRef = walk.valueOffset(group, refTag) != 0;
  var word = hasRef && walk.u16Of(group, refTag) == negativeRef
      ? 0x80000000
      : 0;
  final offset = walk.fileOffsetOf(group, valueTag);
  if (offset == null) return (stored: false, word: word);
  final window = walk.window;
  final packed = packPositionWord(
    window.rawU32(offset),
    window.rawU32(offset + 4),
    window.rawU32(offset + 8),
    window.rawU32(offset + 12),
    window.rawU32(offset + 16),
    window.rawU32(offset + 20),
  );
  if (packed == null) return (stored: false, word: word);
  word |= packed;
  return (stored: true, word: word);
}
