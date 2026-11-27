import 'package:gr2_emulator/src/media/apex.dart';

/// What the picture loader keeps of a file's metadata for `/info`, in the
/// firmware's own units (research/protocol/gr2-http-api.md §6.5; the
/// record the readers behind `FUN_a02b7d78` fill and `FUN_a02bd418`
/// prints). The getters give each number the way `/info` derives it; the
/// caller turns them into text.
final class ShotMetadata {
  /// Creates the record from the stored values.
  const new({
    required this.tv,
    required this.av,
    required this.sv,
    required this.xv,
    required this.orientationCode,
    required this.pixelSize,
    required this.model,
    required this.hasPosition,
    required this.latitudeWord,
    required this.longitudeWord,
    required this.year,
    required this.month,
    required this.day,
    required this.hour,
    required this.minute,
    required this.second,
  }) : exposureKnown = true;

  /// \[design\] The record of an imported file whose metadata cannot be
  /// read: the capture time [time] (the file's modification time), no
  /// size, model or position, and exposure fields that `/info` prints as
  /// zero ([exposureKnown] false).
  new fallback(DateTime time)
    : tv = 0,
      av = 0,
      sv = 0,
      xv = 0,
      orientationCode = orientationCodeOfExif(0),
      pixelSize = 0,
      model = '',
      hasPosition = false,
      latitudeWord = 0,
      longitudeWord = 0,
      year = time.year,
      month = time.month,
      day = time.day,
      hour = time.hour,
      minute = time.minute,
      second = time.second,
      exposureKnown = false;

  new _(
    ShotMetadata other,
    this.year,
    this.month,
    this.day,
    this.hour,
    this.minute,
    this.second,
  ) : tv = other.tv,
      av = other.av,
      sv = other.sv,
      xv = other.xv,
      orientationCode = other.orientationCode,
      pixelSize = other.pixelSize,
      model = other.model,
      hasPosition = other.hasPosition,
      latitudeWord = other.latitudeWord,
      longitudeWord = other.longitudeWord,
      exposureKnown = other.exposureKnown;

  /// \[design\] This record with the capture time [time] instead of its
  /// own: for an imported file whose capture time is missing.
  ShotMetadata withCaptureTime(DateTime time) => ShotMetadata._(
    this,
    time.year,
    time.month,
    time.day,
    time.hour,
    time.minute,
    time.second,
  );

  /// False for a [ShotMetadata.fallback] record, whose F number, ISO and
  /// compensation read as 0; true for every record read from a file.
  final bool exposureKnown;

