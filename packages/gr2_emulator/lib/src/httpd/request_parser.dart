/// The daemon's request parsing, ported rule for rule: which bytes end the
/// header block, how the request line and the headers are read, and how a
/// URI is classified and checked against the method rules.
///
/// Everything here is a pure function of the receive buffer, so the odd
/// corners of the firmware's scanners are kept: they are what a client can
/// see.
library;

import 'dart:typed_data';

import 'package:gr2_emulator/src/httpd/httpd_options.dart';

const _tab = 0x09;
const _lf = 0x0a;
const _cr = 0x0d;
const _sp = 0x20;
const _dot = 0x2e;

/// The method tokens in the order the request line parser tries them
/// (`FUN_a02c26da`). The match is case-sensitive and by prefix.
const _methodTokens = [
  'GET',
  'PUT',
  'HEAD',
  'POST',
  'TRACE',
  'DELETE',
  'CONNECT',
  'OPTIONS',
];

/// The methods that survive the second test, in `FUN_a02c3954`.
const _servedMethods = {'GET', 'HEAD', 'POST', 'PUT', 'OPTIONS'};

/// The headers the daemon reads, in the order `FUN_a02c20a4` looks for
/// them. Nothing else in a request is read.
const recognisedHeaders = [
  'Connection',
  'Accept',
  'Accept-Charset',
  'Accept-Encoding',
  'Accept-Language',
  'Authorization',
  'Host',
  'Range',
  'User-Agent',
  'Content-Length',
  'Content-Type',
  'Sec-WebSocket-Key',
];

bool _blank(int byte) => byte == _sp || byte == _tab;

bool _digit(int byte) => byte >= 0x30 && byte <= 0x39;

int _lower(int byte) => byte >= 0x41 && byte <= 0x5a ? byte + 0x20 : byte;

/// `FUN_a0315862`: equality that folds only `A`-`Z`.
bool _sameIgnoringCase(String a, String b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (_lower(a.codeUnitAt(i)) != _lower(b.codeUnitAt(i))) return false;
  }
  return true;
}

/// `FUN_a03158bc` on a string: whether [text] has [word] at [offset],
/// folding only `A`-`Z`.
bool _hasAt(String text, int offset, String word) =>
    offset + word.length <= text.length &&
    _sameIgnoringCase(text.substring(offset, offset + word.length), word);

/// Whether the lower-cased `Host` value [host] names [accepted]: as a
/// prefix for [cameraHostName], otherwise followed by nothing or by `:`
/// and decimal digits (`Gr2HttpdOptions.acceptedHosts`). A `,` also ends
/// the name: it starts the next value of a joined header, and when
/// `Host: localhost:8080` is the last header and at most one body byte
/// follows the blank line, the header scanner joins one for it, finding its
/// `host:` again inside the value (`localhost:8080,8080`; `FUN_a02c1c14`).
bool _hostMatches(String host, String accepted) {
  if (accepted.isEmpty || !_hasAt(host, 0, accepted)) return false;
  if (_sameIgnoringCase(accepted, cameraHostName)) return true;
  var at = accepted.length;
  if (at < host.length && host.codeUnitAt(at) == 0x3a) {
    final digits = ++at;
    while (at < host.length && _digit(host.codeUnitAt(at))) {
      at++;
    }
    if (at == digits) return false;
  }
  return at == host.length || host.codeUnitAt(at) == 0x2c;
}

/// A C string's view of [bytes]: the firmware stores values by length but
/// reads them up to the first zero byte.
String _cString(Uint8List bytes, int start, int end) {
  var stop = start;
  while (stop < end && bytes[stop] != 0) {
    stop++;
  }
  return String.fromCharCodes(bytes, start, stop);
}

/// Whether the first [length] bytes of [rx] hold the end of a header block
/// as the request reader `FUN_a02c3954` tests it.
///
/// The reader counts matching bytes of `\r\n\r\n` and starts over on a
/// mismatch without looking at the mismatching byte again, so `\r\r\n\r\n`
/// does not end a header block.
bool headerComplete(Uint8List rx, int length) {
  const terminator = [_cr, _lf, _cr, _lf];
  var matched = 0;
  for (var i = 0; i < length; i++) {
    if (rx[i] != terminator[matched]) {
      matched = 0;
      continue;
    }
    matched++;
    if (matched > 3) return true;
  }
  return false;
}

/// Where the body starts: after the first `\r\n\r\n` in [rx], found by a
/// plain search (`FUN_a02bb072` state 0), or -1.
int bodyStart(Uint8List rx, int length) {
  for (var i = 0; i < length - 3; i++) {
    if (rx[i] == _cr &&
        rx[i + 1] == _lf &&
        rx[i + 2] == _cr &&
        rx[i + 3] == _lf) {
      return i + 4;
    }
  }
  return -1;
}

