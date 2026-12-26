import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/src/cameras/domain/camera_store.dart';
import 'package:grphoto/src/cameras/domain/saved_camera.dart';
import 'package:grphoto/src/connection/domain/connection_controller.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';

enum WifiSetupPage { turnOn, credentials, done }

/// Adds a camera that has Wi-Fi alone (GR II) from its network name and
/// password: joins its Wi-Fi, checks the camera, saves it and connects to
/// it.
final class WifiSetupController extends ChangeNotifier {
  new({
    required this._environment,
    required this._cameras,
    required this._connection,
  });

  final GrCameraEnvironment _environment;
  final CameraStore _cameras;
  final ConnectionController _connection;

  WifiSetupPage _page = WifiSetupPage.turnOn;
  WifiCameraSetup? _run;
  WifiSetupStage? _stage;
  WifiSetupException? _error;
  bool _saveFailed = false;
  String? _addedSerial;

  /// Connecting dropped the session to the current camera, so leaving
  /// without a new camera can bring it back.
  bool _droppedSession = false;
  bool _disposed = false;

  WifiSetupPage get page => _page;

  /// Null without a running attempt.
  WifiSetupStage? get stage => _stage;

  WifiSetupException? get error => _error;

  /// Whether the last attempt reached the camera but could not save it on
  /// this phone.
  bool get saveFailed => _saveFailed;

  /// Set on [WifiSetupPage.done].
  String? get addedSerial => _addedSerial;

  void showCredentials() {
    _page = WifiSetupPage.credentials;
    notifyListeners();
  }

  /// Returns from the credentials to the first page, stopping an attempt.
  void showTurnOn() {
    unawaited(cancel());
    _page = WifiSetupPage.turnOn;
    _error = null;
    _saveFailed = false;
    notifyListeners();
  }

  Future<void> cancel() async {
    final run = _run;
    if (run == null) return;
    _run = null;
    if (!_disposed) {
      _stage = null;
      notifyListeners();
    }
    await run.cancel();
  }

  /// Adds the camera, ending the session to the current one. Does nothing
  /// while either argument is empty or an attempt runs.
  Future<void> connect({
    required String networkName,
    required String passphrase,
  }) async {
    if (_stage != null) return;
    final ssid = networkName.trim();
    if (ssid.isEmpty || passphrase.isEmpty) return;

    final run = WifiCameraSetup(
      _environment,
      ssid: ssid,
      passphrase: passphrase,
    );
    _run = run;
    _stage = WifiSetupStage.joining;
    _error = null;
    _saveFailed = false;
    notifyListeners();

    if (_connection.status != ConnectionStatus.offline) _droppedSession = true;
    // Offline too: the status says so while a session still closes.
    await _connection.disconnect();
    if (_disposed || !identical(_run, run)) return;

    try {
      final paired = await run.start(
        onStage: (stage) {
          if (_disposed || !identical(_run, run)) return;
          _stage = stage;
          notifyListeners();
        },
      );
      if (_disposed || !identical(_run, run)) return;
      _run = null;
      final saved = SavedCamera(
        paired: paired,
        name: SavedCamera.defaultName(paired),
        pairedAt: clock.now(),
        wifiApproved: true,
      );
      try {
        await _cameras.add(saved);
      } on Exception {
        if (_disposed) return;
        // The next attempt joins again.
        await run.cancel();
        if (_disposed) return;
        _stage = null;
        _saveFailed = true;
        notifyListeners();
        return;
      }
      if (_disposed) return;
      _addedSerial = saved.serial;
      // Adopt the live Wi-Fi connection without prompting the user again.
      unawaited(_connection.connect());
      _stage = null;
      _page = WifiSetupPage.done;
      notifyListeners();
    } on WifiSetupException catch (e) {
      if (_disposed || !identical(_run, run)) return;
      _run = null;
      _stage = null;
      if (e.reason != WifiSetupFailure.cancelled) _error = e;
      notifyListeners();
    } on Object {
      if (_disposed || !identical(_run, run)) return;
      _run = null;
      _stage = null;
      _error = const WifiSetupException(
        WifiSetupFailure.joinFailed,
        'Unexpected Wi-Fi setup error',
      );
      notifyListeners();
    }
  }

  /// Stops what is running, and brings back the session that connecting
  /// dropped when no camera was added.
  @override
  void dispose() {
    _disposed = true;
    final run = _run;
    _run = null;
    final released = run?.cancel() ?? Future<void>.value();
    if (_droppedSession && _addedSerial == null && _cameras.current != null) {
      unawaited(released.whenComplete(_connection.connect));
    }
    super.dispose();
  }
}
