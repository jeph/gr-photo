import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:gr_fake_camera/src/fake_camera.dart'
    show FakeGrCamera, FakeWifiException;
import 'package:gr_fake_camera/src/remote/link_codec.dart';
import 'package:gr_protocol/gr_protocol.dart';

/// Between two attempts to reach a camera program that has gone.
const _reconnectDelay = Duration(seconds: 1);

/// For a camera program to accept the link, and again for its greeting.
const _openTimeout = Duration(seconds: 5);

const _bluetoothOff = BleException(
  BleErrorCode.poweredOff,
  'no link to the virtual camera',
);
const _linkLost = BleException(
  BleErrorCode.notConnected,
  'the link to the virtual camera was lost',
);
const _settingGone = PairingSettingException(
  PairingSettingFailure.unavailable,
  'no link to the virtual camera',
);
const _wifiGone = FakeWifiException('no link to the virtual camera');

/// The link to a camera program could not be used, or the camera failed in
/// a way that is neither a Bluetooth nor a Wi-Fi failure.
final class RemoteCameraException implements Exception {
  /// Wraps [message], what went wrong.
  const new(this.message);

  /// What went wrong.
  final String message;

  @override
  String toString() => 'RemoteCameraException: $message';
}

/// A [FakeGrCamera] running in another process (`bin/virtual_camera.dart`).
///
/// [transport] and [wifi] behave as the camera's own. While the link to the
/// program is down the phone has no Bluetooth and no camera Wi-Fi:
/// everything that was open fails or ends, and the link is tried again every
/// second. Only a client that another one replaced stays without it.
final class RemoteFakeCamera {
  new _(this._address);

  /// Opens the link to [link] (`ws://host:port`); throws when there is no
  /// camera program, or one that speaks another version of the link.
  static Future<RemoteFakeCamera> connect(Uri link) async {
    final camera = RemoteFakeCamera._(link);
    await camera._open();
    return camera;
  }

  final Uri _address;

  /// The phone's Bluetooth, which sees the remote camera.
  late final BleTransport transport = _RemoteTransport(this);

  /// Joins the remote camera's access point.
  late final WifiNetworkControl wifi = _RemoteWifi(this);

  /// The pairing setting of the Mac the camera program simulates.
  late final PairingSetting pairingSetting = _RemotePairingSetting(this);

  /// Null while the link is down.
  WebSocket? _socket;
  int _httpPort = 0;
  Timer? _reconnect;
  bool _closed = false;

  /// Never reused, so an old connection can't be taken for a new one after
  /// a reconnect.
  int _lastId = 0;
  final Map<int, _Request> _requests = {};
  final Map<int, _RemoteStream> _streams = {};
  final Map<int, _RemoteConnection> _connections = {};
  final Map<int, _RemoteSettingHold> _holds = {};
  final _wifiLost = StreamController<void>.broadcast();
  final _computerNetworks = StreamController<ComputerNetwork>();
  bool _joined = false;

  /// [FakeGrCamera.computerNetworkChanges] of the remote camera, for one
  /// listener.
  Stream<ComputerNetwork> get computerNetworkChanges =>
      _computerNetworks.stream;

  /// A client for the remote camera's HTTP API, whatever [host] the caller
  /// meant. Shaped like [FakeGrCamera.httpClient].
  GrHttpClient httpClient(String host, TraceSink? trace) =>
      GrHttpClient(_address.host, port: _httpPort, trace: trace);

