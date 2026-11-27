/// The bytes the daemon and the web API response writer put on the wire,
/// as the firmware's strings fix them. Every text is a byte string: one
/// code unit per byte, encoded as Latin-1 (a code unit above 0xff throws).
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// The daemon's `SERVER_NAME`, printed after `Server: ` by both writers.
/// `RimHttpd` (`SERVER_SOFTWARE`) appears in no header (`FUN_a02c180e`).
const serverName = 'server';

/// The status texts of the daemon's table at `0xa038a90c` that the
/// emulator sends. 206 and 416 belong to plain files, which it does not
/// serve; the other eight entries (301, 302, 303, 305, 307, 401, 411, 501)
/// are never selected.
const _statusTexts = <int, String>{
  200: '200 OK',
  400: '400 Bad Request',
  404: '404 Not Found',
  405: '405 Method Not Allowed',
  413: '413 Request Entity Too Large',
  414: '414 Request-URI Too Large',
  500: '500 Internal Server Error',
};

/// The four header lines both web API blocks start with after the status
/// line and `Server` (`FUN_a02bb31a`).
const _noCache =
    'Cache-Control: no-cache, no-store, max-age=0, must-revalidate\r\n'
    'Pragma: no-cache\r\n'
    'Expires: 0\r\n'
    'Max-Age: 0\r\n';

/// What follows every live view JPEG: 53 bytes (`0xa02bb9b4`). The delimiter
/// line is the declared boundary as it stands, without the two dashes MIME
/// would add (research/protocol/gr2-http-api.md §8.5).
const liveViewTrailer =
    '\r\n\r\n--boundarydonotcross\r\nContent-type: image/jpg\r\n\r\n';

/// The status line the daemon's `FUN_a02c2d80` builds for [status]: always
/// `HTTP/1.1`, whatever the request said.
String statusLine(int status) => 'HTTP/1.1 ${_statusTexts[status]!}';

/// One of the daemon's own pages (`FUN_a02c2d80`, `FUN_a02c2e54`, entered at
/// `LAB_a02c37dc` of `FUN_a02c3682`).
///
/// The order is fixed by the header builder: `Server`, then the optional
/// `Allow`, then `Connection: close` and `Content-Type: text/html`, a blank
/// line and the HTML, which a `HEAD` request ([head]) does not get. There
/// is no `Date`: the clock hook `FUN_a0315e8c` fails.
///
/// [allowPost] adds `Allow: GET,POST` (true) or `Allow: GET,HEAD` (false)
/// to a 405.
Uint8List statusPage(int status, {bool head = false, bool? allowPost}) {
  final text = _statusTexts[status]!;
  final reason = text.substring(4);
  final out = StringBuffer()
    ..write('HTTP/1.1 $text\r\n')
    ..write('Server: $serverName\r\n');
  if (allowPost != null) {
    out.write('Allow: ${allowPost ? 'GET,POST' : 'GET,HEAD'}\r\n');
  }
  out
    ..write('Connection: close\r\n')
    ..write('Content-Type: text/html\r\n')
    ..write('\r\n');
  if (!head) {
    out.write(
      '<html>\r\n<head>\r\n<title>$text</title>\r\n</head>\r\n'
      '<body>\r\n<h1>$reason</h1>\r\n</body>\r\n</html>\r\n',
    );
  }
  return latin1.encode(out.toString());
}

/// The header block before every JSON, image and movie answer of the web
/// API (`FUN_a02bb31a`, flag bit 0; research/protocol/gr2-http-api.md
/// §2.3). `Content-Length` has no space after its colon (`0xa02bb774`).
Uint8List apiHeader({
  required int contentLength,
  required String allowOrigin,
  required String contentType,
}) => latin1.encode(
  'HTTP/1.1 200 OK\r\n'
  'Server: $serverName\r\n'
  '$_noCache'
  'Connection: close\r\n'
  'Accept-Ranges: bytes\r\n'
  'Content-Length:$contentLength\r\n'
  'Access-Control-Allow-Origin: $allowOrigin\r\n'
  'Content-Type: $contentType\r\n'
  '\r\n',
);

/// The whole answer to a routed `OPTIONS` (`FUN_a02bb31a`, flag bit 4).
Uint8List optionsAnswer(String allowOrigin) => latin1.encode(
  'HTTP/1.1 200 OK\r\n'
  'Server: $serverName\r\n'
  '$_noCache'
  'Access-Control-Allow-Origin: $allowOrigin\r\n'
  'Access-Control-Allow-Methods: PUT\r\n'
  'Access-Control-Max-Age: 1728000\r\n'
  'Connection: close\r\n'
  'Content-Length:0\r\n'
  '\r\n',
);

/// What precedes the first live view JPEG (`FUN_a02bb31a`, type 3): no
/// `Connection`, `Accept-Ranges`, `Content-Length` or
/// `Access-Control-Allow-Origin`, and the first delimiter and part header
/// already in it.
Uint8List liveViewHeader() => latin1.encode(
  'HTTP/1.1 200 OK\r\n'
  'Server: $serverName\r\n'
  '$_noCache'
  'Content-Type: multipart/x-mixed-replace; boundary=--boundarydonotcross'
  '\r\n\r\n'
  '--boundarydonotcross\r\n'
  'Content-type: image/jpg\r\n\r\n',
);

/// The answer to a `Sec-WebSocket-Key` (`FUN_a02c118e`, text at
/// `0xa033d230`): the only four lines the handshake sends.
Uint8List webSocketAccept(String key) {
  final digest = sha1.convert(
    latin1.encode('${key}258EAFA5-E914-47DA-95CA-C5AB0DC85B11'),
  );
  return latin1.encode(
    'HTTP/1.1 101 Switching Protocols\r\n'
    'Upgrade: WebSocket\r\n'
    'Connection: Upgrade\r\n'
    'Sec-WebSocket-Accept: ${base64.encode(digest.bytes)}\r\n'
    '\r\n',
  );
}

/// One change notification as the daemon frames it (`FUN_a02c1584`): `0x81`
/// (final, text), the length in one byte and the text, unmasked. A message
/// of more than 100 bytes is not sent: null.
Uint8List? webSocketFrame(List<int> message) {
  if (message.length > 100) return null;
  return Uint8List(message.length + 2)
    ..[0] = 0x81
    ..[1] = message.length
    ..setRange(2, message.length + 2, message);
}
