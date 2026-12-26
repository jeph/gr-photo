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
  String? _addedSerial;

  /// Set when connecting dropped the session to the current camera, so
  /// leaving without a new camera can bring it back.
  bool _droppedSession = false;
  bool _disposed = false;

  WifiSetupPage get page => _page;

  /// How far the running attempt is; null without one.
  WifiSetupStage? get stage => _stage;

  /// Why the last attempt failed.
  WifiSetupException? get error => _error;

  /// The camera added, on [WifiSetupPage.done].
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
    notifyListeners();
  }

  /// Stops the running attempt.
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

  /// Adds the camera whose Wi-Fi is [networkName] with [passphrase], as the
  /// user typed them, ending the session to the current one. Does nothing
  /// while either is empty or an attempt runs.
  Future<void> connect({
    required String networkName,
    required String passphrase,
  }) async {
    if (_run != null) return;
    final ssid = networkName.trim();
    if (ssid.isEmpty || passphrase.isEmpty) return;

    if (_connection.status != ConnectionStatus.offline) {
      _droppedSession = true;
      await _connection.disconnect();
      if (_disposed) return;
    }

    final run = WifiCameraSetup(
      _environment,
      ssid: ssid,
      passphrase: passphrase,
    );
    _run = run;
    _stage = WifiSetupStage.joining;
    _error = null;
    notifyListeners();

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
      await _cameras.add(saved);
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
