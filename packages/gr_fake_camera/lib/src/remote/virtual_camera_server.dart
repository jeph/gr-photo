import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:gr_fake_camera/src/fake_camera.dart';
import 'package:gr_fake_camera/src/remote/link_codec.dart';
import 'package:gr_fake_camera/src/remote/remote_camera.dart'
    show RemoteFakeCamera;
import 'package:gr_protocol/gr_protocol.dart';

/// Lets a [RemoteFakeCamera] in another process use a [FakeGrCamera]
/// through a WebSocket (`link_codec.dart` describes the messages).
///
/// One client at a time: a new one replaces the last, as an app that was
/// restarted does. When a client goes, its Bluetooth links close, the
/// phone is off the camera's Wi-Fi, and a Mac's pairing setting is put back.
final class VirtualCameraServer {
  /// Serves [camera], which the caller owns. [log] gets a line for every
  /// client that comes or goes and for what it asks of the camera.
  new(this.camera, {this.log});

  /// The camera clients use.
  final FakeGrCamera camera;

  /// Receives the lines of the log.
  final void Function(String line)? log;

  HttpServer? _server;
  _Client? _client;

  /// A phone is linked now.
  bool get clientConnected => _client != null;

  /// Listens on [address], loopback when null, and [port], a free one when
  /// 0; returns the port. [FakeGrCamera.startHttp] must have completed.
  Future<int> start({InternetAddress? address, int port = 0}) async {
    final httpPort = camera.httpPort;
    if (httpPort == null) throw StateError('call startHttp() first');
    final server = await HttpServer.bind(
      address ?? InternetAddress.loopbackIPv4,
      port,
    );
    _server = server;
    server.listen((request) => unawaited(_accept(request, httpPort)));
    return server.port;
  }

  Future<void> _accept(HttpRequest request, int httpPort) async {
    if (!WebSocketTransformer.isUpgradeRequest(request)) {
      request.response
        ..statusCode = HttpStatus.upgradeRequired
        ..write("The virtual camera's link: open it with a WebSocket.\n");
      return await request.response.close();
    }
    final socket = await WebSocketTransformer.upgrade(request);
    final previous = _client;
    if (previous != null) {
      log?.call('phone replaced by a new one');
      previous.end(linkReplacedCode);
    } else {
      log?.call('phone linked');
    }
    final client = _client = _Client(camera, socket, log);
    client.start(
      httpPort,
      onGone: () {
        if (!identical(_client, client)) return;
        _client = null;
        log?.call('phone gone');
      },
    );
  }

  /// Ends the client's link and stops listening; the camera stays as it is.
  Future<void> close() async {
    final client = _client;
    _client = null;
    client?.end(WebSocketStatus.goingAway);
    await _server?.close(force: true);
  }
}

/// One phone at the other end of the link.
final class _Client {
  new(this._camera, this._socket, this._log);

  final FakeGrCamera _camera;
  final WebSocket _socket;
  final void Function(String line)? _log;

  /// By the id of the request that opened them.
  final Map<int, BleConnection> _connections = {};
  final Map<int, StreamSubscription<Object?>> _streams = {};
  final Map<int, PairingSettingHold> _holds = {};
  late final StreamSubscription<void> _wifiLost;
  late final StreamSubscription<void> _computerNetwork;
  bool _gone = false;

  void start(int httpPort, {required void Function() onGone}) {
    _socket.pingInterval = linkPingInterval;
    _send({
      'hello': {'version': linkVersion, 'httpPort': httpPort},
    });
    _wifiLost = _camera.wifi.lost.listen((_) => _send({'event': 'wifiLost'}));
    _computerNetwork = _camera.computerNetworkChanges.listen(
      (network) => _send({
        'event': 'computerNetwork',
        'staysOnline': network.staysOnline,
        'addressConflict': network.addressConflict,
        'stillOnCamera': network.stillOnCamera,
      }),
    );
    _socket.listen(
      (data) => unawaited(_receive(data)),
      // The end of the stream, which follows, says all there is to know.
      onError: (Object _) {},
      onDone: () {
        end();
        onGone();
      },
    );
  }

  /// The phone has gone, or is sent away with [closeCode].
  void end([int? closeCode]) {
    if (_gone) return;
    _gone = true;
    unawaited(_wifiLost.cancel());
    unawaited(_computerNetwork.cancel());
    for (final stream in _streams.values) {
      unawaited(stream.cancel());
    }
    for (final connection in _connections.values.toList()) {
      unawaited(connection.disconnect());
    }
    unawaited(_camera.wifi.leave());
    _camera.endPairingSettingHold(restores: true);
    unawaited(_socket.close(closeCode));
  }

  void _send(LinkMessage message) {
    if (!_gone) _socket.add(jsonEncode(message));
  }

  Future<void> _receive(Object? data) async {
    // What a replaced phone sent before it knew must not reach the camera,
    // which is the new phone's by now.
    if (_gone) return;
    final LinkMessage request;
    final int id;
    final String op;
    try {
      request = decodeMessage(data);
      id = request['id']! as int;
      op = request['op']! as String;
    } on Object catch (error) {
      _log?.call('unreadable request: $error');
      return;
    }
    final line = _describe(op, request);
    if (line != null) _log?.call(line);
    try {
      await _run(id, op, request);
    } on Object catch (error) {
      _log?.call('${line ?? op} failed: $error');
      _send({'id': id, 'error': encodeError(error)});
    }
  }