  /// Closes the link for good.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _reconnect?.cancel();
    final socket = _socket;
    _down();
    unawaited(_wifiLost.close());
    unawaited(_computerNetworks.close());
    await socket?.close(WebSocketStatus.normalClosure);
  }

  Future<void> _open() async {
    final http = HttpClient();
    final WebSocket socket;
    try {
      socket = await WebSocket.connect(
        '$_address',
        customClient: http,
      ).timeout(_openTimeout);
    } on Exception {
      http.close(force: true);
      rethrow;
    }
    http.close();
    socket.pingInterval = linkPingInterval;
    final greeted = Completer<void>();
    socket.listen(
      (data) {
        if (greeted.isCompleted) return _receive(data);
        try {
          _httpPort = _greeting(data);
        } on Exception catch (e) {
          return greeted.completeError(e);
        }
        _socket = socket;
        greeted.complete();
      },
      // The end of the stream, which follows, says all there is to know.
      onError: (Object _) {},
      onDone: () {
        if (!greeted.isCompleted) {
          greeted.completeError(
            RemoteCameraException('$_address closed the link'),
          );
        } else if (identical(_socket, socket)) {
          _down();
          final replaced = socket.closeCode == linkReplacedCode;
          if (!_closed && !replaced) _reconnectLater();
        }
      },
    );
    try {
      await greeted.future.timeout(
        _openTimeout,
        onTimeout: () =>
            throw RemoteCameraException('no virtual camera at $_address'),
      );
    } on Exception {
      unawaited(socket.close());
      rethrow;
    }
    if (_closed) await socket.close();
  }

  /// The camera's HTTP port from its greeting [data].
  int _greeting(Object? data) => switch (decodeMessage(data)) {
    {'hello': {'version': linkVersion, 'httpPort': final int port}} => port,
    {'hello': {'version': final Object? version}} =>
      throw RemoteCameraException(
        'the virtual camera at $_address speaks version $version of the link, '
        'this app version $linkVersion',
      ),
    _ => throw RemoteCameraException('no virtual camera at $_address'),
  };

  void _reconnectLater() {
    _reconnect = Timer(_reconnectDelay, () async {
      try {
        await _open();
      } on Exception {
        if (!_closed) _reconnectLater();
      }
    });
  }

  /// Ends everything that needs the link.
  void _down() {
    _socket = null;
    final requests = _requests.values.toList();
    final streams = _streams.values.toList();
    final connections = _connections.values.toList();
    _requests.clear();
    _streams.clear();
    _connections.clear();
    final holds = _holds.values.toList();
    _holds.clear();
    for (final request in requests) {
      request.answer.completeError(request.lost);
    }
    for (final stream in streams) {
      stream.lose();
    }
    for (final connection in connections) {
      connection._down.complete(
        BleDisconnect(requested: false, reason: _linkLost.message),
      );
    }
    for (final hold in holds) {
      hold._ended.complete();
    }
    _wifiGoes();
  }

  void _wifiGoes() {
    if (!_joined) return;
    _joined = false;
    _wifiLost.add(null);
  }

  /// Runs [op]; [onResult] handles its result before any later message is
  /// looked at. Throws [lost] when the link is down or goes down first. [id]
  /// is the request's when the caller had to know it before.
  Future<T> _request<T>(
    String op,
    LinkMessage arguments,
    T Function(Object? result) onResult, {
    Exception lost = _linkLost,
    int? id,
  }) {
    final answer = Completer<T>();
    id ??= ++_lastId;
    if (_socket case final socket?) {
      _requests[id] = _Request(
        answer,
        (result) => answer.complete(onResult(result)),
        lost,
      );
      socket.add(jsonEncode({'id': id, 'op': op, ...arguments}));
    } else {
      answer.completeError(lost);
    }
    return answer.future;
  }

  /// The events of [op], which runs while the stream has a listener. When
  /// the link is lost the stream ends, with [lost] when that is given.
  Stream<T> _listen<T>(
    String op,
    LinkMessage arguments,
    T Function(Object? value) decode, {
    Exception? lost,
  }) {
    late final int id;
    late final StreamController<T> controller;
    controller = StreamController<T>(
      onListen: () {
        id = ++_lastId;
        _streams[id] = _RemoteStream(
          controller,
          (value) => controller.add(decode(value)),
          lost,
        );
        unawaited(
          _request(
            op,
            arguments,
            (_) {},
            lost: lost ?? _linkLost,
            id: id,
          ).onError<Exception>((error, _) {
            if (_streams.remove(id) == null) return;
            controller.addError(error);
            unawaited(controller.close());
          }),
        );
      },
      onCancel: () async {
        if (_streams.remove(id) == null) return;
        try {
          await _request('cancel', {'stream': id}, (_) {});
        } on BleException {
          // The link is gone, and the stream with it.
        }
      },
    );
    return controller.stream;
  }

  void _receive(Object? data) {
    final message = decodeMessage(data);
    switch (message) {
      case {'id': final int id, 'error': final Object error}:
        _requests.remove(id)?.answer.completeError(decodeError(error));
      case {'id': final int id}:
        _requests.remove(id)?.onResult(message['result']);
      case {'event': 'value', 'stream': final int id}:
        _streams[id]?.add(message['value']);
      case {'event': 'error', 'stream': final int id}:
        _streams[id]?.controller.addError(decodeError(message['error']));
      case {'event': 'end', 'stream': final int id}:
        unawaited(_streams.remove(id)?.controller.close());
      case {'event': 'linkDown', 'connection': final int id}:
        _connections
            .remove(id)
            ?._down
            .complete(decodeDisconnect(message['disconnect']));
      case {'event': 'wifiLost'}:
        _wifiGoes();
      case {'event': 'settingEnded', 'hold': final int id}:
        _holds.remove(id)?._ended.complete();
      case {
        'event': 'computerNetwork',
        'staysOnline': final bool staysOnline,
        'addressConflict': final bool addressConflict,
        'stillOnCamera': final bool stillOnCamera,
      }:
        _computerNetworks.add(
          ComputerNetwork(
            staysOnline: staysOnline,
            addressConflict: addressConflict,
            stillOnCamera: stillOnCamera,
          ),
        );
    }
  }
}

