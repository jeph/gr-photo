/// GPS text and packed property values (`FUN_a02bf0f0`–`FUN_a02bf556`).
/// The device route never calls the range checker
/// (research/protocol/gr2-http-api.md §7.2).
library;

import 'package:gr2_emulator/src/wire/c_text.dart';

/// One zero-initialized firmware GPS request record, filled in spec order.
/// No geographic ranges are enforced: this matches the actual route wrappers.
final class WireGps {
  /// Creates the request's cleared record.
  new();

  /// Signed whole degrees; a negative zero is lost by `strtol`.
  int latitudeDegrees = 0;

  /// Fraction of a latitude degree multiplied by 100.
  double latitudeFraction = 0;

  /// Signed whole longitude degrees.
  int longitudeDegrees = 0;

  /// Fraction of a longitude degree multiplied by 100.
  double longitudeFraction = 0;

  /// Packed WEB_GPS_LATITUDE, including the firmware low-ten-bit defect.
  int get latitude => packGpsCoordinate(latitudeDegrees, latitudeFraction);

  /// Packed WEB_GPS_LONGITUDE.
  int get longitude => packGpsCoordinate(longitudeDegrees, longitudeFraction);

  /// Applies `latlng`, preserving the latitude length-minus-one defect and
  /// longitude length-plus-one defect (`FUN_a02bf556`; oracle t1-latlng).
  void parseLatLng(String text) {
    final comma = text.indexOf(',');
    if (comma < 0) throw const FormatException('Missing GPS comma');
    final lat = splitGpsNumber(text.substring(0, comma > 0 ? comma - 1 : 0), 5);
    latitudeDegrees = lat.whole;
    latitudeFraction = lat.fraction / 1000;
    final lng = splitGpsNumber('${text.substring(comma + 1)}\x00', 5);
    longitudeDegrees = lng.whole;
    longitudeFraction = lng.fraction / 1000;
  }

  /// Applies the case-sensitive GPGGA prefix, comma count and hemisphere
  /// tests. Fix quality, time, checksum and numeric suffixes are not checked.
  void parseGpgga(String text) {
    final fields = text.split(',');
    if (!text.startsWith(r'$GPGGA') || fields.length != 15) {
      throw const FormatException('Invalid GPGGA');
    }
    final lat = splitGpsNumber(fields[2], 5);
    latitudeDegrees = lat.whole ~/ 100;
    latitudeFraction =
        ((lat.whole.remainder(100) * 100) + lat.fraction / 1000) / 60;
    if (fields[3].startsWith('S')) {
      latitudeDegrees = -latitudeDegrees;
    } else if (!fields[3].startsWith('N')) {
      throw const FormatException('Invalid latitude hemisphere');
    }
    final lng = splitGpsNumber(fields[4], 5);
    longitudeDegrees = lng.whole ~/ 100;
    longitudeFraction =
        ((lng.whole.remainder(100) * 100) + lng.fraction / 1000) / 60;
    if (fields[5].startsWith('W')) {
      longitudeDegrees = -longitudeDegrees;
    } else if (!fields[5].startsWith('E')) {
      throw const FormatException('Invalid longitude hemisphere');
    }
    // Altitude is parsed only for the refusal of its number parser: the
    // emulator stores no altitude and no altitude presence bit \[design\].
    if (fields[9].isNotEmpty) splitGpsNumber(fields[9], 1);
  }

  /// Checks a GPRMC sentence; its position fields are deliberately ignored.
  /// Speed and course are parsed only for the refusals of their number
  /// parser: the emulator stores no speed or heading and no presence bits
  /// for them \[design\].
  void parseGprmc(String text) {
    final fields = text.split(',');
    if (!text.startsWith(r'$GPRMC') || fields.length != 13) {
      throw const FormatException('Invalid GPRMC');
    }
    if (fields[7].isNotEmpty) splitGpsNumber(fields[7], 1);
    if (fields[8].isNotEmpty) splitGpsNumber(fields[8], 1);
  }
}

/// The firmware's split-number parser: last dot wins, decimal prefix parsing,
/// at most nine whole-part bytes and nineteen fractional bytes. No digit-only
/// validation is performed (`FUN_a02bf0f0`).
({int whole, int fraction}) splitGpsNumber(String text, int digits) {
  final dot = text.lastIndexOf('.');
  final wholeText = dot < 0 ? text : text.substring(0, dot);
  if (wholeText.length >= 10) {
    throw const FormatException('GPS whole part too long');
  }
  final whole = cStrtol(wholeText);
  if (dot < 0) return (whole: whole, fraction: 0);
  var fraction = text.substring(dot + 1);
  if (fraction.length >= 20) {
    throw const FormatException('GPS fraction too long');
  }
  if (fraction.length < digits) {
    final padding = digits - fraction.length;
    fraction = '${cString(fraction)}${'0' * padding}';
  } else {
    fraction = fraction.substring(0, digits);
  }
  return (whole: whole, fraction: cStrtol(fraction));
}

/// Firmware coordinate packing (`FUN_a02b68c2`): the low ten bits come from
/// all seconds times 1000, not just the fractional seconds.
int packGpsCoordinate(int degrees, double fraction) {
  final minuteValue = fraction * 60 / 100;
  final minutes = cDoubleToUint(minuteValue);
  final seconds = (minuteValue - minutes) * 60;
  return (degrees & 0x80000000) |
      ((degrees.abs() & 0xff) << 23) |
      ((minutes & 0x3f) << 17) |
      ((cDoubleToInt(seconds) & 0x3f) << 11) |
      (cDoubleToInt(seconds * 1000) & 0x3ff);
}
