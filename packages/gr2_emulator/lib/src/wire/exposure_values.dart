/// The exposure values of the web API: the firmware's internal numbers for
/// aperture, shutter speed, sensitivity and compensation, the strings it
/// shows for them, and the lists `avList` … `flashxvList`
/// (research/protocol/gr2-http-api.md §5.2, §5.4, §7.1).
///
/// An internal value counts 1/48 EV: 144 is F2.8, 576 is 1/4000 s, 240 is
/// ISO 100, 16 is +1/3 EV. The firmware turns one into a number through a
/// table of 181 rows, one per 1/6 EV from -720 to +720 (`0xa012ac88`).
library;

import 'package:gr2_emulator/src/wire/c_text.dart';
import 'package:gr2_emulator/src/wire/tables.dart';

/// The internal values that are not on the 1/48 EV scale.
abstract final class ExposureValue {
  /// `av` = `auto` (`PROPID_AV`; static table at `0xa03415a0`).
  static const int avAuto = 10000101;

  /// `tv` = `auto` (`PROPID_TV`; static table at `0xa0341580`).
  static const int tvAuto = 10000001;

  /// `tv` = `B`, bulb.
  static const int tvBulb = 10000003;

  /// `tv` = `T`, time.
  static const int tvTime = 10000005;

  /// `sv` = `auto` (`PROPID_SV`; static table at `0xa03415b0`).
  static const int svAuto = 10000401;

  /// `sv` = `auto_hi`.
  static const int svAutoHi = 10000403;

  /// `sv` = `off`. It is an ordinary value of the scale (the table's upper
  /// end) that the static table names before the number formatter runs.
  static const int svOff = 720;

  /// "No value": what the name lookups answer for an unknown string, and
  /// the `PROPID_TV` value that makes `tv` read as the empty string
  /// (`0xa98ac7`).
  static const int none = 11111111;
}

/// Shutter speed column of the table at `0xa012ac88` (word +0 of each
/// row): ten times the denominator for times under a second (2500 is
/// 1/250 s, 13 is 10/13 s), minus ten times the seconds for a second and
/// longer (-10 is 1 s, -300 is 30 s).
const List<int> _shutter = <int>[
  -3000, -3000, -3000, -3000, -3000, -3000, -3000, -3000, -3000, -3000, //
  -3000, -3000, -3000, -3000, -3000, -3000, -3000, -3000, -3000, -3000,
  -3000, -3000, -3000, -3000, -3000, -3000, -3000, -3000, -3000, -3000,
  -3000, -3000, -3000, -3000, -3000, -3000, -3000, -3000, -3000, -3000,
  -3000, -2400, -2400, -2400, -2000, -1800, -1600, -1200, -1200, -1200,
  -1000, -900, -800, -600, -600, -600, -500, -450, -400, -300, -300, -300,
  -250, -200, -200, -150, -150, -150, -130, -100, -100, -80, -80, -80, -60,
  -60, -50, -40, -40, -40, -32, -30, -25, -20, -20, -20, -16, -15, -13, -10,
  -10, -10, 13, 14, 16, 20, 20, 20, 25, 30, 30, 40, 40, 40, 50, 60, 60, 80,
  80, 80, 100, 100, 130, 150, 150, 150, 200, 200, 250, 300, 300, 300, 400,
  450, 500, 600, 600, 600, 800, 900, 1000, 1250, 1250, 1250, 1600, 1800,
  2000, 2500, 2500, 2500, 3200, 3500, 4000, 5000, 5000, 5000, 6400, 7500,
  8000, 10000, 10000, 10000, 12500, 15000, 16000, 20000, 20000, 20000,
  25000, 30000, 32000, 40000, 40000, 40000, 50000, 60000, 64000, 80000,
  80000, 80000, 80000, 80000, 80000, 80000, 80000, 80000, 80000, 80000,
  80000, 80000, 80000,
];

