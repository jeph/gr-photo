import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:gr2_emulator/src/camera/card.dart';
import 'package:gr2_emulator/src/camera/property.dart';
import 'package:gr2_emulator/src/emulator.dart';

/// Separate testing controls; none of these endpoints belongs to a GR II.
///
/// \[design\] Bound to loopback by default even when the camera interface
/// is exposed to a phone. It remains available with camera power/Wi-Fi off.
final class Gr2ControlServer {
  /// Controls [emulator]. [log] receives failed control operations.
  new(this.emulator, {this.log});

  /// Camera simulation, owned by the caller.
  final Gr2Emulator emulator;

  /// Diagnostics for failures outside the control protocol, including
  /// clients that reset their connection and any error that escapes the
  /// listener.
  final void Function(String message)? log;

  HttpServer? _server;

  /// The socket [_server] accepts on; `HttpServer.listenOn` leaves closing
  /// it to the caller.
  ServerSocket? _listener;

  /// Bind in flight; [close] waits for it and releases its listener.
  Future<ServerSocket>? _binding;

  /// Bound control port, zero when stopped.
  int get port => _server?.port ?? 0;

  /// Starts the testing control listener, not the camera's web API.
  ///
  /// Throws [StateError] while running or starting, and when [close] is
  /// called before the bind completes (that listener is then released).
  Future<void> start({String bind = '127.0.0.1', int port = 0}) async {
    if (_server != null || _binding != null) {
      throw StateError('control server already running');
    }
    final binding = ServerSocket.bind(InternetAddress(bind), port);
    _binding = binding;
    final ServerSocket listener;
    try {
      listener = await binding;
    } on Object {
      if (identical(_binding, binding)) _binding = null;
      rethrow;
    }
    if (!identical(_binding, binding)) {
      await listener.close();
      throw StateError('control server closed while starting');
    }
    _binding = null;
    _listener = listener;
    final server = HttpServer.listenOn(_Accepted(listener, log));
    _server = server;
    // \[design\] dart:io's HttpServer runs its accept callback in the zone
    // that listens; a failure there (TCP_NODELAY on a socket the peer reset
    // between our check in [_Accepted] and its own) would otherwise reach
    // the root zone and end the process.
    Zone.current
        .fork(specification: ZoneSpecification(handleUncaughtError: _uncaught))
        .run(() => server.listen((request) => unawaited(_handle(request))));
  }

  /// Logs a failure that escaped the control listener. A socket failure is
  /// a client gone mid-accept and is ignored after logging; anything else
  /// goes to the enclosing zone when there is no [log].
  void _uncaught(
    Zone self,
    ZoneDelegate parent,
    Zone zone,
    Object error,
    StackTrace stack,
  ) {
    final log = this.log;
    if (error is SocketException || error is OSError) {
      log?.call('control client disconnected: $error');
    } else if (log != null) {
      log('control listener failed: $error\n$stack');
    } else {
      parent.handleUncaughtError(zone, error, stack);
    }
  }

  /// Releases the control listener and any unfinished client requests,
  /// including a listener still binding.
  Future<void> close() async {
    final server = _server;
    final listener = _listener;
    final binding = _binding;
    _server = null;
    _listener = null;
    _binding = null;
    await server?.close(force: true);
    await listener?.close();
    if (binding != null) {
      try {
        await (await binding).close();
      } on SocketException {
        // The bind failed; start() reports it and nothing is listening.
      }
    }
  }

  /// Current physical state and API bookkeeping, not firmware JSON.
  Map<String, Object?> get state {
    final camera = emulator.camera;
    final power = camera.power;
    final accessPoint = power.accessPointConfig;
    Map<String, Object?> medium(StorageMedium value) => {
      'capacityBytes': value.capacityBytes,
      'usedBytes': value.usedBytes,
      'writeProtected': value.writeProtected,
      'pictures': value.database.count,
    };
    return {
      'powered': power.powered,
      'wifiRequested': power.accessPointRequested,
      'accessPointUp': power.accessPointUp,
      'webServiceRunning': power.webServiceRunning,
      'listening': emulator.isListening,
      'port': emulator.port,
      'ssid': accessPoint.ssid,
      'key': accessPoint.passphrase,
      'channel': accessPoint.channel,
      'stations': power.stations,
      'properties': {
        for (final property in Gr2Property.values)
          property.firmwareName: camera.properties.get(property),
      },
      'card': switch (camera.storages.card) {
        final card? => medium(card),
        null => null,
      },
      'internal': medium(camera.storages.internal),
      'webApi': emulator.webApi.state,
    };
  }

