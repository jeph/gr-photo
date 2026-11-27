/// The name tables of the firmware's `WebStrings.c` and the property values
/// behind each name, plus the small value mappings of `ControlCamera.c`.
///
/// Property names (`PROPID_...`) are the firmware's own, from its name table
/// at `0xa0121c6c`.
library;

import 'package:gr2_emulator/src/wire/c_text.dart';

/// One row of a name table: the string the web API shows and the property
/// value it stands for.
final class NamedValue {
  /// A row.
  const new(this.name, this.value);

  /// The string in list answers and parameters.
  final String name;

  /// The firmware property value.
  final int value;
}

/// A name table of `WebStrings.c` (`FUN_a031358e` selects one by number),
/// with the two lookups the web API makes on it.
final class NameTable {
  /// A table whose rows end at the row holding [endValue].
  const new(this.entries, {required this.endValue});

  /// The rows, in firmware order. A list answer shows them in this order.
  final List<NamedValue> entries;

  /// The value of the firmware's terminating row. It is also what the
  /// parameter parsers treat as "no such name".
  final int endValue;

  /// The names in table order: the content of the matching `...List` member
  /// of `/v1/constants` (`FUN_a02bfc9c`).
  List<String> get names => [for (final entry in entries) entry.name];

  /// The name shown for [value], or the empty string when no row has it
  /// (`FUN_a0313660`). The search stops at the terminating row, so
  /// [endValue] itself is never found.
  String nameOf(int value) {
    if (value == endValue) return '';
    for (final entry in entries) {
      if (entry.value == value) return entry.name;
    }
    return '';
  }

  /// The value of the row named [name], compared without regard to ASCII
  /// case, or null when there is none (`FUN_a03136a2`, which answers
  /// [endValue] then).
  int? valueOf(String name) {
    for (final entry in entries) {
      if (cEqualsIgnoreCase(entry.name, name)) return entry.value;
    }
    return null;
  }
}

/// One row of a two-value table: a name and the two property values it
/// stands for.
final class NamedPair {
  /// A row.
  const new(this.name, this.first, this.second);

  /// The string in list answers and parameters.
  final String name;

  /// The value the firmware compares first (the table's column at +4).
  final int first;

  /// The second value (the column at +8).
  final int second;
}

/// A two-value name table of `WebStrings.c` (`FUN_a03136ea` selects one):
/// [stillSizeTable] or [movieSizeTable]. The firmware's rows end at a row
/// whose first value is 6.
final class PairTable {
  /// A table of [entries].
  const new(this.entries);

  /// The rows, in firmware order.
  final List<NamedPair> entries;

  /// The names in table order: `stillSizeList` or `movieSizeList`
  /// (`FUN_a02be246`).
  List<String> get names => [for (final entry in entries) entry.name];

  /// The name of the row holding both values, or the empty string
  /// (`FUN_a031388e`).
  String nameOf(int first, int second) {
    for (final entry in entries) {
      if (entry.first == first && entry.second == second) return entry.name;
    }
    return '';
  }

  /// The row named [name], compared without regard to ASCII case, or null
  /// (`FUN_a03138f0`).
  NamedPair? lookup(String name) {
    for (final entry in entries) {
      if (cEqualsIgnoreCase(entry.name, name)) return entry;
    }
    return null;
  }
}

/// `WBModeList` and `WBMode` (table 0 at `0xa03415e0`): the values of
/// `PROPID_WB` (research/protocol/gr2-http-api.md §5.1).
const NameTable wbModeTable = NameTable([
  NamedValue('auto', 0),
  NamedValue('multiAuto', 1),
  NamedValue('daylight', 2),
  NamedValue('shade', 3),
  NamedValue('cloud', 4),
  NamedValue('tungsten', 5),
  NamedValue('warmWhiteFluorescent', 6),
  NamedValue('daylightFluorescent', 7),
  NamedValue('dayWhiteFluorescent', 8),
  NamedValue('coolWhiteFluorescent', 9),
  NamedValue('incandescent', 10),
  NamedValue('manual1', 11),
  NamedValue('cte', 12),
  NamedValue('custom', 13),
], endValue: 16);

