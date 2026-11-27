import 'dart:convert';

import 'package:gr2_emulator/src/httpd/http_texts.dart' as texts;
import 'package:test/test.dart';

void main() {
  // Status text/body pairs in the firmware table at 0xa038a90c.
  const reasons = <int, String>{
    200: 'OK',
    400: 'Bad Request',
    404: 'Not Found',
    405: 'Method Not Allowed',
    413: 'Request Entity Too Large',
    414: 'Request-URI Too Large',
    500: 'Internal Server Error',
  };

  for (final entry in reasons.entries) {
    test('status line ${entry.key} has no terminator', () {
      expect(
        ascii.encode(texts.statusLine(entry.key)),
        ascii.encode('HTTP/1.1 ${entry.key} ${entry.value}'),
      );
    });
    if (entry.key < 400) continue;
    for (final head in [false, true]) {
      test('status page ${entry.key}, HEAD=$head', () {
        final status = '${entry.key} ${entry.value}';
        final body = head
            ? ''
            : '<html>\r\n<head>\r\n<title>$status</title>\r\n</head>\r\n'
                  '<body>\r\n<h1>${entry.value}</h1>\r\n</body>\r\n'
                  '</html>\r\n';
        expect(
          texts.statusPage(entry.key, head: head),
          ascii.encode(
            'HTTP/1.1 $status\r\n'
            'Server: server\r\n'
            'Connection: close\r\n'
            'Content-Type: text/html\r\n\r\n$body',
          ),
        );
      });
    }
  }

  for (final post in [false, true]) {
    test('405 Allow header, POST=$post', () {
      expect(
        texts.statusPage(405, head: true, allowPost: post),
        ascii.encode(
          'HTTP/1.1 405 Method Not Allowed\r\n'
          'Server: server\r\n'
          'Allow: ${post ? 'GET,POST' : 'GET,HEAD'}\r\n'
          'Connection: close\r\n'
          'Content-Type: text/html\r\n\r\n',
        ),
      );
    });
  }

  // FUN_a02bb31a; literals 0xa02bb63c through 0xa02bb988.
  const cache =
      'Cache-Control: no-cache, no-store, max-age=0, must-revalidate\r\n'
      'Pragma: no-cache\r\n'
      'Expires: 0\r\n'
      'Max-Age: 0\r\n';
  for (final origin in ['*', 'http://example.test']) {
    for (final type in [
      'application/json',
      'image/jpeg',
      'image/x-adobe-dng',
      'video/quicktime',
    ]) {
      test('API header $type, origin=$origin', () {
        expect(
          texts.apiHeader(
            contentLength: 12345,
            allowOrigin: origin,
            contentType: type,
          ),
          ascii.encode(
            'HTTP/1.1 200 OK\r\nServer: server\r\n$cache'
            'Connection: close\r\nAccept-Ranges: bytes\r\n'
            'Content-Length:12345\r\n'
            'Access-Control-Allow-Origin: $origin\r\n'
            'Content-Type: $type\r\n\r\n',
          ),
        );
      });
    }
    test('OPTIONS origin=$origin', () {
      expect(
        texts.optionsAnswer(origin),
        ascii.encode(
          'HTTP/1.1 200 OK\r\nServer: server\r\n$cache'
          'Access-Control-Allow-Origin: $origin\r\n'
          'Access-Control-Allow-Methods: PUT\r\n'
          'Access-Control-Max-Age: 1728000\r\n'
          'Connection: close\r\nContent-Length:0\r\n\r\n',
        ),
      );
    });
  }

  test('MJPEG opening and trailer preserve nonstandard delimiter', () {
    // 0xa033bdc0, 0xa02bb19c, 0xa02bb1b4, 0xa02bb9b4.
    expect(
      texts.liveViewHeader(),
      ascii.encode(
        'HTTP/1.1 200 OK\r\nServer: server\r\n$cache'
        'Content-Type: multipart/x-mixed-replace; '
        'boundary=--boundarydonotcross\r\n\r\n'
        '--boundarydonotcross\r\nContent-type: image/jpg\r\n\r\n',
      ),
    );
    expect(
      ascii.encode(texts.liveViewTrailer),
      ascii.encode(
        '\r\n\r\n--boundarydonotcross\r\nContent-type: image/jpg\r\n\r\n',
      ),
    );
    expect(ascii.encode(texts.liveViewTrailer), hasLength(53));
  });

  test('WebSocket handshake hashes the key with the firmware GUID', () {
    // FUN_a02c118e, handshake prefix 0xa033d230; RFC 6455 vector.
    expect(
      texts.webSocketAccept('dGhlIHNhbXBsZSBub25jZQ=='),
      ascii.encode(
        'HTTP/1.1 101 Switching Protocols\r\n'
        'Upgrade: WebSocket\r\nConnection: Upgrade\r\n'
        'Sec-WebSocket-Accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo=\r\n\r\n',
      ),
    );
  });

  test('WebSocket sends unmasked final text including trailing LF', () {
    const message = '{"errCode": 200,"errMsg": "OK"}\n';
    expect(texts.webSocketFrame(ascii.encode(message)), [
      0x81,
      32,
      ...ascii.encode(message),
    ]);
  });

  test('WebSocket permits zero through 100 bytes, drops longer messages', () {
    // FUN_a02c1584 compares unsigned length with 100 before sending.
    expect(texts.webSocketFrame([]), [0x81, 0]);
    final message = List<int>.filled(100, 0x61);
    expect(texts.webSocketFrame(message), [0x81, 100, ...message]);
    expect(texts.webSocketFrame(List<int>.filled(101, 0x61)), isNull);
  });
}
