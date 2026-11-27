/// The C library behaviours the web API code of firmware 3.00 leans on,
/// reproduced so the emulator fails and succeeds on the same inputs.
///
/// Every text in this layer is a byte string: a Dart [String] whose code
/// units are the bytes (0 to 255) of the request or of the answer. Callers
/// decode request bytes as Latin-1 and encode answers the same way.
library;

/// The part of [text] a C string function sees: everything before the first
/// NUL byte.
String cString(String text) {
  final end = text.indexOf('\u0000');
  return end < 0 ? text : text.substring(0, end);
}

/// `tolower` of the firmware's C library for one byte: only `A` to `Z`
/// change (`FUN_a009ef70`, which tests the "upper" bit of the C locale's
/// character table).
int cToLower(int byte) => byte >= 0x41 && byte <= 0x5a ? byte + 0x20 : byte;

/// Whether the firmware's case-insensitive string compare finds [a] and [b]
/// equal (`FUN_a009fdfa`, a `strcasecmp`: both are folded with [cToLower]
/// byte by byte).
///
/// The router, the enumerated parameter values and the camera parameter
/// lookups all use it, so `/v1/PROPS`, `order=DESC` and `tv=AUTO` are
/// accepted (research/protocol/gr2-http-api.md §3.2, §3.3). `/V1/PROPS`
/// never reaches the router: `FUN_a02c22cc` hands the web API only a URI
/// whose second byte is a lowercase `v` followed by a digit, or `/_gr`, and
/// serves any other as a file path (§2.2).
bool cEqualsIgnoreCase(String a, String b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (cToLower(a.codeUnitAt(i)) != cToLower(b.codeUnitAt(i))) return false;
  }
  return true;
}

/// Whether [pattern] stands at [offset] in [text] without regard to ASCII
/// case (`FUN_a009fdcc`, a `strncasecmp` over the pattern's length).
bool cMatchesIgnoreCaseAt(String text, int offset, String pattern) {
  if (offset + pattern.length > text.length) return false;
  for (var i = 0; i < pattern.length; i++) {
    final a = cToLower(text.codeUnitAt(offset + i));
    if (a != cToLower(pattern.codeUnitAt(i))) return false;
  }
  return true;
}

/// Whether [byte] is an ASCII digit.
bool cIsDigit(int byte) => byte >= 0x30 && byte <= 0x39;

/// `strtol(text, NULL, 10)` as the firmware's C library computes it
/// (`FUN_a009f854` over `FUN_a00a11f2`).
///
/// Leading white space (tab, line feed, vertical tab, form feed, carriage
/// return, space) is skipped, one `+` or `-` is taken, then decimal digits
/// are read up to the first other byte. No digits gives 0. A magnitude
/// beyond 32 bits saturates: `0x7fffffff` for a positive number,
/// `-0x80000000` for a negative one.
int cStrtol(String text) {
  var i = 0;
  while (i < text.length && _isSpace(text.codeUnitAt(i))) {
    i++;
  }
  var negative = false;
  if (i < text.length) {
    final sign = text.codeUnitAt(i);
    if (sign == 0x2b) {
      i++;
    } else if (sign == 0x2d) {
      negative = true;
      i++;
    }
  }
  var magnitude = 0;
  while (i < text.length && cIsDigit(text.codeUnitAt(i))) {
    if (magnitude <= _uint32Max) {
      magnitude = magnitude * 10 + (text.codeUnitAt(i) - 0x30);
    }
    i++;
  }
  // The unsigned reader answers 0xffffffff for anything beyond 32 bits.
  if (magnitude > _uint32Max) magnitude = _uint32Max;
  if (negative) {
    return magnitude > 0x80000000 ? -0x80000000 : -magnitude;
  }
  return magnitude >= 0x80000000 ? 0x7fffffff : magnitude;
}

const _uint32Max = 0xffffffff;

bool _isSpace(int byte) => byte == 0x20 || (byte >= 0x09 && byte <= 0x0d);

/// A C `%f` conversion of [value] with [fractionDigits] decimals (6 for a
/// bare `%f`, 1 for `%.1f`).
///
/// \[inferred\] The firmware's `sprintf` (`FUN_a009f004`) is taken to round
/// correctly, as a standard C library does; its floating-point code was
/// not read. Not-a-number and the infinities are written `nan`, `inf` and
/// `-inf`, which no answer of the web API can reach.
String cFormatFixed(double value, {int fractionDigits = 6}) {
  if (value.isNaN) return 'nan';
  if (value.isInfinite) return value.isNegative ? '-inf' : 'inf';
  final sign = value.isNegative ? '-' : '';
  final magnitude = value.abs();
  if (magnitude >= 1e21) {
    // Above 2^53 every double is an integer, so its digits are exact.
    final digits = BigInt.from(magnitude).toString();
    return fractionDigits == 0
        ? '$sign$digits'
        : '$sign$digits.${'0' * fractionDigits}';
  }
  return '$sign${magnitude.toStringAsFixed(fractionDigits)}';
}

/// A C `%0<width>d` conversion of a nonnegative [value]: decimal,
/// zero-padded to [width] characters.
String cZeroPadded(int value, int width) {
  return value.toString().padLeft(width, '0');
}

/// A C `%d` conversion of a 32-bit value: [value] is first wrapped to a
/// signed 32-bit integer, as the firmware's `int` arguments are.
String cFormatInt(int value) => value.toSigned(32).toString();

/// `YYYY-MM-DDTHH:MM:SS` as the firmware prints every date and time
/// (`%04d-%02d-%02dT%02d:%02d:%02d`, the format string at `0xa02bd460`
/// that `0xa02bf168` repeats; research/protocol/gr2-http-api.md §5.5, §6.5).
/// Nothing is checked: the six numbers are printed as they are.
String cDateTimeText(
  int year,
  int month,
  int day,
  int hour,
  int minute,
  int second,
) =>
    '${cZeroPadded(year, 4)}-${cZeroPadded(month, 2)}-'
    '${cZeroPadded(day, 2)}T${cZeroPadded(hour, 2)}:'
    '${cZeroPadded(minute, 2)}:${cZeroPadded(second, 2)}';

/// Double to unsigned integer as the firmware's `__aeabi_d2uiz` does it
/// (`FUN_a00b4518`): truncation toward zero, 0 for a negative number,
/// `0xffffffff` when the number does not fit.
int cDoubleToUint(double value) {
  if (value.isNaN || value <= 0) return 0;
  if (value >= 4294967296.0) return _uint32Max;
  return value.truncate();
}

/// Double to signed integer as the firmware's `__aeabi_d2iz` does it
/// (`FUN_a00b44a8`): truncation toward zero, saturating at the 32-bit
/// limits.
int cDoubleToInt(double value) {
  if (value.isNaN) return 0;
  if (value >= 2147483648.0) return 0x7fffffff;
  if (value <= -2147483648.0) return -0x80000000;
  return value.truncate();
}
