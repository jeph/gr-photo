import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:gr_fake_camera/src/fake_camera.dart';
import 'package:gr_fake_camera/src/remote/virtual_camera_server.dart';
import 'package:gr_protocol/gr_protocol.dart';

/// What a person or a radio does to a virtual camera, over HTTP for
/// tests and curl: `GET /state`, and `POST /actions/<name>` with a JSON
/// object. None of it belongs to a real camera's API.
final class VirtualCameraControl {
  /// Controls the camera [_link] serves. [log] gets a line for every
  /// action.
  new(this._link, {this.log});

  /// Receives the lines of the log.
  final void Function(String line)? log;

  final VirtualCameraServer _link;
  HttpServer? _server;

  FakeGrCamera get _camera => _link.camera;

  /// Listens on [address], loopback when null, and [port], a free one when
  /// 0; returns the port.
  Future<int> start({InternetAddress? address, int port = 0}) async {
    final server = await HttpServer.bind(
      address ?? InternetAddress.loopbackIPv4,
      port,
    );
    _server = server;
    server.listen((request) => unawaited(_handle(request)));
    return server.port;
  }

  /// Stops listening.
  Future<void> close() async => await _server?.close(force: true);

  /// The camera and its phone now, as `GET /state` answers.
  Map<String, Object?> get state => {
    'powered': _camera.poweredOn,
    'inRange': _camera.inRange,
    'bonded': _camera.bonded,
    'pairing': _camera.pairingPending
        ? 'pending'
        : _camera.executePairingOpen
        ? 'open'
        : 'closed',
    // `held` by the app while it pairs, `left-on` after an app or a root
    // process that was killed.
    'pairingSetting': _camera.holdsPairingSetting
        ? 'held'
        : _camera.pairingSettingValue == PairingSetting.on
        ? 'left-on'
        : 'off',
    'bluetoothLinks': _camera.linkCount,
    'wifiOn': _camera.wlanOn,
    'wifiJoined': _camera.wifiJoined,
    'battery': _camera.battery,
    'mode': _camera.exposureModeText,
    'pictures': _camera.photos.length,
    // The path `delete-picture` takes.
    'newestPicture': _camera.photos.lastOrNull?.path.toString(),
    'liveViewStreams': _camera.liveViewStreams,
    'clientConnected': _link.clientConnected,
    'computerNetwork': switch (_camera.computerNetwork) {
      null => null,
      final network => {
        'staysOnline': network.staysOnline,
        'addressConflict': network.addressConflict,
        'stillOnCamera': network.stillOnCamera,
      },
    },
  };

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    Object? result;
    try {
      result = await _answer(request);
    } on _Refused catch (refused) {
      response.statusCode = refused.status;
      if (refused.allow case final allow?) {
        response.headers.set(HttpHeaders.allowHeader, allow);
      }
      result = {'error': refused.message};
    } on FormatException catch (error) {
      response.statusCode = HttpStatus.badRequest;
      result = {'error': error.message};
    } on IOException {
      // The client went away while it sent its request.
      return;
    }
    response
      ..headers.contentType = ContentType.json
      ..write(jsonEncode(result));
    try {
      await response.close();
    } on IOException {
      // The client went away; the action is done all the same.
    }
  }

  Future<Object?> _answer(HttpRequest request) async {
    // A browser adds `Origin` to what a web page posts elsewhere, so
    // refusing it keeps pages from driving the camera.
    if (request.headers['origin'] != null) {
      throw const _Refused(403, 'requests from web pages are refused');
    }
    final path = request.uri.path;
    if (path == '/state') {
      if (request.method == 'GET') return state;
      throw const _Refused(405, 'use GET', allow: 'GET');
    }
    final name = path.startsWith('/actions/')
        ? path.substring('/actions/'.length)
        : null;
    final fields = _fields[name];
    if (name == null || fields == null) {
      throw _Refused(404, 'unknown route $path');
    }
    if (request.method != 'POST') {
      throw const _Refused(405, 'use POST', allow: 'POST');
    }
    final body = await utf8.decodeStream(request);
    final arguments = body.isEmpty ? const <String, Object?>{} : _object(body);
    for (final key in arguments.keys) {
      if (!fields.contains(key)) throw FormatException('unknown field $key');
    }
    final accepted = _act(name, arguments);
    log?.call('control $name $body${accepted ? '' : ' (nothing to do)'}');
    // What the action set off, such as the end of a pairing, is part of the
    // state it answers with.
    await Future<void>.delayed(Duration.zero);
    return {'accepted': accepted, 'state': state};
  }

  static Map<String, Object?> _object(String body) =>
      switch (jsonDecode(body)) {
        final Map<String, Object?> object => object,
        _ => throw const FormatException('expected a JSON object'),
      };

  /// Every action and the fields it takes.
  static const _fields = <String?, Set<String>>{
    'power-on': {},
    'power-off': {'bluetooth'},
    'wifi': {'on'},
    'range': {'on'},
    'drop-bluetooth': {},
    'pairing': {'do'},
    'pairing-setting': {'do'},
    'add-picture': {},
    'delete-picture': {'path'},
    'battery': {'level'},
    'orientation': {'value'},
    'mode': {'value'},
    'phone-bluetooth': {'on'},
    'computer-network': {'staysOnline', 'addressConflict', 'stillOnCamera'},
  };

  /// Does [action]; false when there was nothing to do in the state the
  /// camera is in. Throws [FormatException] for a value it doesn't take.
  bool _act(String action, Map<String, Object?> arguments) {
    T argument<T>(String key) => switch (arguments[key]) {
      final T value => value,
      _ => throw FormatException('$key must be a $T'),
    };

    switch (action) {
      case 'power-on':
        if (_camera.poweredOn) return false;
        _camera.poweredOn = true;
      case 'power-off':
        final keepsBluetooth = argument<bool?>('bluetooth') ?? true;
        if (keepsBluetooth) {
          if (!_camera.poweredOn) return false;
          _camera.poweredOn = false;
        } else {
          if (!_camera.bluetoothOn) return false;
          _camera.powerOffFully();
        }
      case 'wifi':
        final on = argument<bool>('on');
        if (!_camera.poweredOn || on == _camera.wlanOn) return false;
        on ? _camera.turnOnWifi() : _camera.dropWifi();
      case 'range':
        final on = argument<bool>('on');
        if (on == _camera.inRange) return false;
        _camera.inRange = on;
      case 'drop-bluetooth':
        if (_camera.linkCount == 0) return false;
        _camera.dropBluetooth();
      case 'pairing':
        return _pairing(argument('do'));
      case 'pairing-setting':
        return _pairingSetting(argument('do'));
      case 'add-picture':
        return _camera.takePicture() != null;
      case 'delete-picture':
        final path = GrPhotoPath.parse(argument('path'));
        return _camera.poweredOn && _camera.removePhoto(path);
      case 'battery':
        final level = argument<int>('level');
        if (level < 0 || level > 100) {
          throw const FormatException('level must be 0 to 100');
        }
        _camera.battery = level;
      case 'orientation':
        _camera.orientation =
            GrCameraOrientation.fromExif(argument('value')) ??
            (throw const FormatException('value must be 1, 3, 6 or 8'));
      case 'mode':
        final (mode, userMode) =
            _modes[argument<String>('value').toUpperCase()] ??
            (throw FormatException(
              'value must be one of ${_modes.keys.join(', ')}',
            ));
        _camera.setExposureMode(mode, userMode: userMode);
      case 'phone-bluetooth':
        final on = argument<bool>('on');
        final state = on
            ? BleAdapterState.poweredOn
            : BleAdapterState.poweredOff;
        if (state == _camera.adapterState) return false;
        _camera.adapterState = state;
        if (!on) _camera.dropBluetooth();
      case 'computer-network':
        final network = ComputerNetwork(
          staysOnline: argument('staysOnline'),
          addressConflict: argument<bool?>('addressConflict') ?? false,
          stillOnCamera: argument<bool?>('stillOnCamera') ?? false,
        );
        if (network == _camera.computerNetwork) return false;
        _camera.computerNetwork = network;
    }
    return true;
  }

  bool _pairing(String step) {
    switch (step) {
      case 'open':
        if (_camera.executePairingOpen) return false;
        _camera.openExecutePairing();
      case 'confirm':
        if (!_camera.pairingPending || _camera.pairsByPasskey) return false;
        _camera.confirmPairing();
      case 'enter-code':
        if (!_camera.pairingPending || !_camera.pairsByPasskey) return false;
        _camera.enterPairingCode();
      case 'reject':
        if (!_camera.pairingPending) return false;
        _camera.rejectPairing();
      case 'forget':
        if (!_camera.bonded) return false;
        _camera.forgetPairing();
      default:
        throw const FormatException(
          'do must be open, confirm, enter-code, reject or forget',
        );
    }
    return true;
  }

  /// What comes of a Mac's administrator prompts from now on, or the end of
  /// the root process that holds the setting on.
  bool _pairingSetting(String step) {
    final outcome = _settingOutcomes[step];
    if (outcome != null) {
      if (_camera.pairingSettingOutcome == outcome) return false;
      _camera.pairingSettingOutcome = outcome;
      return true;
    }
    if (step != 'expire' && step != 'kill') {
      throw FormatException(
        'do must be ${_settingOutcomes.keys.join(', ')}, expire or kill',
      );
    }
    if (!_camera.holdsPairingSetting) return false;
    _camera.endPairingSettingHold(restores: step == 'expire');
    return true;
  }

  static const _settingOutcomes = <String, FakePairingSettingOutcome>{
    'allow': FakePairingSettingOutcome.allow,
    'decline': FakePairingSettingOutcome.decline,
    'in-use': FakePairingSettingOutcome.inUse,
    'not-in-effect': FakePairingSettingOutcome.notInEffect,
    'bluetooth-stays-off': FakePairingSettingOutcome.bluetoothStaysOff,
    'not-restored': FakePairingSettingOutcome.notRestored,
  };

  /// The mode dial's positions, as `/v1/props` names them. Which mode a
  /// user mode holds is ours \[design\].
  static const _modes = <String, (BleExposureMode, BleUserMode)>{
    'P': (BleExposureMode.p, BleUserMode.none),
    'AV': (BleExposureMode.av, BleUserMode.none),
    'TV': (BleExposureMode.tv, BleUserMode.none),
    'M': (BleExposureMode.m, BleUserMode.none),
    'B': (BleExposureMode.b, BleUserMode.none),
    'T': (BleExposureMode.t, BleUserMode.none),
    'BT': (BleExposureMode.bt, BleUserMode.none),
    'SFP': (BleExposureMode.sfp, BleUserMode.none),
    'U1': (BleExposureMode.p, BleUserMode.u1),
    'U2': (BleExposureMode.p, BleUserMode.u2),
    'U3': (BleExposureMode.p, BleUserMode.u3),
  };
}

final class _Refused implements Exception {
  const new(this.status, this.message, {this.allow});

  final int status;
  final String message;

  /// The method the route takes, for a 405.
  final String? allow;
}