/// The firmware's decimal reader `FUN_a03159d4`, as an unsigned 32-bit
/// number.
///
/// It checks nothing: a text of more than 10 characters is 0, and every
/// character counts as its code minus `0x30` times its power of ten, with
/// 32-bit overflow. `Content-Length` goes through it.
int firmwareDecimal(String text) {
  if (text.length > 10) return 0;
  var value = 0;
  for (var i = 0; i < text.length; i++) {
    var power = 1;
    for (var k = text.length - 1 - i; k > 0; k--) {
      power *= 10;
    }
    value = (value + power * (text.codeUnitAt(i) - 0x30)) & 0xffffffff;
  }
  return value;
}

/// What a request URI names (`FUN_a02c22cc`).
enum UriKind {
  /// Kind 0: a file below the document root.
  file,

  /// Kind 1: handed to the web API.
  webApi,

  /// Kind 2: `.shtml`, which this build answers with the 404 page.
  shtml,
}

/// Classifies [uri] as `FUN_a02c22cc` does.
///
/// A web API URI has `v` and a digit, or `_gr`, after its first character,
/// or ends in `.cgi`; one that ends in `.shtml` is kind 2. URIs shorter
/// than 4 characters are files. The firmware also means to accept `.cgi`
/// and `.shtml` before a `?`, but it tests the fixed positions 4 and 6 of
/// the URI for the `?` instead of the character after the match
/// (`ldrb r0,[r4,r7]` at `0xa02c236c` and `0xa02c2396`), so `/a.cgi?x` is a
/// file and `/abc?.cgi.` is a web API URI.
UriKind classifyUri(String uri) {
  final length = uri.length;
  if (length >= 0x240 || length < 4) return UriKind.file;
  final second = uri.codeUnitAt(1);
  if (second == 0x76) {
    if (_digit(uri.codeUnitAt(2))) return UriKind.webApi;
  } else if (uri.startsWith('_gr', 1)) {
    return UriKind.webApi;
  }
  for (var offset = 0; offset < length; offset++) {
    if (length - offset < 4) break;
    if (_hasAt(uri, offset, '.cgi') &&
        (offset + 4 == length || uri.codeUnitAt(4) == 0x3f)) {
      return UriKind.webApi;
    }
    if (_hasAt(uri, offset, '.shtml') &&
        (offset + 6 == length || uri.codeUnitAt(6) == 0x3f)) {
      return UriKind.shtml;
    }
  }
  return UriKind.file;
}

/// The outcome of [parseRequest].
sealed class RequestOutcome {
  const new();
}

/// The request is answered with one of the daemon's pages.
final class RequestRejected extends RequestOutcome {
  /// A page with [status].
  const new(this.status, {this.head = false});

  /// 400, 404 or 414.
  final int status;

  /// The request line named `HEAD` before it failed, so the page goes out
  /// without its HTML (`FUN_a02c26da` sets the method early).
  final bool head;
}

/// A request line and headers the daemon accepts.
final class ParsedRequest extends RequestOutcome {
  /// The parsed parts.
  const new({
    required this.method,
    required this.uri,
    required this.kind,
    required this.keepAlive,
    required this.headers,
  });

  /// `GET`, `HEAD`, `POST`, `PUT` or `OPTIONS`.
  final String method;

  /// The request URI as written, query included.
  final String uri;

  /// What [uri] names.
  final UriKind kind;

  /// The daemon keeps the connection after the answer: true for HTTP/1.1,
  /// false for HTTP/1.0, then set by `Connection: Keep-Alive` and cleared
  /// by `Connection: close` (whole value, any case; `FUN_a02c3954`).
  final bool keepAlive;

  /// The recognised headers the request carried, by the spelling in
  /// [recognisedHeaders]. A repeated header's values are joined with `,`.
  final Map<String, String> headers;

  /// Whether this is a `HEAD` request.
  bool get head => method == 'HEAD';

  /// The `Content-Length` value, or empty.
  String get contentLength => headers['Content-Length'] ?? '';

  /// The `Sec-WebSocket-Key` value, or empty.
  String get webSocketKey => headers['Sec-WebSocket-Key'] ?? '';
}