/// `effectList` and `effect` (table 1 at `0xa03416d0`): the values of
/// `PROPID_COLOR_MODE`, which the answers read. A `PUT` writes two other
/// properties instead: see [effectWrite] (§5.1, §7.1).
const NameTable effectTable = NameTable([
  NamedValue('off', 0),
  NamedValue('col_vivid', 1),
  NamedValue('col_bright', 2),
  NamedValue('col_custom1', 3),
  NamedValue('col_custom2', 4),
  NamedValue('efc_monochrome', 5),
  NamedValue('efc_monoToning', 6),
  NamedValue('efc_highContrast', 7),
  NamedValue('efc_crossProcess', 8),
  NamedValue('efc_posiFilm', 9),
  NamedValue('efc_bleachBypass', 10),
  NamedValue('efc_retro', 11),
  NamedValue('efc_miniature', 12),
  NamedValue('efc_highKey', 13),
  NamedValue('efc_slight', 14),
  NamedValue('efc_shiftCrop', 15),
  NamedValue('efc_clarity', 16),
  NamedValue('efc_shiny', 17),
  NamedValue('efc_vibrant', 18),
  NamedValue('efc_HDRTone', 19),
  NamedValue('efc_portrait', 20),
], endValue: 25);

/// `meteringModeList` and `meteringMode` (table 2 at `0xa0341830`): the
/// values of `PROPID_EXP_METERING` (§5.1).
const NameTable meteringModeTable = NameTable([
  NamedValue('multi', 0),
  NamedValue('center', 1),
  NamedValue('spot', 2),
], endValue: 3);

/// `exposureModeList` and `exposureMode` (table 3 at `0xa0341850`): the
/// values of `PROPID_SHOOTING_MODE`. Note the list order: `TV` (4) comes
/// before `AV` (3) (§5.1).
const NameTable exposureModeTable = NameTable([
  NamedValue('auto', ExposureMode.auto),
  NamedValue('P', ExposureMode.program),
  NamedValue('TV', ExposureMode.shutterPriority),
  NamedValue('AV', ExposureMode.aperturePriority),
  NamedValue('TAV', ExposureMode.shutterAperturePriority),
  NamedValue('M', ExposureMode.manual),
  NamedValue('movie', ExposureMode.movie),
], endValue: 8);

/// `AFMode` (table 4 at `0xa03418d8`): the values of `PROPID_FOCUS` other
/// than 1, which is manual focus. No list of it is ever sent (§5.5).
const NameTable afModeTable = NameTable([
  NamedValue('facedetect', 7),
  NamedValue('tracking', 8),
  NamedValue('multiauto', 2),
  NamedValue('spot', 3),
  NamedValue('pinpoint', 9),
  NamedValue('snap', 4),
  NamedValue('inf', 5),
  NamedValue('target', 6),
  NamedValue('movie', 10),
], endValue: 11);

/// `shootModeList` and `shootMode` (table 5 at `0xa0341890`). The values
/// are indexes [shootModeIndex] computes, not one property's (§5.1, §5.4).
const NameTable shootModeTable = NameTable([
  NamedValue('single', 0),
  NamedValue('intervalComp', 1),
  NamedValue('interval', 2),
  NamedValue('continuous', 3),
  NamedValue('bracket', 4),
], endValue: 5);

/// `resoList` (table 6 at `0xa0341928`): one entry (§5.1).
const NameTable resoTable = NameTable([NamedValue('640x480', 0)], endValue: 1);

/// `focusMode` (table 7 at `0xa03418c0`): 1 when `PROPID_FOCUS` is 1, else
/// 0 (§5.5).
const NameTable focusModeTable = NameTable([
  NamedValue('AF', 0),
  NamedValue('MF', 1),
], endValue: 2);

/// `format` of the `storages` objects (table 8 at `0xa0341938`), indexed by
/// [storageFormatIndex] (§5.3).
const NameTable storageFormatTable = NameTable([
  NamedValue('jpeg', 0),
  NamedValue('dng', 1),
  NamedValue('jpegdng', 2),
], endValue: 3);