/// A request the camera has not answered yet.
final class _Request {
  new(this.answer, this.onResult, this.lost);

  final Completer<Object?> answer;
  final void Function(Object? result) onResult;

  /// Fails [answer] when the link goes down.
  final Exception lost;
}

/// A scan or a subscription that has a listener.
final class _RemoteStream {
  new(this.controller, this.add, this.lost);

  final StreamController<Object?> controller;
  final void Function(Object? value) add;
  final Exception? lost;

  /// The link to the camera program is gone.
  void lose() {
    if (lost case final lost?) controller.addError(lost);
    unawaited(controller.close());
  }
}

final class _RemoteTransport implements BleTransport {
  new(this._camera);

  final RemoteFakeCamera _camera;

  @override
  Future<BleAdapterState> adapterState() async {
    try {
      return await _camera._request(
        'adapterState',
        const {},
        (result) => BleAdapterState.values.byName(result! as String),
      );
    } on BleException {
      return BleAdapterState.poweredOff;
    }
  }

  @override
  Stream<BleAdvertisement> scan({
    List<String> serviceUuids = const [],
    BleScanRate? rate,
  }) => _camera._listen(
    'scan',
    {'serviceUuids': serviceUuids, 'rate': rate?.name},
    decodeAdvertisement,
    lost: _bluetoothOff,
  );

  @override
  Future<BleConnection> connect(String deviceId, {required Duration timeout}) =>
      _camera._request(
        'connect',
        {'deviceId': deviceId, 'timeoutMs': encodeTimeout(timeout)},
        (result) {
          final opened = result! as LinkMessage;
          final id = opened['connection']! as int;
          return _camera._connections[id] = _RemoteConnection(
            _camera,
            id,
            deviceId,
            opened['maximumWriteLength'] as int?,
          );
        },
        lost: _bluetoothOff,
      );

  @override
  Future<void> close() async {
    try {
      await _camera._request('close', const {}, (_) {});
    } on BleException {
      // The link is gone, and every connection with it.
    }
  }
}

final class _RemoteConnection implements BleConnection {
  new(this._camera, this._id, this.deviceId, this.maximumWriteLength);

  final RemoteFakeCamera _camera;
  final int _id;
  @override
  final String deviceId;
  @override
  final int? maximumWriteLength;
  final Completer<BleDisconnect> _down = Completer();

  LinkMessage _characteristic(String service, String characteristic) => {
    'connection': _id,
    'serviceUuid': service,
    'characteristicUuid': characteristic,
  };

  @override
  Future<BleDisconnect> get disconnected => _down.future;

  @override
  Future<void> disconnect() async {
    if (_down.isCompleted) return;
    try {
      await _camera._request('disconnect', {'connection': _id}, (_) {});
    } on BleException {
      // The link is gone, and this connection with it.
    }
  }

  @override
  Future<List<BleServiceInfo>> discover() =>
      _camera._request('discover', {'connection': _id}, decodeServices);

  @override
  Future<Uint8List> read(
    String serviceUuid,
    String characteristicUuid, {
    Duration? timeout,
  }) => _camera._request('read', {
    ..._characteristic(serviceUuid, characteristicUuid),
    'timeoutMs': encodeTimeout(timeout),
  }, decodeBytes);

