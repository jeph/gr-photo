import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/src/cameras/domain/camera_store.dart';
import 'package:grphoto/src/connection/domain/connection_controller.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';
import 'package:grphoto/src/pairing/domain/camera_finder.dart';
import 'package:grphoto/src/pairing/domain/paired_camera.dart';

enum PairingPage { find, instructions, pairing, failed }

/// Finds a new camera nearby, pairs it once the user has opened Execute
/// Pairing on it, saves it and connects to it.
///
/// Pairing never retries by itself: the camera's pairing mode is one-shot,
/// so every attempt starts from the user reopening Execute Pairing.
final class PairingController extends ChangeNotifier {
  new({
    required this._environment,
    required this._cameras,
    required this._connection,
    required this._clientName,
    required this._onPaired,
  }) {
    _finder.addListener(notifyListeners);
  }

  final GrCameraEnvironment _environment;
  final CameraStore _cameras;
  final ConnectionController _connection;

  /// Written to the camera's Paired Devices list.
  final String _clientName;

  /// Called with the serial of the camera just paired, before it is saved.
  final void Function(String serial) _onPaired;

  PairingPage _page = PairingPage.find;
  late final CameraFinder _finder = CameraFinder(_environment);

  NearbyCamera? _selected;
  PairingRun? _run;
  GrPairingStage _stage = GrPairingStage.scanning;
  Object? _pairingError;

  /// Starting to pair dropped the session to the current camera, so leaving
  /// without a new pairing can bring it back.
  bool _droppedSession = false;
  bool _paired = false;
  bool _disposed = false;

  PairingPage get page => _page;

  /// What the find page shows.
  CameraFinder get finder => _finder;

  Set<String> get pairedSerials => {for (final c in _cameras.cameras) c.serial};

  NearbyCamera? get selected => _selected;

  GrPairingStage get stage => _stage;

  Object? get pairingError => _pairingError;

  /// When the [selected] camera accepts the next pairing attempt; null when
  /// it does now.
  DateTime? get nextAttemptAt =>
      PairingRun.nextAttemptAt(_environment, _selected!);

  /// Checks Bluetooth and looks for cameras nearby, from the start.
  Future<void> startFinding() {
    _page = PairingPage.find;
    return _finder.start();
  }

  /// Stops looking while another page is on top; [startFinding] looks again.
  void stopFinding() => _finder.stop();

  void select(NearbyCamera camera) {
    stopFinding();
    _selected = camera;
    _page = PairingPage.instructions;
    notifyListeners();
  }

  /// Pairs the [selected] camera, ending the session to the current one.
  Future<void> pair() async {
    final selected = _selected;
    if (selected == null || _run != null) return;
    final run = PairingRun(
      _environment,
      target: selected,
      clientName: _clientName,
    );
    _run = run;
    _stage = GrPairingStage.scanning;
    _pairingError = null;
    _page = PairingPage.pairing;
    notifyListeners();
    switch (_connection.status) {
      case ConnectionStatus.connecting ||
          ConnectionStatus.bluetooth ||
          ConnectionStatus.connected:
        _droppedSession = true;
      case ConnectionStatus.offline || ConnectionStatus.failed:
        break;
    }
    // The session may hold a link to this very camera; pairing needs it.
    await _connection.disconnect();
    if (run.cancelled) return;
    final GrPairedCamera paired;
    try {
      paired = await run.start(
        onStage: (stage) {
          if (_disposed || _run != run) return;
          _stage = stage;
          notifyListeners();
        },
      );
    } on Object catch (e) {
      if (_disposed || run.cancelled) return;
      _run = null;
      _pairingError = e;
      _page = PairingPage.failed;
      notifyListeners();
      return;
    }
    if (_disposed || run.cancelled) return;
    await _finish(paired);
  }

  Future<void> _finish(GrPairedCamera paired) async {
    _run = null;
    _paired = true;
    final saved = savedCameraFor(paired, _cameras);
    _onPaired(saved.serial);
    await _cameras.add(saved);
    // Saving made the new camera the current one.
    unawaited(_connection.connect());
  }

  /// Stops the running attempt and returns to the instructions, since the
  /// next attempt needs Execute Pairing reopened anyway.
  Future<void> cancelPairing() async {
    final run = _run;
    _run = null;
    showInstructions();
    await run?.cancel();
  }

  /// Stops an attempt still running, as the flow closes. Not left to
  /// [dispose]: the flow lives on during its exit animation, long enough for
  /// a late OK on the camera to finish pairing and save it.
  Future<void> stopPairing() async {
    final run = _run;
    _run = null;
    await run?.cancel();
  }

  void showInstructions() {
    _pairingError = null;
    _page = PairingPage.instructions;
    notifyListeners();
  }

  /// Stops what is running, and brings back the session that pairing
  /// dropped when no camera was paired.
  @override
  void dispose() {
    _disposed = true;
    _finder.dispose();
    final run = _run;
    _run = null;
    // The session comes back once the run has let go of its link.
    final released = run?.cancel() ?? Future<void>.value();
    if (_droppedSession && !_paired && _cameras.current != null) {
      unawaited(released.whenComplete(_connection.connect));
    }
    super.dispose();
  }
}
