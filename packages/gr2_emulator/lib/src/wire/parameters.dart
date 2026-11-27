/// Raw query/body parsing from `WebAPIRouter.c`
/// (research/protocol/gr2-http-api.md §3.3, §7).
library;

import 'package:gr2_emulator/src/wire/c_text.dart';
import 'package:gr2_emulator/src/wire/exposure_values.dart';
import 'package:gr2_emulator/src/wire/gps_parameters.dart';
import 'package:gr2_emulator/src/wire/routes.dart';
import 'package:gr2_emulator/src/wire/tables.dart';

/// A successfully parsed, side-effect-free request. Unknown names disappear;
/// [present] distinguishes explicit values from the firmware defaults.
final class WireParameters {
  new _(
    Map<String, Object> values,
    Set<String> present,
    this.flags,
    this.pathFragment,
  ) : values = Map.unmodifiable(values),
      present = Set.unmodifiable(present);

  /// Canonically cased spec names mapped to ints, strings, [NamedPair] or
  /// [WireGps]. `gps` exists when any GPS spec was parsed;
  /// only flag 2 applies it.
  final Map<String, Object> values;

  /// Names explicitly supplied and successfully parsed.
  final Set<String> present;

  /// Firmware request flag word, including route-specific derived flags.
  final int flags;

  /// Copied photo path, without `/info`; empty for exact routes.
  final String pathFragment;

  /// Integer value; a missing or differently typed field is an API error.
  int integer(String name) => values[name]! as int;

  /// String value; a missing or differently typed field is an API error.
  String string(String name) => values[name]! as String;
}

final class _Spec {
  const new(this.name, {this.flag = 0, this.initial});
  final String name;
  final int flag;
  final Object? initial;
}

const _order = _Spec('order', initial: 0);
const _limit = _Spec('limit', initial: 3000);
const _after = _Spec('after', initial: 0x640000);
const _size = _Spec('size', initial: 0);
const _pos = _Spec('pos', flag: 1, initial: 0x270f270f);
const _af = _Spec('af', initial: 1);
const _camera = [
  _Spec('av', flag: 1, initial: 0),
  _Spec('tv', flag: 2, initial: 0),
  _Spec('xv', flag: 4, initial: 0),
  _Spec('sv', flag: 8, initial: 0),
  _Spec('flashxv', flag: 0x200, initial: 0),
  _Spec('WBMode', flag: 0x10, initial: 0),
  _Spec('meteringMode', flag: 0x100, initial: 0),
  _Spec('effect', flag: 0x80, initial: 0),
  _Spec('stillSize', flag: 0x20),
  _Spec('movieSize', flag: 0x40),
];
const _device = [
  _Spec('channel', flag: 0x40000000, initial: 1),
  _Spec('ssid', flag: 0x10000000, initial: ''),
  _Spec('key', flag: 0x20000000, initial: ''),
  _Spec('gpgga', flag: 0x1000000),
  _Spec('gprmc', flag: 0x2000000),
  _Spec('latlng', flag: 0x4000000),
  _Spec('comment', flag: 4, initial: ''),
  _Spec('datetime', flag: 8),
];
// Row 50 (`/_gr`) names its parameters for `/v1/apis` only: the web API
// answers the `/_gr` rows before parsing (\[design\], `Gr2WebApi.handle`).
// Row 51 (`/_gr/shell`) has none here, as `/v1/apis` omits it.
const _private = [
  _Spec('cmd'),
  _Spec('pset'),
  _Spec('pget'),
  _Spec('rpget'),
  _Spec('mpget'),
  _Spec('mrpget'),
  _Spec('mpset'),
];