  Future<void> _handle(HttpRequest request) async {
    var status = HttpStatus.ok;
    var allow = '';
    String encoded;
    try {
      final Object result;
      final path = request.uri.path;
      final action = path.startsWith('/actions/')
          ? path.substring('/actions/'.length)
          : null;
      // \[design\] A browser adds `Origin` to every cross-origin POST, so
      // refusing it keeps web pages from driving the camera through here.
      // `headers[...]` rather than `value`, which throws on several values.
      if (request.headers['origin'] != null) {
        throw const _ControlError(
          HttpStatus.forbidden,
          'requests from web pages are refused',
        );
      } else if (path != '/state' && action == null) {
        throw const _ControlError(HttpStatus.notFound, 'unknown control route');
      } else if (action == null
          ? request.method != 'GET'
          : request.method != 'POST') {
        allow = action == null ? 'GET' : 'POST';
        throw const _ControlError(HttpStatus.methodNotAllowed, 'wrong method');
      } else if (action == null) {
        result = state;
      } else {
        final fields = _fields[action];
        if (fields == null) {
          throw const _ControlError(HttpStatus.notFound, 'unknown action');
        }
        final body = await _readObject(request);
        // Null: an oversized body, already answered.
        if (body == null) return;
        final unknown = body.keys.where((key) => !fields.contains(key));
        if (unknown.isNotEmpty) {
          throw FormatException(
            'unknown $action fields: ${unknown.join(', ')}',
          );
        }
        final accepted = _act(action, body);
        await emulator.settle();
        result = {'accepted': accepted, 'state': state};
      }
      encoded = jsonEncode(result);
    } on _ControlError catch (error) {
      status = error.status;
      encoded = jsonEncode({'error': error.message});
    } on FormatException catch (error) {
      status = HttpStatus.badRequest;
      encoded = jsonEncode({'error': error.message});
    } on Object catch (error) {
      status = HttpStatus.internalServerError;
      encoded = jsonEncode({'error': 'control operation failed'});
      log?.call('control ${request.uri.path}: $error');
    }
    try {
      final bytes = utf8.encode(encoded);
      final response = request.response
        ..statusCode = status
        ..headers.contentType = ContentType.json
        ..contentLength = bytes.length;
      if (allow.isNotEmpty) {
        response.headers.set(HttpHeaders.allowHeader, allow);
      }
      response.add(bytes);
      await response.close();
    } on IOException catch (error) {
      log?.call('control client disconnected: $error');
    }
  }

  /// Reads a JSON object body of at most [_maxBody] bytes. A longer body
  /// gets the complete 413 answer as soon as it passes the limit; the rest
  /// is then read and dropped (leaving the stream early would cancel the
  /// connection under the answer), the connection is closed and null
  /// returned. Works whether or not the client finishes the body.
  /// \[design\]
  Future<Map<String, Object?>?> _readObject(HttpRequest request) async {
    final bytes = BytesBuilder(copy: false);
    var refused = false;
    try {
      await for (final chunk in request) {
        if (refused) continue;
        if (bytes.length + chunk.length > _maxBody) {
          refused = true;
          bytes.clear();
          await _sendTooLarge(request.response);
        } else {
          bytes.add(chunk);
        }
      }
    } on IOException catch (error) {
      if (!refused) rethrow;
      log?.call('control client disconnected: $error');
    }
    if (refused) {
      try {
        await request.response.close();
      } on IOException catch (error) {
        log?.call('control client disconnected: $error');
      }
      return null;
    }
    if (bytes.isEmpty) return {};
    final value = jsonDecode(utf8.decode(bytes.takeBytes()));
    if (value is! Map<String, dynamic>) {
      throw const FormatException('expected a JSON object');
    }
    return value.cast<String, Object?>();
  }

