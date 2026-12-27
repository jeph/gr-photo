import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/src/cameras/domain/camera_store.dart';
import 'package:grphoto/src/connection/domain/connection_controller.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';
import 'package:grphoto/src/pairing/domain/camera_finder.dart';
import 'package:grphoto/src/pairing/domain/paired_camera.dart';

enum GuardedPairingPage {
  find,

  /// What pairing does to other Bluetooth devices, before anything changes.
  prepare,

  /// The user's approval, then the setting going on.
  turningOn,

  /// The camera has to show Execute Pairing now.
  ready,
  connecting,

  /// The camera and the computer show the code, or the camera alone.
  code,

  /// The camera keeps the pairing, the setting goes off and the pairing is
  /// proved.
  finishing,

  /// The camera is saved, also when what followed failed
  /// ([GuardedPairingController.failure]).
  done,

  /// Nothing was paired; waits for the setting to be off.
  stopping,

  /// Nothing was paired, for [GuardedPairingController.failure].
  stopped,
}

/// Finds a new camera nearby and pairs it on a computer that needs a setting
/// of its Bluetooth on for that ([GuardedPairingRun]), saves it and connects
/// to it. `PairingController` is a phone's.
///
/// Once the setting is on, every way out goes through [stop].
final class GuardedPairingController extends ChangeNotifier {
  new({
    required this._environment,
    required this._cameras,
    required this._connection,
    required this._clientName,
  }) {
    finder.addListener(notifyListeners);
  }

  final GrCameraEnvironment _environment;
  final CameraStore _cameras;
  final ConnectionController _connection;

  /// Written to the camera's Paired Devices list.
  final String _clientName;

  late final CameraFinder finder = CameraFinder(_environment);

  GuardedPairingPage _page = GuardedPairingPage.find;
  NearbyCamera? _selected;
  GuardedPairingRun? _run;
  GuardedPairingStage? _stage;

  /// The part of the run going on, which never fails.
  Future<void> _work = Future.value();
  bool _settingChanged = false;
  GuardedPairingException? _failure;
  String? _savedSerial;

  /// Pairing dropped the session to the current camera, so leaving without a
  /// new pairing can bring it back.
  bool _droppedSession = false;
  Timer? _bluetoothCheck;
  bool _disposed = false;

  GuardedPairingPage get page => _page;

  Set<String> get pairedSerials => {for (final c in _cameras.cameras) c.serial};

  /// Set from [GuardedPairingPage.prepare] on.
  NearbyCamera? get selected => _selected;

  /// The stage the run reached last.
  GuardedPairingStage? get stage => _stage;

  /// The camera has been paired by the run on [GuardedPairingPage.finishing].
  bool get paired => _run?.paired != null || _savedSerial != null;

  /// The setting was on during the last run.
  bool get settingChanged => _settingChanged;

  /// Why [GuardedPairingPage.stopped]; on [GuardedPairingPage.done] what
  /// went wrong after pairing, null when nothing did.
  GuardedPairingException? get failure => _failure;

  /// Set on [GuardedPairingPage.done].
  String? get savedSerial => _savedSerial;

  /// Leaving now has to wait for [stop].
  bool get running => _run != null;

  /// When the [selected] camera accepts the next pairing attempt; null when
  /// it does now.
  DateTime? get nextAttemptAt => switch (_selected) {
    final camera? => PairingRun.nextAttemptAt(_environment, camera),
    null => null,
  };

  Future<void> startFinding() {
    _page = GuardedPairingPage.find;
    _bluetoothCheck ??= Timer.periodic(
      const Duration(seconds: 1),
      (_) => _lookOnceBluetoothIsBack(),
    );
    return finder.start();
  }

  void _stopFinding() {
    _bluetoothCheck?.cancel();
    _bluetoothCheck = null;
    finder.stop();
  }

  /// The user turns Bluetooth on beside the window, and turning off a setting
  /// that an earlier pairing left on restarts it.
  Future<void> _lookOnceBluetoothIsBack() async {
    bool off() =>
        finder.bluetooth == PairingBluetooth.off ||
        switch (finder.scanner?.error) {
          BleException(code: BleErrorCode.poweredOff) => true,
          _ => false,
        };
    if (!off()) return;
    final state = await _environment.bluetoothState();
    if (state == BleAdapterState.poweredOn &&
        _bluetoothCheck != null &&
        off()) {
      await finder.start();
    }
  }

  void select(NearbyCamera camera) {
    _stopFinding();
    _selected = camera;
    _show(GuardedPairingPage.prepare);
  }

  /// Back to [GuardedPairingPage.prepare], for another try with the
  /// [selected] camera.
  void tryAgain() {
    if (_run == null) _show(GuardedPairingPage.prepare);
  }

  /// Has the setting turned on for the [selected] camera, ending the session
  /// to the current one. Asks the user for approval.
  void turnOn() {
    final selected = _selected;
    if (selected == null || _run != null) return;
    final run = _run = GuardedPairingRun(
      _environment,
      target: selected,
      clientName: _clientName,
      onStage: _onStage,
    );
    final restarting = _mayBeRestarting;
    _stage = null;
    _failure = null;
    _settingChanged = false;
    _show(GuardedPairingPage.turningOn);
    _work = _turnOn(run, restarting: restarting);
  }