/// Parses the first [length] bytes of [rx], which hold a complete header
/// block, as `FUN_a02c3954` does once it has seen the terminator.
///
/// In order: the request line (`FUN_a02c26da`; any failure is the 400 page,
/// a URI longer than [maxValueLength] the 414 page), the second method test
/// (`TRACE`, `DELETE` and `CONNECT` parse but get the 400 page), the
/// headers (`FUN_a02c20a4`; a value longer than [maxValueLength] is the 414
/// page, HTTP/1.1 without `Host` the 404 page), and the host name test
/// (`FUN_a02c23b4`; the 400 page). [acceptedHosts] is described at
/// `Gr2HttpdOptions.acceptedHosts`.
///
/// A `Host` value of exactly [maxValueLength] bytes has no terminator in
/// its slot, and the firmware's name test copies it with a length it never
/// set: memory corruption, which the emulator does not follow. It tests
/// such a value like any other \[design\].
RequestOutcome parseRequest(
  Uint8List rx,
  int length, {
  int maxValueLength = 576,
  List<String>? acceptedHosts = const [cameraHostName],
}) {
  final reader = _Reader(rx, length, maxValueLength);
  final lineStatus = reader.requestLine();
  if (lineStatus != 0) return RequestRejected(lineStatus, head: reader.head);
  if (!_servedMethods.contains(reader.method)) {
    return const RequestRejected(400);
  }
  final head = reader.head;
  final version = reader.version;
  // FUN_a02c2b6c: the first digit after the dot decides between 1.1 and
  // 1.0.
  final http11 = version.codeUnitAt(version.indexOf('.') + 1) == 0x31;
  for (final name in recognisedHeaders) {
    final found = reader.scanHeader(name);
    if (found == null) return RequestRejected(414, head: head);
    if (name == 'Host' && !found && http11) {
      return RequestRejected(404, head: head);
    }
  }
  final headers = reader.headers;
  if (http11) {
    final host = String.fromCharCodes(
      (headers['Host'] ?? '').codeUnits.map(_lower),
    );
    if (host.isEmpty) return RequestRejected(400, head: head);
    if (acceptedHosts != null &&
        !acceptedHosts.any((name) => _hostMatches(host, name))) {
      return RequestRejected(400, head: head);
    }
  }
  final connection = headers['Connection'] ?? '';
  var keepAlive = version.length <= 7 || version.codeUnitAt(7) != 0x30;
  if (_sameIgnoringCase(connection, 'Keep-Alive')) keepAlive = true;
  if (_sameIgnoringCase(connection, 'close')) keepAlive = false;
  return ParsedRequest(
    method: reader.method,
    uri: reader.uri,
    kind: classifyUri(reader.uri),
    keepAlive: keepAlive,
    headers: headers,
  );
}

final class _Reader {
  new(this.rx, this.length, this.maxValue);

  final Uint8List rx;
  final int length;
  final int maxValue;

  String method = '';
  bool head = false;
  String uri = '';
  String version = '';
  final Map<String, String> headers = {};

  int _skipBlanks(int from) {
    var i = from;
    while (i < length && _blank(rx[i])) {
      i++;
    }
    return i;
  }

  bool _startsWith(int at, String token) {
    if (at + token.length > length) return false;
    for (var i = 0; i < token.length; i++) {
      if (rx[at + i] != token.codeUnitAt(i)) return false;
    }
    return true;
  }

  /// `FUN_a02c26da`: 0, or the status of the page.
  int requestLine() {
    var i = _skipBlanks(0);
    final token = _methodTokens.where((t) => _startsWith(i, t)).firstOrNull;
    if (token == null) return 400;
    method = token;
    head = token == 'HEAD';
    i += token.length;
    if (i >= length || !_blank(rx[i])) return 400;
    i = _skipBlanks(i);
    // The URI runs to the next space; a tab or a line end does not end it.
    final uriStart = i;
    while (i < length && rx[i] != _sp) {
      i++;
    }
    if (i >= length) return 400;
    if (i - uriStart > maxValue) return 414;
    uri = _cString(rx, uriStart, i);
    final versionStart = _skipBlanks(i);
    if (length - versionStart - 1 <= versionStart - i) return 400;
    // The version is every byte above a space up to the first CR LF.
    final token2 = <int>[];
    for (i = versionStart; ; i++) {
      // The firmware does not bound this search; a buffer without a line
      // end here cannot hold a valid request \[inferred\].
      if (i + 1 >= length) return 400;
      final byte = rx[i];
      if (byte == _cr && rx[i + 1] == _lf) break;
      if (byte <= _sp) continue;
      token2.add(byte);
      if (token2.length >= maxValue) return 400;
    }
    final text = String.fromCharCodes(token2);
    if (!_validVersion(text)) return 400;
    version = text;
    return 0;
  }

  /// `HTTP/` in any case, a major number equal to 1, a dot, and digits of
  /// which the first is 0 or 1: `HTTP/1.0`, `HTTP/1.1`, but also
  /// `HTTP/01.10`.
  static bool _validVersion(String text) {
    if (!_hasAt(text, 0, 'HTTP/') || text.length == 5) return false;
    var dot = 5;
    while (text.codeUnitAt(dot) != _dot) {
      if (!_digit(text.codeUnitAt(dot))) return false;
      dot++;
      if (dot >= text.length) return false;
    }
    if (_major(text.substring(5, dot)) != 1) return false;
    final minor = dot + 1;
    if (minor >= text.length) return false;
    for (var i = minor; i < text.length; i++) {
      if (!_digit(text.codeUnitAt(i))) return false;
    }
    final first = text.codeUnitAt(minor);
    return first == 0x30 || first == 0x31;
  }

