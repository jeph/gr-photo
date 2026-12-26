import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/src/cameras/domain/camera_store.dart';
import 'package:grphoto/src/cameras/domain/saved_camera.dart';
import 'package:grphoto/src/connection/domain/connection_controller.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';

enum PairingPage { find, instructions, pairing, failed }

/// Whether nearby cameras can be looked for over Bluetooth.
enum PairingBluetooth { checking, ready, off, denied, unsupported, error }

/// Pairs a new camera: finds it nearby, pairs it once the user has opened
/// Execute Pairing on it, saves it and connects to it.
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
  });

  final GrCameraEnvironment _environment;
  final CameraStore _cameras;
  final ConnectionController _connection;

  /// Written to the camera's Paired Devices list.
  final String _clientName;

  /// Called with the serial of the camera just paired, before it is saved.
  final void Function(String serial) _onPaired;

  PairingPage _page = PairingPage.find;
  PairingBluetooth _bluetooth = PairingBluetooth.checking;
  Object? _bluetoothError;
  int _findGeneration = 0;
  NearbyScanner? _scanner;

  NearbyCamera? _selected;
  PairingRun? _run;
  GrPairingStage _stage = GrPairingStage.scanning;
  Object? _pairingError;

  /// Set when starting to pair dropped the session to the current camera
  /// (connecting, or linked over Bluetooth or Wi-Fi), so leaving without a
  /// new pairing can bring it back.
  bool _droppedSession = false;
  bool _paired = false;
  bool _disposed = false;

  PairingPage get page => _page;

  PairingBluetooth get bluetooth => _bluetooth;

  /// What went wrong while [bluetooth] is [PairingBluetooth.error].
  Object? get bluetoothError => _bluetoothError;

  /// Lists the cameras nearby while [bluetooth] is [PairingBluetooth.ready].
  NearbyScanner? get scanner => _scanner;

  Set<String> get pairedSerials => {for (final c in _cameras.cameras) c.serial};

  /// The camera picked with [select].
  NearbyCamera? get selected => _selected;

  /// How far the running attempt is.
  GrPairingStage get stage => _stage;

  /// Why the last attempt failed.
  Object? get pairingError => _pairingError;

  /// When the [selected] camera accepts the next pairing attempt; null when
  /// it does now.
  DateTime? get nextAttemptAt =>
      PairingRun.nextAttemptAt(_environment, _selected!);

  // ------------------------------------------------------------------ find

  /// Checks Bluetooth and looks for cameras nearby, from the start.
  Future<void> startFinding() async {
    final generation = ++_findGeneration;
    _stopScanner();
    _page = PairingPage.find;
    _bluetooth = PairingBluetooth.checking;
    _bluetoothError = null;
    notifyListeners();
    await _checkBluetooth(generation);
  }

  Future<void> _checkBluetooth(int generation) async {
    bool current() => !_disposed && generation == _findGeneration;
    try {
      // A denied permission reads as unauthorized.
      final state = await _environment.bluetoothState(waitForStartup: true);
      if (!current()) return;
      switch (state) {
        case BleAdapterState.poweredOff:
          _bluetooth = PairingBluetooth.off;
        case BleAdapterState.unauthorized:
          _bluetooth = PairingBluetooth.denied;
        case BleAdapterState.unsupported:
          _bluetooth = PairingBluetooth.unsupported;
        case BleAdapterState.poweredOn ||
            BleAdapterState.unknown ||
            BleAdapterState.resetting:
          _bluetooth = PairingBluetooth.ready;
          _scanner = NearbyScanner(_environment)..start();
      }
      notifyListeners();
    } on Object catch (e) {
      if (!current()) return;
      _bluetooth = PairingBluetooth.error;
      _bluetoothError = e;
      notifyListeners();
    }
  }

  void _stopScanner() {
    _scanner?.dispose();
    _scanner = null;
  }

  /// Stops looking while another page is on top; [startFinding] looks again.
  void stopFinding() {
    _findGeneration++;
    _stopScanner();
  }

  void select(NearbyCamera camera) {
    stopFinding();
    _selected = camera;
    _page = PairingPage.instructions;
    notifyListeners();
  }

  // --------------------------------------------------------------- pairing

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
    final existing = _cameras.cameras
        .where((c) => c.serial == paired.serialNumber)
        .firstOrNull;
    final saved = SavedCamera(
      paired: paired,
      // Re-pairing a known camera keeps the name the user gave it, and
      // what they chose for its geotagging.
      name: existing?.name ?? SavedCamera.defaultName(paired),
      pairedAt: DateTime.now(),
      liveGeotagging: existing?.liveGeotagging ?? false,
      backgroundGeotagging: existing?.backgroundGeotagging ?? false,
      syncClock: existing?.syncClock ?? true,
      storeLocationInfoPending: existing?.storeLocationInfoPending,
    );
    _onPaired(saved.serial);
    await _cameras.add(saved);
    // Connects to the new camera, which saving made the current one; the
    // Cameras screen shows the steps once Done is pressed.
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

  /// Shows how to pair the [selected] camera (again).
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
    stopFinding();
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