List<_Spec> _specs(int id) => switch (id) {
  0 => const [_order],
  1 || 48 => const [_order, _after, _limit],
  2 => const [_order, _limit],
  >= 3 && <= 6 => const [_size],
  31 || 32 => const [_Spec('maxfps', initial: 30)],
  33 => const [_Spec('heartbeat', initial: 0)],
  34 => const [_Spec('info', initial: 0)],
  36 => const [_pos, _af],
  37 => const [_pos, _af, _Spec('ms', flag: 6, initial: 0)],
  39 => const [_pos],
  41 => const [_Spec('pos', initial: 0x320032), _Spec('mag', initial: 1)],
  43 => const [_Spec('echo', initial: '')],
  44 => _camera,
  45 => _device,
  50 => _private,
  _ => const [],
};

/// Parameter names listed by `/v1/apis`, in firmware spec order.
List<String> parameterNames(WireRoute route) => [
  for (final spec in _specs(route.id)) spec.name,
];

/// Parses raw Latin-1 byte strings. GET uses only the query, all other methods
/// only [body]. No URL/form decoding takes place; `+`, `%XX`, spaces and NUL
/// retain their C-string meanings. Throws [FormatException] for JSON 400.
/// No camera effects occur, even when a later parameter is invalid. The
/// `/_gr` parameters have no parser: row 50 throws a [StateError] when the
/// input names one of them (the web API answers every `/_gr` request
/// before parsing).
WireParameters parseParameters(
  WireRoute route,
  String uri, {
  String body = '',
}) {
  final input = cString(uri);
  final query = input.indexOf('?');
  final raw = route.method == 'GET'
      ? query < 0
            ? ''
            : input.substring(query + 1)
      : cString(body);
  final values = <String, Object>{};
  final present = <String>{};
  var flags = route.id == 36 ? 2 : 0;
  final gps = WireGps();
  for (final spec in _specs(route.id)) {
    final initial = spec.initial;
    if (initial != null) values[spec.name] = initial;
    final value = _find(raw, spec.name);
    if (value == null) continue;
    if (value.length > 511) {
      throw const FormatException('Parameter exceeds 511 bytes');
    }
    final parsed = _parse(spec.name, value, gps);
    values[spec.name] = parsed;
    present.add(spec.name);
    flags |= spec.flag;
    if (spec.name == 'gpgga' || spec.name == 'gprmc' || spec.name == 'latlng') {
      values['gps'] = gps;
    }
  }
  if (route.id == 45) {
    if (flags & 0x7000000 == 0x7000000) {
      throw const FormatException('Conflicting GPS parameters');
    }
    if (flags & 0x3000000 == 0x3000000 || flags & 0x4000000 != 0) flags |= 2;
    if (flags & 0x70000000 == 0x70000000) flags |= 1;
    if (flags & 15 == 0) throw const FormatException('No device update');
  }
  return WireParameters._(values, present, flags, route.fragment(uri));
}

String? _find(String raw, String name) {
  final startToken = '$name=';
  int start;
  if (cMatchesIgnoreCaseAt(raw, 0, startToken)) {
    start = startToken.length;
  } else {
    final token = '&$name=';
    start = -1;
    for (var i = 0; i < raw.length; i++) {
      if (raw.codeUnitAt(i) == 38 && cMatchesIgnoreCaseAt(raw, i, token)) {
        start = i + token.length;
        break;
      }
    }
    if (start < 0) return null;
  }
  final end = raw.indexOf('&', start);
  return raw.substring(start, end < 0 ? raw.length : end);
}

