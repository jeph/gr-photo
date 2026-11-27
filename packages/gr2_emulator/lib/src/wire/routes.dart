/// Method/path records of firmware table 0xa033be1c.
library;

import 'package:gr2_emulator/src/wire/c_text.dart';

/// One firmware route. Method names are the daemon's uppercase tokens;
/// paths use ASCII case folding except literal characters in photo patterns
/// (`FUN_a02bbc9a`, `FUN_a02bbaf2`; research/protocol/gr2-http-api.md §3.2).
final class WireRoute {
  /// A table record, in original order.
  const new(this.id, this.method, this.path, this.group, {this.mask = 0});

  /// Zero-based route table index.
  final int id;

  /// GET, POST, PUT or OPTIONS.
  final String method;

  /// Canonical path; braces identify the firmware photo patterns.
  final String path;

  /// WebAPI handler group (focus uses groups 15 and 16).
  final int group;

  /// Property writer mask for group 4, otherwise zero.
  final int mask;

  /// The copied photo fragment, without `/info`, or empty for exact routes.
  String fragment(String uri) {
    if (!path.contains('{')) return '';
    final value = wirePath(uri).substring(11);
    return path.endsWith('/info')
        ? value.substring(0, value.length - 5)
        : value;
  }
}

/// Path before the first query delimiter, without any URL decoding.
String wirePath(String uri) => cString(uri).split('?').first;

/// Complete 52-record method/path table, in firmware first-match order.
const List<WireRoute> wireRoutes = [
  WireRoute(0, 'GET', '/v1/dirs', 3),
  WireRoute(1, 'GET', '/v1/photos', 3),
  WireRoute(2, 'GET', '/v1/photos/{dir}', 3),
  WireRoute(3, 'GET', '/v1/photos/{idx}', 1),
  WireRoute(4, 'GET', '/v1/photos/{dir}/{file}', 1),
  WireRoute(5, 'GET', '/v1/photos/latest', 1),
  WireRoute(6, 'GET', '/v1/photos/current', 1),
  WireRoute(7, 'GET', '/v1/photos/{idx}/info', 2),
  WireRoute(8, 'GET', '/v1/photos/{dir}/{file}/info', 2),
  WireRoute(9, 'GET', '/v1/photos/latest/info', 2),
  WireRoute(10, 'GET', '/v1/photos/current/info', 2),
  WireRoute(11, 'GET', '/v1/props', 4, mask: 0x8777),
  WireRoute(12, 'GET', '/v1/props/camera', 4, mask: 0x7),
  WireRoute(13, 'GET', '/v1/props/lens', 4, mask: 0x700),
  WireRoute(14, 'GET', '/v1/props/device', 4, mask: 0x70),
  WireRoute(15, 'GET', '/v1/variables', 4, mask: 0x8666),
  WireRoute(16, 'GET', '/v1/variables/camera', 4, mask: 0x6),
  WireRoute(17, 'GET', '/v1/variables/lens', 4, mask: 0x600),
  WireRoute(18, 'GET', '/v1/variables/device', 4, mask: 0x60),
  WireRoute(19, 'GET', '/v1/status', 4, mask: 0x8222),
  WireRoute(20, 'GET', '/v1/status/camera', 4, mask: 0x2),
  WireRoute(21, 'GET', '/v1/status/lens', 4, mask: 0x200),
  WireRoute(22, 'GET', '/v1/status/device', 4, mask: 0x20),
  WireRoute(23, 'GET', '/v1/params', 4, mask: 0x444),
  WireRoute(24, 'GET', '/v1/params/camera', 4, mask: 0x4),
  WireRoute(25, 'GET', '/v1/params/lens', 4, mask: 0x400),
  WireRoute(26, 'GET', '/v1/params/device', 4, mask: 0x40),
  WireRoute(27, 'GET', '/v1/constants', 4, mask: 0x111),
  WireRoute(28, 'GET', '/v1/constants/camera', 4, mask: 0x1),
  WireRoute(29, 'GET', '/v1/constants/lens', 4, mask: 0x100),
  WireRoute(30, 'GET', '/v1/constants/device', 4, mask: 0x10),
  WireRoute(31, 'GET', '/v1/liveview', 5),
  WireRoute(32, 'GET', '/v1/display', 5),
  WireRoute(33, 'GET', '/v1/changes', 6),
  WireRoute(34, 'GET', '/v1/ping', 0),
  WireRoute(35, 'GET', '/v1/apis', 23),
  WireRoute(36, 'POST', '/v1/camera/shoot', 11),
  WireRoute(37, 'POST', '/v1/camera/shoot/start', 11),
  WireRoute(38, 'POST', '/v1/camera/shoot/finish', 12),
  WireRoute(39, 'POST', '/v1/lens/focus/lock', 15),
  WireRoute(40, 'POST', '/v1/lens/focus/unlock', 16),
  WireRoute(41, 'POST', '/v1/liveview/zoom', 17),
  WireRoute(42, 'POST', '/v1/device/finish', 19),
  WireRoute(43, 'POST', '/v1/ping', 21),
  WireRoute(44, 'PUT', '/v1/params/camera', 7),
  WireRoute(45, 'PUT', '/v1/params/device', 9),
  WireRoute(46, 'OPTIONS', '/v1/params/camera', 10),
  WireRoute(47, 'OPTIONS', '/v1/params/device', 10),
  WireRoute(48, 'GET', '/_gr/objs', 3),
  WireRoute(49, 'GET', '/_gr/p', 22),
  WireRoute(50, 'POST', '/_gr', 20),
  WireRoute(51, 'POST', '/_gr/shell', 18),
];

final _directory = RegExp(r'^[0-9]{3}[0-9A-Za-z_]{5}$');
final _file = RegExp(
  r'^[0-9]{3}[0-9A-Za-z_]{5}/[0-9A-Za-z_]{4}[0-9]{4}\.[0-9A-Za-z_]{3}$',
);
final _index = RegExp(r'^[0-9]{1,4}$');

/// Finds the first matching record, or null for the daemon's HTML 404.
/// Parameters and the daemon's intake size limits are separate from matching.
WireRoute? matchRoute(String method, String uri) {
  final path = wirePath(uri);
  for (final route in wireRoutes) {
    if (route.method != method) continue;
    if (!route.path.contains('{')) {
      if (cEqualsIgnoreCase(path, route.path)) return route;
      continue;
    }
    if (!cMatchesIgnoreCaseAt(path, 0, '/v1/photos/')) continue;
    var fragment = path.substring(11);
    if (route.path.endsWith('/info')) {
      if (!fragment.endsWith('/info')) continue;
      fragment = fragment.substring(0, fragment.length - 5);
    }
    final pattern = route.path.contains('{file}')
        ? _file
        : route.path.contains('{dir}')
        ? _directory
        : _index;
    final match = pattern.firstMatch(fragment);
    if (match != null && match.end == fragment.length) return route;
  }
  return null;
}