  /// \[design\] Whether the capture time is a real calendar time, which
  /// decides the import fallback: false when the file has no readable
  /// `DateTimeOriginal` (the readers store 0) or when its fields name an
  /// impossible day or clock time, such as February 31 or 99:99:99.
  bool get hasCaptureDate {
    if (month < 1 || month > 12 || day < 1) return false;
    if (hour < 0 || hour > 23 || minute < 0 || minute > 59) return false;
    if (second < 0 || second > 59) return false;
    final leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0);
    final days = switch (month) {
      2 => leap ? 29 : 28,
      4 || 6 || 9 || 11 => 30,
      _ => 31,
    };
    return day <= days;
  }

  /// The exposure time as `imageProp+0x394` holds it (`FUN_a031766a`,
  /// [exposureTv]): 2500 for 1/250 s, 13 for 10/13 s, -300 for 30 s, 0
  /// without the tag. `/info` prints it as `1.250`, `10.13`, `-30.1`
  /// (`FUN_a02bd418`, `0xa02bd6f6` to `0xa02bd7d8`).
  final int tv;

  /// The aperture as `imageProp+0x398` holds it: a position in the
  /// exposure table (`FUN_a0317688`, [apexFromFNumberTenths]).
  final int av;

  /// The sensitivity as `imageProp+0x39c` holds it: a position in the
  /// exposure table (`FUN_a031773a`, [apexFromIso]).
  final int sv;

  /// The exposure compensation as `imageProp+0x37c` holds it: a position
  /// in the exposure table (`FUN_a031760a`, [apexFromBiasTenths]).
  final int xv;

  /// The orientation as `imageProp+0x409` holds it: 1 upright, 2 for EXIF
  /// 6, 3 for EXIF 3, 4 for EXIF 8 (`FUN_a031770e`,
  /// [orientationCodeOfExif]).
  final int orientationCode;

  /// The pixel size as `imageProp+0x3e4` holds it ([packPixelSize]).
  final int pixelSize;

  /// The model text of the file, at most 64 bytes, each byte one code
  /// unit (`FUN_a031b010`, `FUN_a0317cd8`).
  final String model;

  /// Whether `/info` prints a position (`imageProp+0x330`).
  final bool hasPosition;

  /// The latitude as `imageProp+0x334` holds it (`FUN_a02b68c2`): bit 31
  /// south, bits 23 to 30 the degrees, bits 17 to 22 the minutes, bits 11
  /// to 16 the seconds, bits 0 to 9 the low ten bits of the seconds in
  /// thousandths.
  final int latitudeWord;

  /// The longitude as `imageProp+0x338` holds it, packed like
  /// [latitudeWord] with bit 31 for west.
  final int longitudeWord;

  /// The year of the capture time (`imageProp+0x45a`, `FUN_a0317532`).
  final int year;

  /// The month of the capture time.
  final int month;

  /// The day of the capture time.
  final int day;

  /// The hour of the capture time.
  final int hour;

  /// The minute of the capture time.
  final int minute;

  /// The second of the capture time.
  final int second;

  /// The stored width in pixels (the lower half of [pixelSize]).
  int get width => pixelSize & 0xFFFF;

  /// The stored height in pixels (the upper half of [pixelSize]).
  int get height => pixelSize >> 16 & 0xFFFF;

  /// The F number × 10 of `av`: `/info` prints it divided by 10 with
  /// `%.1f` (`FUN_a00f1dfe`).
  int get fNumberTenths => exposureKnown ? apexFNumberTenths(av) : 0;

  /// The ISO number of `sv`: `/info` prints it with `%d` (`FUN_a00f1d32`).
  int get iso => exposureKnown ? apexIso(sv) : 0;

  /// The exposure compensation × 10 of `xv`: `/info` prints it divided by
  /// 10 with `%.1f` (`FUN_a00f202e`).
  int get biasTenths => exposureKnown ? apexBiasTenths(xv) : 0;

  /// The `orientation` of `/info`: 1, 6, 3 or 8
  /// ([exifOfOrientationCode]).
  int get exifOrientation => exifOfOrientationCode(orientationCode);

  /// The `aspectRatio` of `/info`: empty when the width or the height is
  /// 0, else the nearest of `1:1`, `3:2`, `4:3` and `16:9`
  /// (`FUN_a02bd418`, `FUN_a00de4ba`).
  String get aspectRatio =>
      width == 0 || height == 0 ? '' : nearestAspectRatio(width, height);

  /// The latitude `/info` prints with `%f` ([degreesOfPositionWord]).
  double get latitude => degreesOfPositionWord(latitudeWord);

  /// The longitude `/info` prints with `%f` ([degreesOfPositionWord]).
  double get longitude => degreesOfPositionWord(longitudeWord);

  @override
  String toString() =>
      'ShotMetadata(tv $tv, av $av, sv $sv, xv $xv, '
      'orientation $orientationCode, ${width}x$height, "$model", '
      '${hasPosition ? '$latitudeWord/$longitudeWord' : 'no position'}, '
      '$year-$month-$day $hour:$minute:$second)';
}

/// The aspect ratio text `/info` gives a picture of [width] × [height]
/// pixels, neither 0 (`FUN_a00de4ba` and the texts at `0xa02bdacc`): the
/// exact ratios first, then the nearest by the firmware's whole-number
/// measure, and `4:3` when none wins.
String nearestAspectRatio(int width, int height) {
  if (width == height) return '1:1';
  if (width * 2 == height * 3) return '3:2';
  if (width * 9 == height * 16) return '16:9';
  if (width * 3 == height * 4) return '4:3';
  // Each measure is the larger side of the comparison divided by the
  // difference: the nearer the ratio, the larger the number.
  int measure(int a, int b) => a < b ? b ~/ (b - a) : a ~/ (a - b);
  final fourThirds = measure(width * 3, height * 4);
  final threeHalves = measure(width * 2, height * 3);
  final wide = measure(width * 9, height * 16);
  final square = measure(width, height);
  if (fourThirds < threeHalves && wide < threeHalves && square < threeHalves) {
    return '3:2';
  }
  if (fourThirds < wide && threeHalves < wide && square < wide) return '16:9';
  if (fourThirds < square && threeHalves < square && wide < square) {
    return '1:1';
  }
  return '4:3';
}

