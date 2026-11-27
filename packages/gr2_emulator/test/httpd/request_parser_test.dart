import 'dart:convert';
import 'dart:typed_data';

import 'package:gr2_emulator/src/httpd/request_parser.dart';
import 'package:test/test.dart';

RequestOutcome parse(
  String text, {
  List<String>? hosts = const ['192.168.0.1'],
}) {
  final bytes = Uint8List.fromList(latin1.encode(text));
  return parseRequest(bytes, bytes.length, acceptedHosts: hosts);
}

ParsedRequest accepted(String text) => parse(text) as ParsedRequest;

int rejected(String text) => (parse(text) as RequestRejected).status;

const host = 'Host: 192.168.0.1\r\n';

void main() {
  group('saved-dump parser regressions', () {
    test('version controls are removed before validation (a02c26da)', () {
      // Byte 7 of the version decides HTTP/1.0 (a02c3954); with the
      // controls left in it would be the 1 of 1.0, not its 0.
      expect(accepted('GET / H\tT\x00TP/1.\t0\r\n\r\n').keepAlive, isFalse);
      expect(accepted('GET / H\tT\x00TP/1.\t1\r\n$host\r\n').keepAlive, isTrue);
    });

    test('Host validation and persistence use different version tests', () {
      // a02c2b6c reads the minor digit; a02c3954 reads a fixed byte.
      expect(rejected('GET / HTTP/01.10\r\n\r\n'), 404);
      final request = accepted('GET / HTTP/01.00\r\n\r\n');
      expect(request.keepAlive, isTrue);
    });

    test('headers include already received body bytes (a02c1c14)', () {
      final request = accepted(
        'POST /v1/x HTTP/1.1\r\n\r\nHost: 192.168.0.1\r\n'
        'Content-Length: 7\r\n',
      );
      expect(request.headers['Host'], '192.168.0.1');
      expect(request.contentLength, '7');
    });

    test(
      'stored strings stop at NUL but limits count raw bytes (a02c15f8)',
      () {
        final request = accepted(
          'GET /a\x00ignored HTTP/1.0\r\nAccept: x\x00ignored\r\n\r\n',
        );
        expect(request.uri, '/a');
        expect(request.headers['Accept'], 'x');
        expect(
          rejected('GET / HTTP/1.0\r\nAccept: \x00${'a' * 576}\r\n\r\n'),
          414,
        );
      },
    );

    test('missing Host wins over later oversized headers (a02c20a4)', () {
      final result = parse(
        'HEAD / HTTP/1.1\r\nRange: ${'a' * 577}\r\n\r\n',
      ) as RequestRejected;
      expect(result.status, 404);
      expect(result.head, isTrue);
    });

    test('the Host prefix need not end at a port separator (a02c23b4)', () {
      expect(
        parse('GET / HTTP/1.1\r\nHost: 192.168.0.123.example\r\n\r\n'),
        isA<ParsedRequest>(),
      );
    });

    test('576-byte URIs bypass API classification (a02c22cc)', () {
      expect(classifyUri('/v1/${'a' * 571}'), UriKind.webApi);
      expect(classifyUri('/v1/${'a' * 572}'), UriKind.file);
    });
  });

  group('header block end', () {
    bool complete(String text) {
      final bytes = Uint8List.fromList(latin1.encode(text));
      return headerComplete(bytes, bytes.length);
    }

    test('needs CR LF CR LF', () {
      expect(complete('GET / HTTP/1.0\r\n\r\n'), isTrue);
      expect(complete('GET / HTTP/1.0\r\n'), isFalse);
      expect(complete('GET / HTTP/1.0\n\n'), isFalse);
    });

    test('a mismatching byte is not looked at again', () {
      // After CR the scanner wants LF; the second CR resets it and is not
      // taken as a new start.
      expect(complete('GET / HTTP/1.0\r\r\n\r\n'), isFalse);
      expect(complete('GET / HTTP/1.0\r\r\n\r\n\r\n\r\n'), isTrue);
    });

    test('the body starts after the first plain match', () {
      final bytes = Uint8List.fromList(latin1.encode('A\r\r\n\r\nB\r\n\r\nC'));
      expect(bodyStart(bytes, bytes.length), 6);
      expect(bodyStart(bytes, 5), -1);
    });
  });

  group('request line', () {
    test('accepts the five served methods', () {
      for (final method in ['GET', 'HEAD', 'POST', 'PUT', 'OPTIONS']) {
        final request = accepted('$method /v1/x HTTP/1.1\r\n$host\r\n');
        expect(request.method, method);
        expect(request.uri, '/v1/x');
        expect(request.keepAlive, isTrue);
      }
    });

    test('TRACE, DELETE and CONNECT parse and get the 400 page', () {
      for (final method in ['TRACE', 'DELETE', 'CONNECT']) {
        expect(rejected('$method / HTTP/1.1\r\n$host\r\n'), 400);
      }
    });

    test('the method is matched with its case', () {
      expect(rejected('get / HTTP/1.1\r\n$host\r\n'), 400);
      expect(rejected('PATCH / HTTP/1.1\r\n$host\r\n'), 400);
      expect(rejected('GETX / HTTP/1.1\r\n$host\r\n'), 400);
    });

    test('blanks before the method and between the parts are skipped', () {
      final request = accepted(' \tGET \t /a.txt  \tHTTP/1.0\r\n\r\n');
      expect(request.uri, '/a.txt');
      expect(request.keepAlive, isFalse);
    });

    test('the URI ends at a space only', () {
      expect(accepted('GET /a\tb HTTP/1.0\r\n\r\n').uri, '/a\tb');
    });

    test('only HTTP/1.0 and HTTP/1.1 style versions pass', () {
      expect(rejected('GET / HTTP/2.0\r\n$host\r\n'), 400);
      expect(rejected('GET / HTTP/1.2\r\n$host\r\n'), 400);
      expect(rejected('GET / HTTP/1.\r\n$host\r\n'), 400);
      expect(rejected('GET / HTTP/.1\r\n$host\r\n'), 400);
      expect(rejected('GET / HTTP/1.1x\r\n$host\r\n'), 400);
      expect(rejected('GET / FTP/1.1\r\n$host\r\n'), 400);
      expect(rejected('GET /\r\n$host\r\n'), 400);
      expect(parse('GET / http/1.1\r\n$host\r\n'), isA<ParsedRequest>());
      expect(parse('GET / HTTP/01.10\r\n$host\r\n'), isA<ParsedRequest>());
    });

    test('a URI of 576 characters passes and 577 is the 414 page', () {
      final fits = '/${'a' * 575}';
      expect(accepted('GET $fits HTTP/1.0\r\n\r\n').uri, fits);
      expect(rejected('GET ${fits}a HTTP/1.0\r\n\r\n'), 414);
    });

    test('a failed HEAD line is remembered as HEAD', () {
      final outcome = parse('HEAD / HTTP/2.0\r\n\r\n') as RequestRejected;
      expect(outcome.status, 400);
      expect(outcome.head, isTrue);
      expect(
        (parse('GET / HTTP/2.0\r\n\r\n') as RequestRejected).head,
        isFalse,
      );
    });
  });

  group('headers', () {
    test('names match without regard to case', () {
      final request = accepted(
        'GET / HTTP/1.1\r\nhOsT:192.168.0.1\r\n'
        'sec-websocket-key \t: \t abc \r\n\r\n',
      );
      expect(request.headers['Host'], '192.168.0.1');
      // Blanks before the value go, blanks after it stay.
      expect(request.webSocketKey, 'abc ');
    });

    test('a repeated header is joined with a comma', () {
      final request = accepted(
        'GET / HTTP/1.1\r\n${host}Accept: a\r\nAccept: b\r\n\r\n',
      );
      expect(request.headers['Accept'], 'a,b');
    });

    test('other headers are not read', () {
      final request = accepted(
        'GET / HTTP/1.1\r\n${host}Expect: 100-continue\r\n'
        'Transfer-Encoding: chunked\r\nUpgrade: websocket\r\n\r\n',
      );
      expect(request.headers.keys, ['Host']);
    });

    test('a name matches after any space, tab or line feed', () {
      // The scanner does not know lines: a name inside a value counts.
      final request = accepted(
        'GET / HTTP/1.1\r\n${host}User-Agent: x Range: bytes=0-1\r\n\r\n',
      );
      expect(request.headers['Range'], 'bytes=0-1');
    });

    test('a value of 576 characters passes and 577 is the 414 page', () {
      final value = 'a' * 576;
      expect(
        accepted('GET / HTTP/1.1\r\n${host}Accept: $value\r\n\r\n')
            .headers['Accept'],
        value,
      );
      expect(
        rejected('GET / HTTP/1.1\r\n${host}Accept: ${value}a\r\n\r\n'),
        414,
      );
    });

    test('joined values share the 576 characters', () {
      final half = 'a' * 288;
      expect(
        rejected(
          'GET / HTTP/1.1\r\n${host}Accept: $half\r\nAccept: $half\r\n\r\n',
        ),
        414,
      );
      expect(
        accepted(
          'GET / HTTP/1.1\r\n${host}Accept: $half\r\n'
          'Accept: ${'a' * 287}\r\n\r\n',
        ).headers['Accept'],
        hasLength(576),
      );
    });

    test('HTTP/1.1 without Host is the 404 page, HTTP/1.0 needs none', () {
      expect(rejected('GET / HTTP/1.1\r\n\r\n'), 404);
      expect(parse('GET / HTTP/1.0\r\n\r\n'), isA<ParsedRequest>());
    });

    test('a too long value before Host wins over the missing Host', () {
      expect(rejected('GET / HTTP/1.1\r\nAccept: ${'a' * 577}\r\n\r\n'), 414);
    });
  });

  group('host name', () {
    test('must equal the camera address or start with it', () {
      expect(
        parse('GET / HTTP/1.1\r\nHost: 192.168.0.1:80\r\n\r\n'),
        isA<ParsedRequest>(),
      );
      expect(rejected('GET / HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n'), 400);
      expect(rejected('GET / HTTP/1.1\r\nHost:\r\n\r\n'), 400);
    });

    test('is not tested for HTTP/1.0', () {
      expect(
        parse('GET / HTTP/1.0\r\nHost: example.test\r\n\r\n'),
        isA<ParsedRequest>(),
      );
    });

    // The scanner also finds `host:` inside `localhost:8080` and joins its
    // port to the value (a02c1c14): `localhost:8080,8080`.
    int? status(String value, List<String> hosts) =>
        switch (parse('GET / HTTP/1.1\r\nHost: $value\r\n\r\n', hosts: hosts)) {
          RequestRejected(:final status) => status,
          ParsedRequest() => null,
        };

    test('is compared without case against the accepted list', () {
      expect(status('LOOPBACK.TEST:8080', ['loopback.test']), isNull);
      expect(status('loopback.test', ['Loopback.Test']), isNull);
      expect(status('LOCALHOST:8080', ['localhost']), isNull);
    });

    test('an added name matches whole or with a port only', () {
      const names = ['127.0.0.1', 'loopback.test'];
      expect(status('127.0.0.1', names), isNull);
      expect(status('127.0.0.1:8080', names), isNull);
      for (final value in [
        'loopback.test.example',
        '127.0.0.10',
        'loopback.test:',
        'loopback.test:80x',
        'loopback.tes',
      ]) {
        expect(status(value, names), 400, reason: value);
      }
    });

    test('the camera address keeps the firmware prefix rule', () {
      expect(status('192.168.0.1.example', ['loopback.test']), 400);
      expect(
        status('192.168.0.1.example', ['loopback.test', '192.168.0.1']),
        isNull,
      );
    });

    test('an empty entry matches nothing', () {
      expect(status(':80', ['']), 400);
    });

    test('null accepts any name but still wants a value', () {
      expect(
        parse('GET / HTTP/1.1\r\nHost: example.test\r\n\r\n', hosts: null),
        isA<ParsedRequest>(),
      );
      final empty = parse('GET / HTTP/1.1\r\nHost:\r\n\r\n', hosts: null);
      expect((empty as RequestRejected).status, 400);
    });
  });

  group('keep-alive flag', () {
    bool keeps(String version, [String connection = '']) =>
        accepted('GET / $version\r\n$host$connection\r\n').keepAlive;

    test('follows the version', () {
      expect(keeps('HTTP/1.1'), isTrue);
      expect(keeps('HTTP/1.0'), isFalse);
    });

    test('follows a Connection header that is exactly one of the two', () {
      expect(keeps('HTTP/1.1', 'Connection: close\r\n'), isFalse);
      expect(keeps('HTTP/1.1', 'Connection: CLOSE\r\n'), isFalse);
      expect(keeps('HTTP/1.0', 'Connection: keep-alive\r\n'), isTrue);
      expect(keeps('HTTP/1.0', 'Connection: Keep-Alive, Upgrade\r\n'), isFalse);
      expect(keeps('HTTP/1.1', 'Connection: close \r\n'), isTrue);
    });
  });

  group('URI kind', () {
    test('web API by prefix', () {
      expect(classifyUri('/v1/props'), UriKind.webApi);
      expect(classifyUri('/v9'), UriKind.file);
      expect(classifyUri('/v9x'), UriKind.webApi);
      expect(classifyUri('/vx/props'), UriKind.file);
      expect(classifyUri('/_gr'), UriKind.webApi);
      expect(classifyUri('/_gr/objs'), UriKind.webApi);
      expect(classifyUri('x_gr'), UriKind.webApi);
    });

    test('web API and .shtml by ending', () {
      expect(classifyUri('/a.cgi'), UriKind.webApi);
      expect(classifyUri('/a.CGI'), UriKind.webApi);
      expect(classifyUri('/a.shtml'), UriKind.shtml);
      expect(classifyUri('/a.cgix'), UriKind.file);
      expect(classifyUri('/100RICOH/R0010001.JPG'), UriKind.file);
      expect(classifyUri('/'), UriKind.file);
    });

    test('the query test looks at fixed positions', () {
      // The firmware reads the 5th and 7th character of the URI, not the
      // one after the match.
      expect(classifyUri('/a.cgi?x=1'), UriKind.file);
      expect(classifyUri('.cgi?x=1'), UriKind.webApi);
      expect(classifyUri('/abc?.cgi.'), UriKind.webApi);
      expect(classifyUri('.shtml?x'), UriKind.shtml);
      expect(classifyUri('/a.shtml?x'), UriKind.file);
    });
  });

  group('method rules', () {
    TargetRejected? target(String method, String uri) =>
        resolveTarget(accepted('$method $uri HTTP/1.1\r\n$host\r\n'));

    test('405 with its Allow variant', () {
      void expect405(String method, String uri, {required bool allowPost}) {
        final rejected = target(method, uri)!;
        expect(rejected.status, 405);
        expect(rejected.allowPost, allowPost);
      }

      expect405('HEAD', '/v1/ping', allowPost: true);
      expect405('HEAD', '/a.shtml', allowPost: true);
      expect405('POST', '/a.txt', allowPost: false);
      expect405('POST', '/a.shtml', allowPost: false);
      expect405('PUT', '/a.txt', allowPost: false);
      expect405('PUT', '/a.shtml', allowPost: true);
    });

    test('everything else goes on', () {
      expect(target('GET', '/a.txt?x=1'), isNull);
      expect(target('HEAD', '/a.txt'), isNull);
      expect(target('OPTIONS', '/a.txt'), isNull);
      expect(target('POST', '/v1/ping'), isNull);
      expect(target('PUT', '/v1/params/camera'), isNull);
      expect(target('OPTIONS', '/v1/params/camera'), isNull);
      expect(target('GET', '/a.shtml'), isNull);
    });

    test('a path that does not fit is the 500 page', () {
      // 7 characters of root and 248 of URI are the 255 that fit.
      expect(target('GET', '/${'a' * 247}'), isNull);
      final long = target('GET', '/${'a' * 248}')!;
      expect(long.status, 500);
      expect(long.allowPost, isNull);
      // A missing first slash is added, so it counts.
      expect(target('GET', 'a' * 247), isNull);
      expect(target('GET', 'a' * 248)!.status, 500);
      expect(target('GET', 'x_gr${'a' * 244}')!.status, 500);
    });

    test('the query does not count, index.html after a final slash does', () {
      expect(target('GET', '/${'a' * 247}?${'b' * 20}'), isNull);
      expect(target('GET', '/${'a' * 236}/'), isNull);
      expect(target('GET', '/${'a' * 237}/')!.status, 500);
      expect(target('GET', '/${'a' * 237}/?x')!.status, 500);
    });

    test('the limit is an option', () {
      expect(
        resolveTarget(
          accepted('GET /v1/ping HTTP/1.1\r\n$host\r\n'),
          maxPathLength: 15,
        ),
        isNull,
      );
      expect(
        resolveTarget(
          accepted('GET /v1/ping HTTP/1.1\r\n$host\r\n'),
          maxPathLength: 14,
        )!.status,
        500,
      );
    });
  });

  group('decimal reader', () {
    test('reads digits', () {
      expect(firmwareDecimal(''), 0);
      expect(firmwareDecimal('512'), 512);
      expect(firmwareDecimal('4294967295'), 4294967295);
    });

    test('checks nothing', () {
      expect(firmwareDecimal('12345678901'), 0);
      expect(firmwareDecimal('1a'), 10 + 0x61 - 0x30);
      expect(firmwareDecimal('-1'), ((0x2d - 0x30) * 10 + 1) & 0xffffffff);
      expect(firmwareDecimal('9999999999'), 9999999999 & 0xffffffff);
    });
  });
}