/// `stillSizeList` and `stillSize` (table at `0xa0341970`):
/// [NamedPair.first] is `PROPID_PICT_SIZE` (0 RAW, 1 RAW with JPEG, 2 L,
/// 3 M, 4 S, 5 XS) and [NamedPair.second] is `PROPID_PICT_ASPECT` (2 for
/// 3:2, 1 for 4:3, 3 for 1:1) (§5.1, §7.1).
const PairTable stillSizeTable = PairTable([
  NamedPair('L3_32', 2, 2),
  NamedPair('L3_43', 2, 1),
  NamedPair('L3_11', 2, 3),
  NamedPair('M3_32', 3, 2),
  NamedPair('M3_43', 3, 1),
  NamedPair('M3_11', 3, 3),
  NamedPair('S3_32', 4, 2),
  NamedPair('S3_43', 4, 1),
  NamedPair('S3_11', 4, 3),
  NamedPair('XS3_32', 5, 2),
  NamedPair('XS3_43', 5, 1),
  NamedPair('XS3_11', 5, 3),
  NamedPair('D_32', 0, 2),
  NamedPair('D_43', 0, 1),
  NamedPair('D_11', 0, 3),
  NamedPair('DJ_32', 1, 2),
  NamedPair('DJ_43', 1, 1),
  NamedPair('DJ_11', 1, 3),
]);

/// `movieSizeList` and `movieSize` (table at `0xa0341a54`):
/// [NamedPair.first] is `PROPID_FRAME_RATE` (0 for 60p, 1 for 50p, 2 for
/// 30p, 3 for 25p, 4 for 24p) and [NamedPair.second] is
/// `PROPID_MOVIE_SIZE`, the frame height in the upper 16 bits and the
/// width in the lower (§5.1, §7.1).
const PairTable movieSizeTable = PairTable([
  NamedPair('FHD30p', 2, 0x04380780),
  NamedPair('FHD25p', 3, 0x04380780),
  NamedPair('FHD24p', 4, 0x04380780),
  NamedPair('HD60p', 0, 0x02d00500),
  NamedPair('HD50p', 1, 0x02d00500),
  NamedPair('HD30p', 2, 0x02d00500),
  NamedPair('HD25p', 3, 0x02d00500),
  NamedPair('HD24p', 4, 0x02d00500),
  NamedPair('VGA30p', 2, 0x01e00280),
  NamedPair('VGA25p', 3, 0x01e00280),
  NamedPair('VGA24p', 4, 0x01e00280),
]);

/// `channelList`: the integers 0 to 11, 0 being automatic (`FUN_a02be246`;
/// §5.1).
const List<int> channelList = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11];

/// The values of `PROPID_SHOOTING_MODE`, the exposure mode
/// ([exposureModeTable]).
abstract final class ExposureMode {
  /// `auto`.
  static const int auto = 1;

  /// `P`.
  static const int program = 2;

  /// `AV`.
  static const int aperturePriority = 3;

  /// `TV`.
  static const int shutterPriority = 4;

  /// `TAV`.
  static const int shutterAperturePriority = 5;

  /// `M`.
  static const int manual = 6;

  /// `movie`.
  static const int movie = 7;
}

/// The values of `PROPID_CONT_MODE`, the drive mode, that the web API tells
/// apart (`FUN_a02be246`, `FUN_a02bfcd8`). Any other value reads as
/// `bracket`.
abstract final class ContMode {
  /// Single frame.
  static const int single = 0;

  /// Continuous.
  static const int continuous = 1;

  /// Interval.
  static const int interval = 0x10;
}

/// The value of `PROPID_SHOOTING_SEQUENCE` that means interval composite
/// (`FUN_a02be246`).
const int shootingSequenceIntervalComposite = 2;

/// The index into [shootModeTable] that `shootMode` shows
/// (`FUN_a02be246`, `0xa02bead4` onward; §5.4).
///
/// In `movie` the index is 5, which the table does not have, so the name
/// is the empty string. Otherwise interval composite wins over the drive
/// mode, and a drive mode other than interval, continuous and single reads
/// as `bracket`.
int shootModeIndex({
  required int shootingMode,
  required int contMode,
  required int shootingSequence,
}) {
  if (shootingMode & 0xff == ExposureMode.movie) return 5;
  if (shootingSequence & 0xff == shootingSequenceIntervalComposite) return 1;
  final drive = contMode & 0xff;
  if (drive == ContMode.interval) return 2;
  if (drive == ContMode.continuous) return 3;
  if (drive == ContMode.single) return 0;
  return 4;
}