  @override
  Future<void> write(
    String serviceUuid,
    String characteristicUuid,
    Uint8List value, {
    bool withResponse = true,
    Duration? timeout,
  }) => _camera._request('write', {
    ..._characteristic(serviceUuid, characteristicUuid),
    'value': encodeBytes(value),
    'withResponse': withResponse,
    'timeoutMs': encodeTimeout(timeout),
  }, (_) {});

  @override
  Stream<Uint8List> subscribe(String serviceUuid, String characteristicUuid) =>
      _camera._listen(
        'subscribe',
        _characteristic(serviceUuid, characteristicUuid),
        decodeBytes,
      );

  @override
  Future<void> pair({
    required String probeServiceUuid,
    required String probeCharacteristicUuid,
    required Duration timeout,
  }) => _camera._request('pair', {
    'connection': _id,
    'probeServiceUuid': probeServiceUuid,
    'probeCharacteristicUuid': probeCharacteristicUuid,
    'timeoutMs': encodeTimeout(timeout),
  }, (_) {});
}

final class _RemoteWifi implements WifiNetworkControl {
  new(this._camera);

  final RemoteFakeCamera _camera;

  @override
  Future<void> join({
    required String ssid,
    required String passphrase,
    required WifiSecurity security,
    required Duration timeout,
    bool approved = false,
  }) => _camera._request(
    'join',
    {
      'ssid': ssid,
      'passphrase': passphrase,
      'security': security.name,
      'timeoutMs': encodeTimeout(timeout),
      'approved': approved,
    },
    (_) => _camera._joined = true,
    lost: _wifiGone,
  );

  @override
  Future<String?> currentSsid() async {
    try {
      return await _camera._request(
        'currentSsid',
        const {},
        (result) => result as String?,
        lost: _wifiGone,
      );
    } on FakeWifiException {
      return null;
    }
  }

  @override
  Future<void> leave() async {
    _camera._joined = false;
    try {
      await _camera._request('leave', const {}, (_) {}, lost: _wifiGone);
    } on FakeWifiException {
      // The link is gone, and the association with it.
    }
  }

  @override
  Stream<void> get lost => _camera._wifiLost.stream;
}

final class _RemotePairingSetting implements PairingSetting {
  new(this._camera);

  final RemoteFakeCamera _camera;

  @override
  Future<int?> value() => _camera._request(
    'setting.value',
    const {},
    (result) => result as int?,
    lost: _settingGone,
  );

  @override
  Future<bool> isHeld() => _camera._request(
    'setting.isHeld',
    const {},
    (result) => result! as bool,
    lost: _settingGone,
  );

  @override
  Future<PairingSettingRecord?> record() => _camera._request(
    'setting.record',
    const {},
    decodeSettingRecord,
    lost: _settingGone,
  );

  @override
  Future<void> setRecord(PairingSettingRecord? record) => _camera._request(
    'setting.setRecord',
    {'record': encodeSettingRecord(record)},
    (_) {},
    lost: _settingGone,
  );

  @override
  Future<PairingSettingHold> turnOn({PairingSettingRecord? leftover}) {
    final id = ++_camera._lastId;
    return _camera._request(
      'setting.turnOn',
      {'leftover': encodeSettingRecord(leftover)},
      (_) => _camera._holds[id] = _RemoteSettingHold(_camera, id),
      lost: _settingGone,
      id: id,
    );
  }

  @override
  Future<void> putBack(PairingSettingRecord leftover) => _camera._request(
    'setting.putBack',
    {'leftover': encodeSettingRecord(leftover)},
    (_) {},
    lost: _settingGone,
  );
}

final class _RemoteSettingHold implements PairingSettingHold {
  new(this._camera, this._id);

  final RemoteFakeCamera _camera;
  final int _id;
  final Completer<void> _ended = Completer();

  @override
  Future<void> get inEffect =>
      _camera._request('setting.inEffect', {'hold': _id}, (_) {}, lost: _gone);

  @override
  Future<void> get ended => _ended.future;

  @override
  Future<void> release() => _camera._request(
    'setting.release',
    {'hold': _id},
    (_) {},
    lost: const PairingSettingException(
      PairingSettingFailure.notRestored,
      'no link to the virtual camera',
    ),
  );

  static const _gone = PairingSettingException(
    PairingSettingFailure.notInEffect,
    'no link to the virtual camera',
  );
}
