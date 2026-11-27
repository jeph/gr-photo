import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';

/// Number of files in a `/v1/photos` answer.
int fileCount(Map<String, dynamic> body) =>
    (body['dirs'] as List<dynamic>).fold<int>(
      0,
      (sum, dir) =>
          sum +
          ((dir as Map<String, dynamic>)['files'] as List<dynamic>).length,
    );

/// A camera request whose answer must be 200 with a JSON body.
Future<Map<String, dynamic>> cameraJson(
  int port,
  String path, {
  String method = 'GET',
  String body = '',
}) async {
  final response = await cameraRequest(port, path, method: method, body: body);
  expect(response.header, startsWith('HTTP/1.1 200 OK\r\n'));
  return jsonDecode(latin1.decode(response.body)) as Map<String, dynamic>;
}

/// One raw camera request on its own connection, addressed to the
/// camera's host name.
Future<({String header, Uint8List body})> cameraRequest(
  int port,
  String path, {
  String method = 'GET',
  String body = '',
}) async {
  final peer = await Peer.connect(port);
  try {
    peer.socket.write(
      '$method $path HTTP/1.1\r\n'
      'Host: 192.168.0.1\r\nConnection: close\r\n'
      'Content-Length: ${body.length}\r\n\r\n$body',
    );
    final header = await peer.until('\r\n\r\n');
    final match = RegExp(
      r'Content-Length:\s*(\d+)',
      caseSensitive: false,
    ).firstMatch(header);
    if (match == null) throw StateError('missing Content-Length in $header');
    return (header: header, body: await peer.bytes(int.parse(match[1]!)));
  } finally {
    await peer.close();
  }
}

/// A control-port request; [expectedStatus] is checked.
Future<Map<String, dynamic>> control(
  int port,
  String action, {
  Map<String, Object?> body = const {},
  int expectedStatus = 200,
}) async {
  final client = HttpClient();
  try {
    final request = await client.postUrl(
      Uri.parse('http://127.0.0.1:$port/actions/$action'),
    );
    request.headers.contentType = ContentType.json;
    request.write(jsonEncode(body));
    final response = await request.close();
    expect(response.statusCode, expectedStatus);
    return jsonDecode(await utf8.decodeStream(response))
        as Map<String, dynamic>;
  } finally {
    client.close(force: true);
  }
}

/// Waits up to five seconds for [predicate].
Future<void> until(bool Function() predicate) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (!predicate()) {
    if (DateTime.now().isAfter(deadline)) {
      throw StateError('transition timed out');
    }
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
}

/// A raw TCP client of the camera port.
final class Peer {
  /// Reads [socket].
  new(this.socket) : _input = StreamIterator(socket);

  /// Connects to the camera listener on loopback.
  static Future<Peer> connect(int port) async =>
      Peer(await Socket.connect('127.0.0.1', port));

  /// The connection.
  final Socket socket;
  final StreamIterator<Uint8List> _input;
  Uint8List _buffer = Uint8List(0);
  int _offset = 0;

  /// Up to [count] bytes; fewer when the peer closes.
  Future<Uint8List> bytes(int count) async {
    final out = BytesBuilder(copy: false);
    while (out.length < count) {
      if (_offset == _buffer.length) {
        if (!await _input.moveNext().timeout(const Duration(seconds: 5))) break;
        _buffer = _input.current;
        _offset = 0;
      }
      final available = _buffer.length - _offset;
      final remaining = count - out.length;
      final length = available < remaining ? available : remaining;
      out.add(Uint8List.sublistView(_buffer, _offset, _offset + length));
      _offset += length;
    }
    return out.takeBytes();
  }

  /// Bytes up to and including [delimiter], as Latin-1 text.
  Future<String> until(String delimiter) async {
    final out = StringBuffer();
    var matched = 0;
    while (matched != delimiter.length) {
      final next = await bytes(1);
      if (next.isEmpty) throw StateError('socket ended before $delimiter');
      final byte = next.single;
      out.writeCharCode(byte);
      matched = byte == delimiter.codeUnitAt(matched)
          ? matched + 1
          : byte == delimiter.codeUnitAt(0)
          ? 1
          : 0;
      if (out.length > 8192) throw StateError('header exceeded test limit');
    }
    return out.toString();
  }

  /// One unmasked WebSocket text frame shorter than 126 bytes.
  Future<String> textFrame() async {
    final header = await bytes(2);
    expect(header.length, 2);
    expect(header[0], 0x81);
    expect(header[1], lessThan(126));
    return latin1.decode(await bytes(header[1]));
  }

  /// Drops the connection.
  Future<void> close() async {
    socket.destroy();
    await _input.cancel();
  }
}

/// Runs the executable from the package directory with [arguments], adding
/// [environment] to this process's.
Future<Process> startExecutable(
  List<String> arguments, {
  Map<String, String>? environment,
}) => Process.start(Platform.resolvedExecutable, [
  'run',
  'bin/gr2_emulator.dart',
  ...arguments,
], environment: environment);