/// Sensitivity column (word +4): the ISO number.
const List<int> _iso = <int>[
  50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, //
  50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50,
  50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50,
  50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50,
  50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50,
  50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50,
  50, 50, 50, 50, 50, 50, 50, 50, 64, 70, 80, 100, 100, 100, 125, 140, 160,
  200, 200, 200, 250, 280, 320, 400, 400, 400, 500, 560, 640, 800, 800, 800,
  1000, 1100, 1250, 1600, 1600, 1600, 2000, 2200, 2500, 3200, 3200, 3200,
  4000, 4500, 5000, 6400, 6400, 6400, 8000, 9000, 10000, 12800, 12800,
  12800, 16000, 18000, 20000, 25600, 25600, 25600, 32000, 36000, 40000,
  51200, 51200, 51200, 51200, 51200, 51200, 51200, 51200,
];

/// Aperture column (word +8): ten times the F-number.
const List<int> _fNumber = <int>[
  10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, //
  10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10,
  10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10,
  10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10,
  10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10,
  10, 10, 11, 12, 12, 14, 14, 14, 16, 18, 18, 20, 20, 20, 22, 24, 25, 28,
  28, 28, 32, 35, 35, 40, 40, 40, 45, 45, 50, 56, 56, 56, 63, 67, 71, 80,
  80, 80, 90, 95, 100, 110, 110, 110, 130, 130, 140, 160, 160, 160, 180,
  190, 200, 220, 220, 220, 250, 270, 290, 320, 320, 320, 320, 320, 320, 320,
  320, 320, 320, 320, 320, 320, 320, 320, 320, 320, 320, 320, 320, 320, 320,
  320, 320, 320, 320, 320, 320, 320, 320, 320, 320,
];

/// The row of the table at `0xa012ac88` for an internal value: the value
/// is clamped to ±720, rounded to the nearest multiple of 8 with halves
/// away from zero, divided by 8 and offset by 90 (the common prologue of
/// `FUN_a00f1e50`, `FUN_a00f1ec4`, `FUN_a00f1d32`, `FUN_a00f202e`).
int exposureTableRow(int value) {
  final v = value.toSigned(32);
  final int steps;
  if (v < -720) {
    steps = -90;
  } else if (v > 720) {
    steps = 90;
  } else if (v < 0) {
    steps = -((4 - v) ~/ 8);
  } else {
    steps = (v + 4) ~/ 8;
  }
  return steps + 90;
}

/// The shutter number of an internal `tv` value (`FUN_a00f1ec4`): see
/// [tvTextOfShutterNumber] for its meaning.
int shutterNumber(int value) => _shutter[exposureTableRow(value)];

/// The ISO number of an internal `sv` value (`FUN_a00f1d32`).
int isoNumber(int value) => _iso[exposureTableRow(value)];

/// Ten times the F-number of an internal `av` value (`FUN_a00f1dfe`).
int fNumberTimesTen(int value) => _fNumber[exposureTableRow(value)];

/// Ten times the EV of an internal compensation value (`FUN_a00f202e`,
/// word +0xc of the table row): the row's distance from the middle in
/// sixths of an EV, as tenths rounded half away from zero (+16 gives 3,
/// -32 gives -7).
int compensationTimesTen(int value) {
  final sixths = exposureTableRow(value) - 90;
  final magnitude = (sixths.abs() * 10 + 3) ~/ 6;
  return sixths < 0 ? -magnitude : magnitude;
}

/// The number formatter of `av` (`FUN_a00f1e50`): the F-number with one
/// decimal below F10 and none from F10 on (`2.8`, `4.0`, `10`, `16`).
/// [avText] answers `auto` before it.
String avNumberText(int value) {
  final tenths = fNumberTimesTen(value);
  final whole = tenths ~/ 10;
  return whole >= 10 ? '$whole' : '$whole.${tenths % 10}';
}