  /// `FUN_a02c2c06`: the decimal value of [digits], or -1 when it has more
  /// than 10 digits or exceeds `0x7fffffff`.
  static int _major(String digits) {
    if (digits.length > 10) return -1;
    final value = digits.isEmpty ? 0 : int.parse(digits);
    return value > 0x7fffffff ? -1 : value;
  }

  /// `FUN_a02c1c14` for one header [name]: whether the header is present,
  /// or null when its value does not fit (the 414 page).
  ///
  /// The scanner walks the whole receive buffer, request line and any body
  /// bytes included. It compares the name without regard to case at
  /// position 0 and after every space, tab or line feed; where no such
  /// character lies ahead it moves on one byte at a time, so a name can
  /// also match inside the last token of the buffer. After the name come
  /// optional blanks, a colon, optional blanks, and the value up to CR LF,
  /// kept with its trailing blanks. The first occurrence sets the value,
  /// each later one appends `,` and its value (`FUN_a02c15f8`).
  bool? scanHeader(String name) {
    final end = length - name.length;
    var found = 0;
    for (var at = 0; at < end; at++) {
      if (!_nameAt(at, name)) {
        for (var ahead = at; ahead < end; ahead++) {
          final byte = rx[ahead];
          if (_blank(byte) || byte == _lf) {
            at = ahead;
            break;
          }
        }
        continue;
      }
      final colon = _skipBlanks(at + name.length);
      if (colon >= length || rx[colon] != 0x3a) continue;
      found++;
      at = _skipBlanks(colon + 1);
      for (var stop = at; stop + 1 < length; stop++) {
        if (rx[stop] != _cr || rx[stop + 1] != _lf) continue;
        if (!_store(name, at, stop, replace: found == 1)) return null;
        break;
      }
    }
    return found != 0;
  }

  bool _nameAt(int at, String name) {
    for (var i = 0; i < name.length; i++) {
      if (_lower(rx[at + i]) != _lower(name.codeUnitAt(i))) return false;
    }
    return true;
  }

  bool _store(String name, int start, int stop, {required bool replace}) {
    final size = stop - start;
    if (size > maxValue) return false;
    final value = _cString(rx, start, stop);
    if (replace) {
      headers[name] = value;
      return true;
    }
    final before = headers[name] ?? '';
    // When the first value filled its slot to the last byte, the
    // firmware's append finds no terminator and writes before the slot
    // (`FUN_a02c15f8`): memory corruption, which the emulator does not
    // follow. Its length test gives the 414 page \[design\].
    if (before.length + size + 1 > maxValue) return false;
    headers[name] = '$before,$value';
    return true;
  }
}

/// The page [resolveTarget] answers a request with before any handler
/// runs.
final class TargetRejected {
  /// A page with [status].
  const new(this.status, {this.allowPost});

  /// 405 or 500.
  final int status;

  /// For a 405: `Allow: GET,POST` (true) or `Allow: GET,HEAD` (false).
  final bool? allowPost;
}

/// The length of the document root the firmware puts before the URI's
/// path: `H:/DCIM` for the card, `I:/DCIM` for the internal memory
/// (`FUN_a02b46e8`, `FUN_a02c269c`).
const documentRootLength = 7;

/// The method rules and the path length test of `FUN_a02c3e3c`, or null
/// when the request goes on to its handler.
///
/// `PUT` anywhere but on a web API path, `POST` anywhere but on a web API
/// path, and `HEAD` on a web API or `.shtml` path get the 405 page. Then
/// the file path `FUN_a02c3d70` builds for every kind of URI must fit
/// [maxPathLength], otherwise the 500 page: the document root, a `/` when
/// the URI does not start with one, the URI up to its first `?`, and
/// `index.html` when that ends in `/`.
TargetRejected? resolveTarget(
  ParsedRequest request, {
  int maxPathLength = 255,
}) {
  final kind = request.kind;
  switch (request.method) {
    case 'PUT' when kind != UriKind.webApi:
      return TargetRejected(405, allowPost: kind == UriKind.shtml);
    case 'POST' when kind != UriKind.webApi:
      return const TargetRejected(405, allowPost: false);
    case 'HEAD' when kind != UriKind.file:
      return const TargetRejected(405, allowPost: true);
  }
  final uri = request.uri;
  final query = uri.indexOf('?');
  final path =
      '${uri.startsWith('/') ? '' : '/'}'
      '${query < 0 ? uri : uri.substring(0, query)}';
  final length =
      documentRootLength + path.length + (path.endsWith('/') ? 10 : 0);
  return length > maxPathLength ? const TargetRejected(500) : null;
}