  /// Writes the whole 413 answer to the socket now, before the body ends:
  /// unbuffered output, so the flush does not hold the small body back.
  static Future<void> _sendTooLarge(HttpResponse response) {
    final body = utf8.encode(
      jsonEncode({'error': 'control body exceeds $_maxBody bytes'}),
    );
    response
      ..persistentConnection = false
      ..bufferOutput = false
      ..statusCode = HttpStatus.requestEntityTooLarge
      ..headers.contentType = ContentType.json
      ..contentLength = body.length
      ..add(body);
    return response.flush();
  }

  static const _maxBody = 65536;

  /// Every action and the body fields it takes.
  static const Map<String, Set<String>> _fields = {
    'power-on': {},
    'power-off': {},
    'wifi': {'on'},
    'mode': {'value'},
    'screen': {'value'},
    'shutter': {'state'},
    'add-picture': {},
    'property': {'name', 'value'},
    'battery': {'level'},
    'orientation': {'value'},
    'card-insert': {},
    'card-remove': {},
    'card-protect': {'on'},
    'internal-memory': {'usedBytes'},
    'station-join': {'mac'},
    'station-leave': {'mac'},
  };

  /// Applies [action]; false when the camera's state made it do nothing.
  bool _act(String action, Map<String, Object?> body) {
    final camera = emulator.camera;
    final power = camera.power;
    switch (action) {
      case 'power-on':
        if (power.powered) return false;
        power.powerOn();
      case 'power-off':
        if (!power.powered) return false;
        power.powerOff();
      case 'wifi':
        final on = _bool(body, 'on');
        if (!power.powered) return false;
        power.setWifiFromMenu(on: on);
      case 'mode':
        final mode = _string(body, 'value').toUpperCase();
        final value = _modes[mode];
        if (value == null) throw FormatException('unknown exposure mode $mode');
        camera.setModeDial(value);
      case 'screen':
        final playback = switch (_string(body, 'value')) {
          'shooting' => false,
          'playback' => true,
          _ => throw const FormatException(
            'screen must be shooting or playback',
          ),
        };
        if (!power.powered || !(camera.inShooting || camera.inPlayback)) {
          return false;
        }
        if (playback) {
          power.showPlayback();
        } else {
          power.showShooting();
        }
      case 'shutter':
        switch (_string(body, 'state')) {
          case 'half':
            if (camera.inPlayback) power.showShooting();
            camera.capture.shutterHalfPressed();
          case 'full':
            camera.capture.shutterFullPressed();
          case 'release':
            camera.capture.shutterReleased();
          default:
            throw const FormatException(
              'shutter must be half, full or release',
            );
        }
      case 'add-picture':
        _addPicture();
      case 'property':
        _setProperty(body);
      case 'battery':
        final level = _int(body, 'level');
        if (level < 0 || level > 3) {
          throw const FormatException('battery level must be 0..3');
        }
        camera.properties.set(Gr2Property.batteryLevel, level);
      case 'orientation':
        final orientation = _int(body, 'value');
        if (!const {1, 3, 6, 8}.contains(orientation)) {
          throw const FormatException('orientation must be 1, 3, 6 or 8');
        }
        camera.properties.set(Gr2Property.orientation, switch (orientation) {
          6 => Orientation.rotated6,
          3 => Orientation.rotated3,
          8 => Orientation.rotated8,
          _ => Orientation.level,
        });
      case 'card-insert':
        if (camera.storages.card != null) return false;
        emulator.insertCard();
      case 'card-remove':
        if (camera.storages.card == null) return false;
        camera.storages.removeCard();
      case 'card-protect':
        final on = _bool(body, 'on');
        if (camera.storages.card == null) return false;
        camera.storages.setCardWriteProtected(protected: on);
      case 'internal-memory':
        final used = _int(body, 'usedBytes');
        if (used < 0 || used > camera.storages.internal.capacityBytes) {
          throw const FormatException('usedBytes must fit internal memory');
        }
        camera.storages.internal.usedBytes = used;
        camera.storages.refreshRemaining();
      case 'station-join':
        return power.stationJoined(_station(body));
      case 'station-leave':
        return power.stationLeft(_station(body));
    }
    return true;
  }