/// The string of a shutter number in the notation of `tvList`
/// (`FUN_a03132f8`): a fraction with a dot for the bar. A positive
/// [shutterNumber] `n` is `10.n` (10/n s), shortened to `1.(n/10)` when it
/// ends in 0 (2500 gives `1.250`, 25 gives `10.25`); zero and negative
/// numbers are `m.10` (m/10 s) for `m` = -n, shortened to `(m/10).1` (-13
/// gives `13.10`, -300 gives `30.1`, -10 gives `1.1`).
String tvTextOfShutterNumber(int shutterNumber) {
  final n = shutterNumber.toSigned(32);
  if (n > 0) return n % 10 != 0 ? '10.$n' : '1.${n ~/ 10}';
  final m = -n;
  return m % 10 != 0 ? '$m.10' : '${m ~/ 10}.1';
}

/// The number formatter of `tv` (`FUN_a03132f8`): [tvTextOfShutterNumber]
/// of the value's shutter number. It knows no special value.
String tvNumberText(int value) => tvTextOfShutterNumber(shutterNumber(value));

/// The number formatter of `sv` (`FUN_a00f1d76`): the ISO number in
/// decimal. [svText] answers the auto values before it.
String svNumberText(int value) {
  return '${isoNumber(value)}';
}

/// The formatter of `xv` and `flashxv` (`FUN_a00f2072`): the EV with one
/// decimal and a sign on everything but zero (`-0.3`, `0.0`, `+1.7`).
String xvNumberText(int value) {
  final tenths = compensationTimesTen(value);
  if (tenths == 0) return '0.0';
  final magnitude = tenths.abs();
  return '${tenths < 0 ? '-' : '+'}${magnitude ~/ 10}.${magnitude % 10}';
}

/// The `av` string for an internal value (`FUN_a03134be`): `auto`, or
/// [avNumberText].
String avText(int value) =>
    value == ExposureValue.avAuto ? 'auto' : avNumberText(value);

/// The `tv` string for an internal value (`FUN_a031348a`): `auto`, `B`,
/// `T`, or [tvNumberText].
String tvText(int value) {
  switch (value) {
    case ExposureValue.tvAuto:
      return 'auto';
    case ExposureValue.tvBulb:
      return 'B';
    case ExposureValue.tvTime:
      return 'T';
    default:
      return tvNumberText(value);
  }
}

/// The `sv` string for an internal value (`FUN_a03134f2`): `auto`,
/// `auto_hi`, `off`, or [svNumberText].
String svText(int value) {
  switch (value) {
    case ExposureValue.svAuto:
      return 'auto';
    case ExposureValue.svAutoHi:
      return 'auto_hi';
    case ExposureValue.svOff:
      return 'off';
    default:
      return svNumberText(value);
  }
}

/// The `xv` and `flashxv` string for an internal value (`FUN_a0313526`,
/// whose static table at `0xa0341578` is empty): [xvNumberText].
String xvText(int value) => xvNumberText(value);

List<int> _thirdStops(int from, int to) => [
  for (var v = from; from <= to ? v <= to : v >= to; v += from <= to ? 16 : -16)
    v,
];

/// The internal values of `avList`, F2.8 to F16 in 1/3 EV steps (table at
/// `0xa0114cc4`, 16 entries). `PUT /v1/params/camera` accepts the same 16
/// (`FUN_a00df300`, `0xa0111cfc`).
final List<int> avValues = List<int>.unmodifiable(_thirdStops(144, 384));

/// The internal values of `tvList`, in list order: 1/4000 s to 30 s in
/// 1/3 EV steps, then 60 s, 120 s, 240 s and 300 s (table at `0xa011516c`,
/// 56 entries). `PUT /v1/params/camera` accepts the same 56
/// (`FUN_a00df30c`, `0xa0111d3c`, stored in the opposite order).
final List<int> tvValues = List<int>.unmodifiable(<int>[
  ..._thirdStops(576, -240),
  -288,
  -336,
  -384,
  -400,
]);

/// The ISO steps `PUT /v1/params/camera` accepts as numbers, ISO 100 to
/// 25600 in 1/3 EV steps (`FUN_a00df318`, `0xa0111e1c`, 25 entries).
final List<int> svNumberValues = List<int>.unmodifiable(_thirdStops(240, 624));

