import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:gr2_emulator/src/httpd/gr2_httpd.dart';
import 'package:gr2_emulator/src/httpd/httpd_options.dart';
import 'package:gr2_emulator/src/httpd/httpd_trace.dart';
import 'package:gr2_emulator/src/httpd/web_app.dart';
import 'package:test/test.dart';

/// The fixed OK line of the web API.
const okLine = '{"errCode": 200,"errMsg": "OK"}\n';

/// The origin a reset camera stores.
const origin = 'http://www.ricoh-imaging.co.jp';

/// The four lines every web API header block starts with after `Server`.
const noCache =
    'Cache-Control: no-cache, no-store, max-age=0, must-revalidate\r\n'
    'Pragma: no-cache\r\n'
    'Expires: 0\r\n'
    'Max-Age: 0\r\n';

/// The header block the firmware writes before a JSON or media answer.
String apiBlock(int length, String type) =>
    'HTTP/1.1 200 OK\r\n'
    'Server: server\r\n'
    '$noCache'
    'Connection: close\r\n'
    'Accept-Ranges: bytes\r\n'
    'Content-Length:$length\r\n'
    'Access-Control-Allow-Origin: $origin\r\n'
    'Content-Type: $type\r\n'
    '\r\n';

/// The whole answer to a request the web API answers with [okLine].
final okAnswer = '${apiBlock(okLine.length, 'application/json')}$okLine';

/// The 101 block for the key `dGhlIHNhbXBsZSBub25jZQ==`.
const handshake =
    'HTTP/1.1 101 Switching Protocols\r\n'
    'Upgrade: WebSocket\r\nConnection: Upgrade\r\n'
    'Sec-WebSocket-Accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo=\r\n\r\n';

/// One of the daemon's pages as the firmware's table spells it.
String page(String status, {String extra = '', bool body = true}) {
  final reason = status.substring(4);
  return 'HTTP/1.1 $status\r\n'
      'Server: server\r\n'
      '$extra'
      'Connection: close\r\n'
      'Content-Type: text/html\r\n'
      '\r\n'
      '${body ? '<html>\r\n<head>\r\n<title>$status</title>\r\n</head>\r\n'
                '<body>\r\n<h1>$reason</h1>\r\n</body>\r\n</html>\r\n' : ''}';
}

/// A request with the `Host` the camera expects.
String get(String uri, {String version = 'HTTP/1.1', String headers = ''}) =>
    'GET $uri $version\r\nHost: 192.168.0.1\r\n$headers\r\n';

/// Closes [socket] abortively: with `SO_LINGER` on and a zero timeout the
/// close sends a reset, not a FIN.
void resetSocket(Socket socket) {
  // SO_LINGER: Linux asm-generic/socket.h = 13; Darwin sys/socket.h and
  // Winsock2.h = 0x80. POSIX uses two ints; Winsock LINGER two u_shorts:
  // https://learn.microsoft.com/windows/win32/api/winsock/ns-winsock-linger
  final option = switch (Platform.operatingSystem) {
    'linux' || 'android' => 13,
    'macos' || 'ios' || 'windows' => 0x80,
    final platform => throw UnsupportedError('SO_LINGER on $platform'),
  };
  final linger = ByteData(Platform.isWindows ? 4 : 8);
  if (Platform.isWindows) {
    linger.setUint16(0, 1, Endian.host);
  } else {
    linger.setInt32(0, 1, Endian.host);
  }
  socket
    ..setRawOption(
      RawSocketOption(
        RawSocketOption.levelSocket,
        option,
        linger.buffer.asUint8List(),
      ),
    )
    ..destroy();
}

/// A web API whose answers a test sets.
final class TestApp implements WebApp {
  /// The daemon, once attached.
  WebHost? host;

  /// Every request handed over.
  final List<WebRequest> requests = [];

  /// Every connection reported closed.
  final List<int> closed = [];

  /// What the calls were, in order: `handle <uri>`, `closed <id>`.
  final List<String> log = [];

  /// Answers a request.
  WebAnswer Function(WebRequest request) onRequest = (_) =>
      const WebJson(okLine);

  @override
  String allowOrigin = origin;

  @override
  void attach(WebHost host) => this.host = host;

  @override
  WebAnswer handle(WebRequest request) {
    requests.add(request);
    log.add('handle ${request.uri}');
    return onRequest(request);
  }

  @override
  void connectionClosed(int connection) {
    closed.add(connection);
    log.add('closed $connection');
  }
}

