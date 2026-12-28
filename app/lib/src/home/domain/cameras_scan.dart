import 'dart:async';

import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/src/cameras/domain/camera_presence.dart';
import 'package:grphoto/src/cameras/domain/camera_store.dart';
import 'package:grphoto/src/connection/domain/connection_controller.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';

/// Decides when the Cameras screen scans for the paired cameras
/// ([presence]), and connects to the one used last by itself.
final class CamerasScan {
  new({
    required this._environment,
    required this._cameras,
    required this._connection,
    required this._visible,
    required this._shown,
    required this._autoConnect,
  }) : presence = CameraPresence(_environment) {
    _cameras.addListener(update);
    _connection.addListener(update);
    presence.addListener(_onPresence);
  }

  final GrCameraEnvironment _environment;
  final CameraStore _cameras;
  final ConnectionController _connection;
  final CameraPresence presence;

  /// Connect to the camera used last as soon as the scan sees it nearby, once
  /// each time this is set.
  bool get autoConnect => _autoConnect;
  bool _autoConnect;
  set autoConnect(bool value) {
    if (value && !_autoConnect) _autoConnected = false;
    _autoConnect = value;
  }

  /// The app is on the screen.
  bool get visible => _visible;
  bool _visible;
  set visible(bool value) {
    if (value == _visible) return;
    _visible = value;
    if (!value) _forgetDenial();
    update();
  }

  /// The home dock shows the Cameras screen.
  bool get shown => _shown;
  bool _shown;
  set shown(bool value) {
    if (value == _shown) return;
    _shown = value;
    if (!value) _forgetDenial();
    update();
  }

  /// Another route (pairing, details, settings) is on top.
  bool get covered => _covered;
  bool _covered = false;
  set covered(bool value) {
    _covered = value;
    if (value) _forgetDenial();
    update();
  }

  /// The Bluetooth permission's last answer; null until asked, and again
  /// once a denial may have changed ([_forgetDenial]).
  bool? _permission;
  bool _askingPermission = false;
  bool _autoConnected = false;
  bool _disposed = false;

  bool get _inFront => _shown && !_covered;

  /// Scans while the screen is in front and the app visible, a Bluetooth
  /// camera is paired and no connection attempt needs Bluetooth for itself.
  void update() {
    if (_disposed) return;
    final hasBleCamera = _cameras.cameras.any((c) => !c.isWifiOnly);
    final want =
        _visible &&
        _inFront &&
        hasBleCamera &&
        _connection.status != ConnectionStatus.connecting;
    if (!want) {
      if (presence.scanning) unawaited(presence.stop());
      return;
    }
    switch (_permission) {
      case null when !_askingPermission:
        unawaited(_askPermission());
      case true when !presence.scanning:
        presence.start();
      case _:
        break;
    }
  }

  Future<void> _askPermission() async {
    _askingPermission = true;
    final granted = await _environment.requestBluetoothPermission();
    _askingPermission = false;
    if (_disposed) return;
    _permission = granted;
    update();
  }

  /// The user may grant a denied permission in the system settings, or on
  /// another route (pairing), while the screen is not in front.
  void _forgetDenial() {
    if (_permission == false) _permission = null;
  }

  void _onPresence() {
    final current = _cameras.current;
    if (_autoConnect &&
        !_autoConnected &&
        _inFront &&
        current != null &&
        _connection.status == ConnectionStatus.offline &&
        presence.of(current) != Presence.away) {
      _autoConnected = true;
      unawaited(connect(current.serial));
    }
  }

  /// Connects to the paired camera [serial], stopping the scan before the
  /// connection starts its own.
  Future<void> connect(String serial) async {
    await presence.stop();
    await _connection.connectTo(serial);
  }

  /// Makes the paired camera [serial] the current one, stopping the scan
  /// before what comes next uses Bluetooth.
  Future<void> select(String serial) async {
    await presence.stop();
    await _cameras.select(serial);
  }

  void dispose() {
    _disposed = true;
    _cameras.removeListener(update);
    _connection.removeListener(update);
    presence
      ..removeListener(_onPresence)
      ..dispose();
  }
}