/// The internal values of `svList` outside `TAV`: `auto`, `auto_hi`, then
/// [svNumberValues] (table at `0xa0111c90`, 27 entries).
final List<int> svValues = List<int>.unmodifiable(<int>[
  ExposureValue.svAuto,
  ExposureValue.svAutoHi,
  ...svNumberValues,
]);

/// The internal values of `svList` in `TAV`: `auto` and `auto_hi` only
/// (table at `0xa0111c40`).
const List<int> svValuesTav = <int>[
  ExposureValue.svAuto,
  ExposureValue.svAutoHi,
];

/// The internal values of `xvList`, -4.0 to +4.0 EV in 1/3 EV steps (table
/// at `0xa0111f34`, 25 entries). `PUT /v1/params/camera` accepts the same
/// 25 for `xv` and, although `flashxvList` is shorter, for `flashxv` too
/// (`FUN_a00df324`, `0xa0111e80`).
final List<int> xvValues = List<int>.unmodifiable(_thirdStops(-192, 192));

/// The internal values of `flashxvList`, -2.0 to +2.0 EV in 1/3 EV steps
/// (table at `0xa0111f98`, 13 entries).
final List<int> flashxvValues = List<int>.unmodifiable(_thirdStops(-96, 96));

/// The values `avList` shows for a `PROPID_SHOOTING_MODE` value: all of
/// [avValues], or nothing in `movie` (`FUN_a00df15c`; §5.2).
List<int> avListValues({required int shootingMode}) =>
    shootingMode == ExposureMode.movie ? const <int>[] : avValues;

/// The values `tvList` shows: all of [tvValues], or nothing in `movie`
/// (`FUN_a00df22a`; §5.2).
List<int> tvListValues({required int shootingMode}) =>
    shootingMode == ExposureMode.movie ? const <int>[] : tvValues;

/// The values `svList` shows: [svValuesTav] in `TAV`, [svValues] in every
/// other mode, `movie` included (`FUN_a00df2da`; §5.2). Only the low byte
/// of [shootingMode] is compared.
List<int> svListValues({required int shootingMode}) =>
    shootingMode & 0xff == ExposureMode.shutterAperturePriority
    ? svValuesTav
    : svValues;

/// The strings of `avList` (`FUN_a02be246` with `FUN_a03134be`).
List<String> avListTexts({required int shootingMode}) => [
  for (final v in avListValues(shootingMode: shootingMode)) avText(v),
];

/// The strings of `tvList` (`FUN_a02be246` with `FUN_a031348a`).
List<String> tvListTexts({required int shootingMode}) => [
  for (final v in tvListValues(shootingMode: shootingMode)) tvText(v),
];

/// The strings of `svList` (`FUN_a02be246` with `FUN_a03134f2`).
List<String> svListTexts({required int shootingMode}) => [
  for (final v in svListValues(shootingMode: shootingMode)) svText(v),
];

/// The strings of `xvList` (`FUN_a02be246` with `FUN_a0313526`).
List<String> xvListTexts() => [for (final v in xvValues) xvText(v)];

/// The strings of `flashxvList`.
List<String> flashxvListTexts() => [for (final v in flashxvValues) xvText(v)];

int? _lookup(
  String text,
  Map<String, int> named,
  List<int> values,
  String Function(int) format,
) {
  for (final entry in named.entries) {
    if (cEqualsIgnoreCase(text, entry.key)) return entry.value;
  }
  for (final value in values) {
    if (cEqualsIgnoreCase(text, format(value))) return value;
  }
  return null;
}

/// The internal value `PUT /v1/params/camera` writes to `PROPID_AV` for an
/// `av` string, or null when the firmware rejects it (`FUN_a031345a`):
/// `auto`, or a string [avNumberText] gives for one of [avValues]. The
/// comparison ignores ASCII case and nothing else: `4.0`, not `4` (§7.1).
int? parseAvText(String text) =>
    _lookup(text, const {'auto': ExposureValue.avAuto}, avValues, avNumberText);