/// A TCP client that keeps what it received.
final class Client {
  new _(this.socket) {
    _subscription = socket.listen(
      (data) {
        _bytes.add(data);
        _changed.add(null);
      },
      onError: (Object e) {
        error = e;
        _end();
      },
      onDone: _end,
    );
  }

  late final StreamSubscription<Uint8List> _subscription;

  /// Stops reading, so the daemon's sends back up.
  void pause() => _subscription.pause();

  /// Reads again.
  void resume() => _subscription.resume();

  /// Connects to the daemon on [port].
  static Future<Client> connect(int port) async =>
      Client._(await Socket.connect(InternetAddress.loopbackIPv4, port));

  /// The connection.
  final Socket socket;
  final BytesBuilder _bytes = BytesBuilder();
  final StreamController<void> _changed = StreamController<void>.broadcast();

  /// Whether the daemon has closed its side.
  bool ended = false;

  /// The error the connection ended with, if it did not end cleanly.
  Object? error;

  void _end() {
    ended = true;
    _changed.add(null);
  }

  /// Everything received so far.
  Uint8List get bytes => _bytes.toBytes();

  /// How many bytes arrived so far.
  int get length => _bytes.length;

  /// [bytes] as text.
  String get text => latin1.decode(bytes);

  /// Sends [text].
  void send(String text) => socket.add(latin1.encode(text));

  /// Sends [data].
  void sendBytes(List<int> data) => socket.add(data);

  /// Completes when [test] holds, checked after every event.
  Future<void> until(bool Function() test) async {
    while (!test()) {
      await _changed.stream.first;
    }
  }

  /// Completes with [text] when the daemon has closed its side.
  Future<String> untilEnded() async {
    await until(() => ended);
    return text;
  }

  /// Completes with [text] when [count] bytes are in.
  Future<String> untilLength(int count) async {
    await until(() => _bytes.length >= count);
    return text;
  }

  /// Drops the connection.
  void drop() => socket.destroy();
}

/// A started daemon with its web API and clients.
final class Harness {
  new _(this.app, this.httpd, this.events, this._changed);

  /// Starts a daemon whose clock stands still unless [runsClock]. A
  /// [socketWrite] replaces the daemon's writes to client sockets.
  static Future<Harness> start({
    Gr2HttpdOptions options = const Gr2HttpdOptions(),
    bool runsClock = false,
    SocketWrite? socketWrite,
  }) async {
    final app = TestApp();
    final events = <HttpdEvent>[];
    final changed = StreamController<void>.broadcast();
    Harness? self;
    final httpd = Gr2Httpd(
      app,
      options: options,
      runsClock: runsClock,
      socketWrite:
          socketWrite ??
          (socket, bytes, offset, count) => socket.write(bytes, offset, count),
      trace: (event) {
        events.add(event);
        self?.onEvent?.call(event);
        changed.add(null);
      },
    );
    await httpd.start(InternetAddress.loopbackIPv4, 0);
    final harness = self = Harness._(app, httpd, events, changed);
    addTearDown(harness.stop);
    return harness;
  }

  /// The web API.
  final TestApp app;

  /// The daemon.
  final Gr2Httpd httpd;

  /// Everything traced.
  final List<HttpdEvent> events;
  final StreamController<void> _changed;

  /// Called with each traced event as the daemon emits it, inside its
  /// call stack.
  void Function(HttpdEvent event)? onEvent;
  final List<Client> _clients = [];

  /// A new client.
  Future<Client> connect() async {
    final client = await Client.connect(httpd.port);
    _clients.add(client);
    return client;
  }

  /// A new client that has its connection slot.
  Future<Client> admitted() async {
    final before = accepted;
    final client = await connect();
    await until(() => accepted > before);
    return client;
  }

  /// How many connections got a slot so far.
  int get accepted =>
      events.where((e) => e.kind == HttpdEventKind.accepted).length;

  /// Completes when [test] holds, checked after every traced event.
  Future<void> until(bool Function() test) async {
    while (!test()) {
      await _changed.stream.first;
    }
  }

  /// Sends [request] on a new connection and returns everything received
  /// until the daemon closed.
  Future<String> exchange(String request) async {
    final client = await connect();
    client.send(request);
    return await client.untilEnded();
  }

  /// Ends the clients and the daemon.
  Future<void> stop() async {
    for (final client in _clients) {
      client.drop();
    }
    await httpd.stop();
  }
}