  /// Stores one generated still picture on the active medium at once,
  /// without the shutter: no drive mode, self-timer or capture timing
  /// applies, and the picture gets the camera's next file name and its
  /// storage notifications (`CaptureEngine.addPicture`). A camera that is
  /// off or a medium that refuses the picture answers 409 with the reason
  /// \[design\].
  void _addPicture() {
    final refusal = emulator.camera.capture.addPicture();
    if (refusal != null) {
      throw _ControlError(
        HttpStatus.conflict,
        'add-picture refused: ${refusal.name}',
      );
    }
  }

  void _setProperty(Map<String, Object?> body) {
    final name = _string(body, 'name').toUpperCase();
    final full = name.startsWith('PROPID_') ? name : 'PROPID_$name';
    final property = Gr2Property.values
        .where((value) => value.firmwareName == full)
        .firstOrNull;
    if (property == null) throw FormatException('unknown property $name');
    final value = body['value'];
    if (value is int) {
      // A property is one 32-bit word: signed or unsigned notation.
      if (value < -0x80000000 || value > 0xffffffff) {
        throw const FormatException('value exceeds 32 bits');
      }
      emulator.camera.properties.set(property, value);
    } else if (value is String && property.slots > 1) {
      if (value.length >= property.slots * 4 ||
          value.codeUnits.any((byte) => byte > 255)) {
        throw const FormatException('text exceeds the byte property capacity');
      }
      emulator.camera.properties.setString(property, value);
    } else {
      throw const FormatException(
        'expected integer, or text for a byte property',
      );
    }
  }

  String _station(Map<String, Object?> body) {
    final mac = _string(body, 'mac').toUpperCase();
    if (!RegExp(r'^(?:[0-9A-F]{2}:){5}[0-9A-F]{2}$').hasMatch(mac)) {
      throw const FormatException('expected colon-separated MAC address');
    }
    return mac;
  }

  static const Map<String, int> _modes = {
    'AUTO': ShootingMode.auto,
    'P': ShootingMode.p,
    'AV': ShootingMode.av,
    'TV': ShootingMode.tv,
    'TAV': ShootingMode.tav,
    'M': ShootingMode.m,
    'MOVIE': ShootingMode.movie,
  };

  static bool _bool(Map<String, Object?> body, String key) =>
      switch (body[key]) {
        final bool value => value,
        _ => throw FormatException('$key must be a boolean'),
      };

  static String _string(Map<String, Object?> body, String key) =>
      switch (body[key]) {
        final String value => value,
        _ => throw FormatException('$key must be a string'),
      };

  static int _int(Map<String, Object?> body, String key) => switch (body[key]) {
    final int value => value,
    _ => throw FormatException('$key must be an integer'),
  };
}

/// The sockets [_listener] accepts, minus those whose peer has already
/// reset the connection.
///
/// `HttpServer` turns on TCP_NODELAY for every accepted socket and lets a
/// failure escape its accept callback; macOS fails it with EINVAL once the
/// peer has reset. Setting the option here first closes such a socket
/// instead of leaving it open and unowned. \[design\]
final class _Accepted extends Stream<Socket> implements ServerSocket {
  new(this._listener, this._log);

  final ServerSocket _listener;
  final void Function(String message)? _log;

  @override
  int get port => _listener.port;

  @override
  InternetAddress get address => _listener.address;

  @override
  Future<ServerSocket> close() async {
    await _listener.close();
    return this;
  }

  @override
  StreamSubscription<Socket> listen(
    void Function(Socket socket)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _listener
      .where(_usable)
      .listen(
        onData,
        onError: onError,
        onDone: onDone,
        cancelOnError: cancelOnError,
      );

  bool _usable(Socket socket) {
    Object failure;
    try {
      socket.setOption(SocketOption.tcpNoDelay, true);
      return true;
    } on SocketException catch (error) {
      failure = error;
    } on OSError catch (error) {
      failure = error;
    }
    socket.destroy();
    _log?.call('control client disconnected: $failure');
    return false;
  }
}

final class _ControlError implements Exception {
  const new(this.status, this.message);

  final int status;
  final String message;
}