Object _parse(String name, String text, WireGps gps) {
  Object? value;
  switch (name) {
    case 'order':
      value = _enum(text, const ['asc', 'desc']);
    case 'size':
      value = _enum(text, const ['full', 'view', 'thumb', '_xs']);
    case 'af':
      value = _enum(text, const ['camera', 'on']);
    case 'heartbeat':
      value = _enum(text, const ['off', 'on']);
    case 'limit':
      value = parseWireInteger(text, 1, 3000);
    case 'maxfps':
      value = parseWireInteger(text, 0, 240);
    case 'info':
      value = parseWireInteger(text, 0, 2);
    case 'ms':
      value = parseWireInteger(text, 0, 10000);
    case 'channel':
      value = parseWireInteger(text, 0, 11);
    case 'mag':
      final number = parseWireInteger(text, 1, 8);
      if (const [1, 2, 4, 8].contains(number)) value = number;
    case 'pos':
      value = _position(text);
    case 'after':
      if (text.length == 21) {
        final dir = parseWireInteger(text.substring(0, 3), 100, 999);
        final file = parseWireInteger(text.substring(13, 17), 1, 9999);
        value = dir << 16 | file;
      }
    case 'av':
      value = parseAvText(text);
    case 'tv':
      value = parseTvText(text);
    case 'sv':
      value = parseSvText(text);
    case 'xv' || 'flashxv':
      value = parseXvText(text);
    case 'WBMode':
      value = wbModeTable.valueOf(text);
    case 'meteringMode':
      value = meteringModeTable.valueOf(text);
    case 'effect':
      value = effectTable.valueOf(text);
    case 'stillSize':
      value = stillSizeTable.lookup(text);
    case 'movieSize':
      value = movieSizeTable.lookup(text);
    case 'ssid' || 'echo' || 'key':
      final min = name == 'key' ? 8 : 1;
      final max = name == 'key' ? 63 : 32;
      if (text.length >= min &&
          text.length <= max &&
          text.codeUnits.every(
            (c) =>
                cIsDigit(c) ||
                c == 95 ||
                c >= 65 && c <= 90 ||
                c >= 97 && c <= 122,
          )) {
        value = text;
      }
    case 'comment':
      final prefix = text.length > 255 ? text.substring(0, 255) : text;
      if (prefix.codeUnits.every((c) => c >= 32 && c <= 126)) value = prefix;
    case 'datetime':
      value = _datetime(text);
    case 'gpgga':
      gps.parseGpgga(text);
      value = text;
    case 'gprmc':
      gps.parseGprmc(text);
      value = text;
    case 'latlng':
      gps.parseLatLng(text);
      value = text;
    default:
      throw StateError('Unknown parameter spec $name');
  }
  if (value == null) throw FormatException('Invalid $name', text);
  return value;
}

int? _enum(String text, List<String> names) {
  for (var i = 0; i < names.length; i++) {
    if (cEqualsIgnoreCase(text, names[i])) return i;
  }
  return null;
}

/// `FUN_a02bca2e`: rejects a comma only in the initial digit run, then uses
/// signed decimal `strtol`, allowing whitespace/signs/nonnumeric suffixes.
int parseWireInteger(String text, int min, int max) {
  final value = cString(text);
  var i = 0;
  while (i < value.length && cIsDigit(value.codeUnitAt(i))) {
    i++;
  }
  if (i < value.length && value.codeUnitAt(i) == 44) {
    throw const FormatException('Comma after numeric prefix');
  }
  final number = cStrtol(value);
  if (number < min || number > max) throw const FormatException('Out of range');
  return number;
}

int? _position(String text) {
  if (text.length < 3 || text.length > 7) return null;
  final comma = text.indexOf(',');
  if (comma < 0) return null;
  final x = text.substring(0, comma);
  if (!x.codeUnits.every(cIsDigit)) return null;
  final a = cStrtol(x);
  final b = parseWireInteger(text.substring(comma + 1), 0, 100);
  return a <= 100 ? b << 16 | a : null;
}

final _datePattern = RegExp(
  r'^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}$',
);
String? _datetime(String text) {
  if (text.length != 19 || !_datePattern.hasMatch(text)) return null;
  final year = int.parse(text.substring(0, 4));
  final month = int.parse(text.substring(5, 7));
  final day = int.parse(text.substring(8, 10));
  final hour = int.parse(text.substring(11, 13));
  final minute = int.parse(text.substring(14, 16));
  final second = int.parse(text.substring(17));
  return year >= 2015 &&
          year <= 2127 &&
          month >= 1 &&
          month <= 12 &&
          day >= 1 &&
          day <= 31 &&
          hour <= 23 &&
          minute <= 59 &&
          second <= 59
      ? text
      : null;
}