/// The internal value written to `PROPID_TV` for a `tv` string, or null
/// (`FUN_a0313462`): `auto`, `B`, `T`, or a string of `tvList`.
int? parseTvText(String text) => _lookup(
  text,
  const {
    'auto': ExposureValue.tvAuto,
    'B': ExposureValue.tvBulb,
    'T': ExposureValue.tvTime,
  },
  tvValues,
  tvNumberText,
);

/// The internal value written to `PROPID_SV` for an `sv` string, or null
/// (`FUN_a031346a`): `auto`, `auto_hi`, `off`, or an ISO number of
/// [svNumberValues].
int? parseSvText(String text) => _lookup(
  text,
  const {
    'auto': ExposureValue.svAuto,
    'auto_hi': ExposureValue.svAutoHi,
    'off': ExposureValue.svOff,
  },
  svNumberValues,
  svNumberText,
);

/// The internal value written to `PROPID_EXP_COMP` for an `xv` string, and
/// to `PROPID_FLASH_EXP_DELTA` for a `flashxv` string, or null
/// (`FUN_a0313472`, which both parameters share): a string of `xvList`,
/// sign included.
int? parseXvText(String text) =>
    _lookup(text, const <String, int>{}, xvValues, xvNumberText);

/// The `av` member of the camera parameters (`FUN_a02be246`, `0xa02bea0c`
/// onward; §5.4).
///
/// - In `AV`, `TAV` and `M` it is the set value [av].
/// - In `P` it is the metered value [avEval] while focus and exposure are
///   locked ([locked]: `PROPID_3A_STATUS` is 1) or a program shift is set
///   ([programShift]: `PROPID_P_SHIFT` is not 0); in `auto` and `TV` only
///   while locked.
/// - In every other case, `movie` included, and whenever the chosen value
///   is 0, it is the empty string.
String avParameterText({
  required int shootingMode,
  required bool locked,
  required bool programShift,
  required int av,
  required int avEval,
}) {
  final mode = shootingMode & 0xff;
  final int value;
  if (mode == ExposureMode.aperturePriority ||
      mode == ExposureMode.shutterAperturePriority ||
      mode == ExposureMode.manual) {
    value = av;
  } else if (mode == ExposureMode.program && (locked || programShift)) {
    value = avEval;
  } else if ((mode == ExposureMode.auto ||
          mode == ExposureMode.shutterPriority) &&
      locked) {
    value = avEval;
  } else {
    return '';
  }
  return value == 0 ? '' : avText(value);
}

/// The `tv` member of the camera parameters (`FUN_a02be246`, `0xa02bea62`
/// onward; §5.4).
///
/// - In `TAV` and `M` it is the set value [tv].
/// - In `TV` it is the set value until focus and exposure are locked, and
///   the metered value [tvEval] while they are.
/// - In `P` it is the metered value while locked or program-shifted; in
///   `auto` and `AV` only while locked.
/// - In every other case, `movie` included, and whenever the chosen value
///   is [ExposureValue.none], it is the empty string.
String tvParameterText({
  required int shootingMode,
  required bool locked,
  required bool programShift,
  required int tv,
  required int tvEval,
}) {
  final mode = shootingMode & 0xff;
  final int value;
  if (mode == ExposureMode.shutterAperturePriority ||
      mode == ExposureMode.manual) {
    value = tv;
  } else if (mode == ExposureMode.program) {
    if (!locked && !programShift) return '';
    value = tvEval;
  } else if (mode == ExposureMode.auto ||
      mode == ExposureMode.aperturePriority) {
    if (!locked) return '';
    value = tvEval;
  } else if (mode == ExposureMode.shutterPriority) {
    value = locked ? tvEval : tv;
  } else {
    return '';
  }
  return value == ExposureValue.none ? '' : tvText(value);
}