/// The degrees `/info` prints for a packed position [word]
/// (`FUN_a02bd418`, `0xa02bd818` onwards;
/// research/protocol/gr2-http-api.md §6.5): degrees, plus
/// minutes / 60, plus (seconds × 1000 + the low ten bits) / 1000 / 3600.
/// For a southern or western position the firmware negates the degrees
/// only, then adds the rest.
double degreesOfPositionWord(int word) {
  final degrees = word >> 23 & 0xFF;
  final minutes = word >> 17 & 0x3F;
  final thousandths = (word >> 11 & 0x3F) * 1000 + (word & 0x3FF);
  final signed = word & 0x80000000 == 0 ? degrees : -degrees;
  return signed + minutes / 60.0 + thousandths / 1000.0 / 3600.0;
}

/// Packs a position as the metadata reader does (`FUN_a031b680` for the
/// three rationals of the tag, `FUN_a031874c` and `FUN_a02b68c2` for the
/// word), without the hemisphere bit. The six numbers are the unsigned
/// 32-bit numerators and denominators of degrees, minutes and seconds.
///
/// Returns null where the firmware stores nothing and clears the position
/// flag: when the whole position is exactly 0. A denominator of 0 makes
/// the whole position 0.
///
/// The last field is the whole seconds-in-thousandths number cut to ten
/// bits, not the thousandths after the whole second, so
/// [degreesOfPositionWord] gives back a slightly different position than
/// the file's.
int? packPositionWord(
  int degreesNumerator,
  int degreesDenominator,
  int minutesNumerator,
  int minutesDenominator,
  int secondsNumerator,
  int secondsDenominator,
) {
  if (degreesDenominator == 0 ||
      minutesDenominator == 0 ||
      secondsDenominator == 0) {
    return null;
  }
  final seconds = secondsNumerator / secondsDenominator / 3600.0;
  final minutes = minutesNumerator / minutesDenominator / 60.0;
  final position = degreesNumerator / degreesDenominator + minutes + seconds;
  final whole = _toUint(position);
  final hundredths = (position - whole) * 100.0;
  if (whole == 0 && hundredths == 0.0) return null;
  final minutesLeft = hundredths * 60.0 / 100.0;
  final wholeMinutes = _toUint(minutesLeft);
  final secondsLeft = (minutesLeft - wholeMinutes) * 60.0;
  return (whole & 0xFF) << 23 |
      (wholeMinutes & 0x3F) << 17 |
      (_toInt(secondsLeft) & 0x3F) << 11 |
      _toInt(secondsLeft * 1000.0) & 0x3FF;
}

/// Double to unsigned 32-bit integer as `FUN_a00b4518` does it: toward
/// zero, 0 below zero, all ones above the range.
int _toUint(double value) {
  if (value.isNaN || value <= 0) return 0;
  if (value >= 4294967296.0) return 0xFFFFFFFF;
  return value.truncate();
}

/// Double to signed 32-bit integer as `FUN_a00b44a8` does it: toward zero,
/// held at the limits.
int _toInt(double value) {
  if (value.isNaN) return 0;
  if (value >= 2147483648.0) return 0x7FFFFFFF;
  if (value <= -2147483648.0) return -0x80000000;
  return value.truncate();
}

/// The firmware's one-word pixel size (`imageProp+0x3e4`): the height in
/// the upper 16 bits, the width in the lower (`FUN_a03175a2`).
int packPixelSize(int width, int height) =>
    (height << 16 | width & 0xFFFF) & 0xFFFFFFFF;

/// The orientation the firmware keeps for a picture (`imageProp+0x409`)
/// when its EXIF orientation is [exifOrientation]: 1 for 1, 2 for 6, 3 for
/// 3, 4 for 8, and 1 for every other number (`FUN_a031c534`).
int orientationCodeOfExif(int exifOrientation) => switch (exifOrientation) {
  3 => 3,
  6 => 2,
  8 => 4,
  _ => 1,
};

/// The number `/info` shows for the kept orientation [code]: 6 for 2, 3
/// for 3, 8 for 4 and 1 for 1 (`FUN_a02bd418`;
/// research/protocol/gr2-http-api.md §6.5).
int exifOfOrientationCode(int code) => switch (code) {
  2 => 6,
  3 => 3,
  4 => 8,
  _ => 1,
};
