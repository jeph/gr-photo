import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:gr_camera/gr_camera.dart';

enum PairingBluetooth { checking, ready, off, denied, unsupported, error }

/// Checks Bluetooth and looks for cameras to pair nearby.
final class CameraFinder extends ChangeNotifier {
  new(this._environment);

  final GrCameraEnvironment _environment;

  PairingBluetooth _bluetooth = PairingBluetooth.checking;
  Object? _error;
  int _generation = 0;
  NearbyScanner? _scanner;
  bool _disposed = false;

  PairingBluetooth get bluetooth => _bluetooth;

  /// Set while [bluetooth] is [PairingBluetooth.error].
  Object? get error => _error;

  /// Set while [bluetooth] is [PairingBluetooth.ready].
  NearbyScanner? get scanner => _scanner;

  /// Checks and looks from the start.
  Future<void> start() async {
    stop();
    final generation = _generation;
    _error = null;
    notifyListeners();
    bool current() => !_disposed && generation == _generation;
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
      _error = e;
      notifyListeners();
    }
  }

  /// Stops looking, until [start]. Tells no listener: the page that shows
  /// this may still rebuild under the one that covers it.
  void stop() {
    _generation++;
    _scanner?.dispose();
    _scanner = null;
    _bluetooth = PairingBluetooth.checking;
  }

  @override
  void dispose() {
    _disposed = true;
    stop();
    super.dispose();
  }
}