/// The `shootMode` string for the three properties ([shootModeIndex]).
String shootModeName({
  required int shootingMode,
  required int contMode,
  required int shootingSequence,
}) => shootModeTable.nameOf(
  shootModeIndex(
    shootingMode: shootingMode,
    contMode: contMode,
    shootingSequence: shootingSequence,
  ),
);

/// What `PUT /v1/params/camera` writes for an `effect` value of
/// [effectTable] (`FUN_a02b52fe`; §7.1): `off` clears both properties;
/// 1, 3 and 4 (`col_vivid`, `col_custom1`, `col_custom2`) go to
/// `PROPID_IMAGE_SETTINGS` and clear `PROPID_EFFECT`; every other value,
/// `col_bright` (2) included, goes to `PROPID_EFFECT` and clears
/// `PROPID_IMAGE_SETTINGS`. Only the low byte of [effectValue] is used.
///
/// The answers read `PROPID_COLOR_MODE`, which the camera derives from the
/// two; that derivation is not part of the web API code.
({int imageSettings, int effect}) effectWrite(int effectValue) {
  final value = effectValue & 0xff;
  if (value == 0) return (imageSettings: 0, effect: 0);
  if (value == 1 || value == 3 || value == 4) {
    return (imageSettings: value, effect: 0);
  }
  return (imageSettings: 0, effect: value);
}

/// The index into [storageFormatTable] for a `PROPID_PICT_SIZE` value
/// (`FUN_a02be246`): RAW with JPEG (1) is `jpegdng`, RAW (0) is `dng`,
/// every JPEG size is `jpeg`. Only the low byte is used.
int storageFormatIndex(int pictSize) {
  final size = pictSize & 0xff;
  if (size == 1) return 2;
  if (size == 0) return 1;
  return 0;
}

/// The `format` string of both `storages` objects for a `PROPID_PICT_SIZE`
/// value (§5.3).
String storageFormatName(int pictSize) =>
    storageFormatTable.nameOf(storageFormatIndex(pictSize));

/// The `focusMode` string for a `PROPID_FOCUS` value: `MF` for 1, `AF` for
/// anything else (`FUN_a02be246`; §5.5). Only the low byte is used.
String focusModeName(int focus) =>
    focusModeTable.nameOf(focus & 0xff == 1 ? 1 : 0);

/// The `AFMode` string for a `PROPID_FOCUS` value: a name of
/// [afModeTable], or the empty string in manual focus (§5.5).
String afModeName(int focus) => afModeTable.nameOf(focus);

/// The `battery` number for a `PROPID_BATTERY_LEVEL` value: 0, 30, 60 or
/// 100 for levels 0, 1, 2 and anything else (`FUN_a02be246`; §5.3). Only
/// the low byte is used.
int batteryPercent(int batteryLevel) {
  switch (batteryLevel & 0xff) {
    case 0:
      return 0;
    case 1:
      return 30;
    case 2:
      return 60;
    default:
      return 100;
  }
}

/// The bits of the mask that selects the blocks of a `props`, `variables`,
/// `status`, `params` or `constants` answer (`FUN_a02be246`; §5). The
/// builder writes the blocks in the order the constants are declared here,
/// after `errCode` and `errMsg`.
abstract final class PropsBlock {
  /// `resoList` … `movieSizeList`.
  static const int cameraConstants = 0x0001;

  /// `model`, `firmwareVersion`, `macAddress`, `serialNo`, `channelList`.
  static const int deviceConstants = 0x0010;

  /// `avList` … `flashxvList`, `state`.
  static const int cameraStatus = 0x0002;

  /// `focused`, `focusLocked`.
  static const int lensStatus = 0x0200;

  /// `battery`, `storages`.
  static const int deviceStatus = 0x0020;

  /// `av` … `movieSize`.
  static const int cameraParams = 0x0004;

  /// `focusMode`, `AFMode`.
  static const int lensParams = 0x0400;

  /// `ssid`, `key`, `channel`, `datetime`.
  static const int deviceParams = 0x0040;

  /// `captured`.
  static const int captured = 0x8000;
}