  Future<void> _turnOn(
    GuardedPairingRun run, {
    required bool restarting,
  }) async {
    switch (_connection.status) {
      case ConnectionStatus.connecting ||
          ConnectionStatus.bluetooth ||
          ConnectionStatus.connected:
        _droppedSession = true;
      case ConnectionStatus.offline || ConnectionStatus.failed:
        break;
    }
    // Bluetooth restarts, and the session may hold a link to this camera.
    await _connection.disconnect();
    if (restarting) await _bluetoothBack(unless: () => run.cancelled);
    // Cancelled before the user was asked anything: [stop] does the rest.
    if (run.cancelled) return;
    try {
      await run.prepare();
    } on GuardedPairingException catch (e) {
      // One who cancelled declines the prompt that is left.
      final declined = e.failure == GuardedPairingFailure.approvalDeclined;
      await _end(
        run.cancelled && declined
            ? GuardedPairingException(
                GuardedPairingFailure.cancelled,
                settingLeftOn: e.settingLeftOn,
              )
            : e,
      );
      return;
    }
    unawaited(run.expired.then((e) => _run == run ? _end(e) : null));
  }

  /// Pairs the camera, which has to show Execute Pairing.
  void pair() {
    final run = _run;
    if (run == null || _page != GuardedPairingPage.ready) return;
    _show(GuardedPairingPage.connecting);
    _work = _pair(run);
  }

  Future<void> _pair(GuardedPairingRun run) async {
    try {
      final paired = await run.pair(onPairingStage: _onPairingStage);
      await _end(null, paired: paired);
    } on GuardedPairingException catch (e) {
      await _end(e, paired: e.paired);
    }
  }

  /// Stops the run wherever it is; completes once the setting is off, or
  /// can't be turned off, and [page] says so. A camera paired by then is
  /// kept.
  Future<void> stop() async {
    final run = _run;
    if (run == null) return;
    if (run.paired == null) _show(GuardedPairingPage.stopping);
    var result = const GuardedPairingException(GuardedPairingFailure.cancelled);
    try {
      await run.cancel();
    } on GuardedPairingException catch (e) {
      result = e;
    }
    await _work;
    if (_run == run) await _end(result);
  }

  Future<void> _end(
    GuardedPairingException? failure, {
    GrPairedCamera? paired,
  }) async {
    _failure = failure;
    if (paired != null) {
      final saved = savedCameraFor(paired, _cameras);
      _savedSerial = saved.serial;
      try {
        await _cameras.add(saved);
      } on Object {
        // The log has it. The list holds the camera and is written whole
        // with the next change.
      }
    }
    _run = null;
    if (paired == null) return _show(GuardedPairingPage.stopped);
    // Saving made the new camera the current one. It is not wanted by one
    // who stopped, such as by quitting.
    if (failure?.failure != GuardedPairingFailure.cancelled) {
      unawaited(_connection.connect());
    }
    _show(GuardedPairingPage.done);
  }

  void _onStage(GuardedPairingStage stage) {
    _stage = stage;
    if (stage == GuardedPairingStage.turningOn ||
        stage == GuardedPairingStage.restoring) {
      _settingChanged = true;
    }
    final run = _run;
    if (run == null) return;
    _show(switch (stage) {
      _ when run.cancelled && run.paired == null => GuardedPairingPage.stopping,
      GuardedPairingStage.approval ||
      GuardedPairingStage.turningOn ||
      GuardedPairingStage.waitingForBluetooth => GuardedPairingPage.turningOn,
      GuardedPairingStage.ready => GuardedPairingPage.ready,
      GuardedPairingStage.pairing => GuardedPairingPage.connecting,
      GuardedPairingStage.restoring when run.paired == null =>
        GuardedPairingPage.stopping,
      GuardedPairingStage.restoring ||
      GuardedPairingStage.proving ||
      GuardedPairingStage.done => GuardedPairingPage.finishing,
    });
  }

  void _onPairingStage(GrPairingStage stage) {
    if (_run?.cancelled ?? true) return;
    _show(switch (stage) {
      GrPairingStage.scanning => GuardedPairingPage.connecting,
      GrPairingStage.awaitingConfirmation => GuardedPairingPage.code,
      GrPairingStage.registering => GuardedPairingPage.finishing,
    });
  }

  void _show(GuardedPairingPage page) {
    if (_disposed) return;
    _page = page;
    notifyListeners();
  }

  /// Turns off a setting still on, and brings back the session that pairing
  /// dropped when no camera was paired.
  @override
  void dispose() {
    _disposed = true;
    _stopFinding();
    finder.dispose();
    unawaited(_leave());
    super.dispose();
  }

  Future<void> _leave() async {
    await stop();
    if (!_droppedSession || _savedSerial != null) return;
    if (_mayBeRestarting) await _bluetoothBack();
    if (_cameras.current != null) await _connection.connect();
  }

  /// The setting going off restarts Bluetooth, which neither the end of a run
  /// nor turning off a setting it left on waits for.
  bool get _mayBeRestarting =>
      _settingChanged || (_failure?.settingLeftOn ?? false);

  /// Waits for Bluetooth to be back on, for 10 s at most \[design\].
  Future<void> _bluetoothBack({bool Function()? unless}) async {
    for (var i = 0; i < 20 && !(unless?.call() ?? false); i++) {
      final state = await _environment.bluetoothState();
      if (state == BleAdapterState.poweredOn) return;
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
  }
}