  /// Runs [op] and answers it. Requests don't wait for one another: pairing
  /// takes as long as a person does.
  Future<void> _run(int id, String op, LinkMessage request) async {
    final transport = _camera.transport;
    final wifi = _camera.wifi;
    final setting = _camera.pairingSetting;
    void answer([Object? result]) => _send({'id': id, 'result': result});
    String text(String key) => request[key]! as String;
    Duration timeout() => decodeTimeout(request['timeoutMs'])!;

    switch (op) {
      case 'adapterState':
        answer((await transport.adapterState()).name);
      case 'scan':
        final rate = request['rate'] as String?;
        final scan = transport.scan(
          serviceUuids: decodeUuids(request['serviceUuids']),
          rate: rate == null ? null : BleScanRate.values.byName(rate),
        );
        answer();
        _stream(id, scan.map(encodeAdvertisement));
      case 'connect':
        final connection = await transport.connect(
          text('deviceId'),
          timeout: timeout(),
        );
        if (_gone) return await connection.disconnect();
        _connections[id] = connection;
        // Answered before anything can report the connection down.
        answer({
          'connection': id,
          'maximumWriteLength': connection.maximumWriteLength,
        });
        final why = await connection.disconnected;
        _connections.remove(id);
        _log?.call('Bluetooth link down: ${why.reason ?? 'by the phone'}');
        _send({
          'event': 'linkDown',
          'connection': id,
          'disconnect': encodeDisconnect(why),
        });
      case 'close':
        await transport.close();
        answer();
      case 'disconnect':
        await _connections[request['connection']]?.disconnect();
        answer();
      case 'discover':
        answer(encodeServices(await _connection(request).discover()));
      case 'read':
        answer(
          encodeBytes(
            await _connection(request).read(
              text('serviceUuid'),
              text('characteristicUuid'),
              timeout: decodeTimeout(request['timeoutMs']),
            ),
          ),
        );
      case 'write':
        await _connection(request).write(
          text('serviceUuid'),
          text('characteristicUuid'),
          decodeBytes(request['value']),
          withResponse: request['withResponse']! as bool,
          timeout: decodeTimeout(request['timeoutMs']),
        );
        answer();
      case 'subscribe':
        final values = _connection(request)
            .subscribe(text('serviceUuid'), text('characteristicUuid'));
        answer();
        _stream(id, values.map(encodeBytes));
      case 'cancel':
        await _streams.remove(request['stream'])?.cancel();
        answer();
      case 'pair':
        await _connection(request).pair(
          probeServiceUuid: text('probeServiceUuid'),
          probeCharacteristicUuid: text('probeCharacteristicUuid'),
          timeout: timeout(),
        );
        answer();
      case 'join':
        await wifi.join(
          ssid: text('ssid'),
          passphrase: text('passphrase'),
          security: WifiSecurity.values.byName(text('security')),
          timeout: timeout(),
          approved: request['approved']! as bool,
        );
        if (_gone) return await wifi.leave();
        answer();
      case 'currentSsid':
        answer(await wifi.currentSsid());
      case 'leave':
        await wifi.leave();
        answer();
      case 'setting.value':
        answer(await setting.value());
      case 'setting.isHeld':
        answer(await setting.isHeld());
      case 'setting.record':
        answer(encodeSettingRecord(await setting.record()));
      case 'setting.setRecord':
        await setting.setRecord(decodeSettingRecord(request['record']));
        answer();
      case 'setting.turnOn':
        final hold = await setting.turnOn(
          leftover: decodeSettingRecord(request['leftover']),
        );
        if (_gone) return _camera.endPairingSettingHold(restores: true);
        _holds[id] = hold;
        answer();
        await hold.ended;
        _send({'event': 'settingEnded', 'hold': id});
      case 'setting.inEffect':
        await _holds[request['hold']]!.inEffect;
        answer();
      case 'setting.release':
        await _holds[request['hold']]!.release();
        answer();
      case 'setting.putBack':
        await setting.putBack(decodeSettingRecord(request['leftover'])!);
        answer();
      default:
        throw UnsupportedError('unknown operation $op');
    }
  }

  /// The connection [request] is about.
  BleConnection _connection(LinkMessage request) =>
      _connections[request['connection']] ??
      (throw const BleException(BleErrorCode.notConnected, 'link is down'));

  void _stream(int id, Stream<Object> stream) {
    _streams[id] = stream.listen(
      (value) => _send({'event': 'value', 'stream': id, 'value': value}),
      onError: (Object error) =>
          _send({'event': 'error', 'stream': id, 'error': encodeError(error)}),
      onDone: () {
        _streams.remove(id);
        _send({'event': 'end', 'stream': id});
      },
    );
  }

  /// A line for the log; null for what the app asks all the time.
  static String? _describe(String op, LinkMessage request) {
    final uuid = request['characteristicUuid'];
    final name = uuid is String ? GrBleCatalog.byUuid(uuid)?.key ?? uuid : null;
    return switch (op) {
      'adapterState' || 'currentSsid' || 'cancel' => null,
      'write' => 'write $name ${_hex(request['value'])}',
      'join' => 'join ${request['ssid']}',
      _ => name == null ? op : '$op $name',
    };
  }

  static String _hex(Object? value) => [
    for (final byte in decodeBytes(value))
      byte.toRadixString(16).padLeft(2, '0'),
  ].join(' ');
}
