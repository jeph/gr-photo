import 'dart:async';

import 'package:clock/clock.dart';
import 'package:gr_camera/src/environment.dart';
import 'package:gr_camera/src/nearby.dart';
import 'package:gr_camera/src/pairing.dart';
import 'package:gr_protocol/gr_protocol.dart';

/// Where a [GuardedPairingRun] is, in this order. A run that fails or is
/// cancelled goes to [restoring] from wherever it is once the setting was
/// touched, and ends there.
enum GuardedPairingStage {
  /// The system asks the user to approve changing the setting.
  approval,

  /// The setting goes on and Bluetooth restarts: every Bluetooth device
  /// disconnects for a few seconds.
  turningOn,

  /// Waiting for Bluetooth to be back on.
  waitingForBluetooth,

  /// The camera can be put on Execute Pairing and paired
  /// ([GuardedPairingRun.pair]).
  ready,

  /// A [PairingRun] pairs the camera.
  pairing,

  /// The setting goes back to what it was and Bluetooth restarts once more.
  restoring,

  /// Reconnecting to the camera once, which only works when the pairing
  /// will last.
  proving,

  /// The camera is paired, and the setting is back as it was.
  done,
}

/// Why a [GuardedPairingRun] failed.
enum GuardedPairingFailure {
  /// The user did not approve changing the setting. Nothing was changed.
  approvalDeclined,

  /// The system offers no way to change the setting. Nothing was changed.
  settingUnavailable,

  /// Another copy of the app holds the setting, for a pairing or while it
  /// puts it back. Nothing was changed; it can be tried again once that one
  /// is done.
  settingInUse,

  /// The setting was changed, but Bluetooth does not say that it runs with
  /// it, so nothing was paired.
  overrideNotInEffect,

  /// Bluetooth is off, or did not come back on after one of its restarts.
  /// With [GuardedPairingException.paired] that was the second one.
  bluetoothNotOn,

  /// The setting went off before the camera was paired: its time limit ran
  /// out, or what held it on was ended.
  overrideEnded,

  /// Pairing itself failed; [GuardedPairingException.cause] is what the
  /// [PairingRun] threw.
  pairingFailed,

  /// The camera is paired, but the setting could not be turned off.
  restoreFailed,

  /// The camera is paired and the setting is off, but the camera could not
  /// be reconnected to. It may have been turned off or out of reach, or the
  /// pairing doesn't last.
  proofFailed,

  /// [GuardedPairingRun.cancel] was called.
  cancelled,
}

/// Thrown by a [GuardedPairingRun]; [failure] says which step failed.
final class GuardedPairingException implements Exception {
  /// A failure with what is left of the run.
  const new(
    this.failure, {
    this.settingLeftOn = false,
    this.paired,
    this.cause,
  });

  /// Which step failed.
  final GuardedPairingFailure failure;

  /// The setting could not be turned off after this failure, whichever it
  /// is. `LeftoverPairingSetting.remove` tries again.
  final bool settingLeftOn;

  /// The camera, when it was paired before the failure. Its pairing is
  /// known to last only when nothing failed.
  final GrPairedCamera? paired;

  /// Underlying error, when there is one.
  final Object? cause;

  @override
  String toString() =>
      'GuardedPairingException(${failure.name}'
      '${settingLeftOn ? ', setting left on' : ''}'
      '${paired == null ? '' : ', paired'})'
      '${cause == null ? '' : ': $cause'}';
}

/// One pairing of [target] on a computer that needs a Bluetooth setting for
/// it (`GrCameraEnvironment.pairsWithSetting`): [prepare] turns the setting
/// on after the user's approval, [pair] pairs the camera, turns the setting
/// off again and proves the pairing by reconnecting
/// (research/macos-desktop.md §3).
///
/// Whatever happens after [prepare] was approved, the setting is turned off
/// again before either call completes; a run left between the two has to be
/// [cancel]led, and turns it off by itself after a time limit ([expired]).
/// Nothing is paired unless Bluetooth itself has said that it runs with the
/// setting. A run can't be used twice.
final class GuardedPairingRun {
  /// A run pairing [target] over [camera]'s Bluetooth as [clientName].
  /// `onStage` hears of every stage as it starts.
  new(
    GrCameraEnvironment camera, {
    required this.target,
    required this.clientName,
    this._onStage,
  }) : _camera = camera,
       _setting =
           camera.pairingSetting ??
           (throw StateError('cameras are paired without a setting here'));

  /// For Bluetooth to be on again after a restart \[design\].
  static const bluetoothTimeout = Duration(seconds: 20);

  /// For the one reconnect of the proof, as for any connect.
  static const _proofTimeout = Duration(seconds: 35);

  /// Camera to pair, as the scan saw it.
  final NearbyCamera target;

  /// Written to the camera's Paired Devices list.
  final String clientName;

  final GrCameraEnvironment _camera;
  final PairingSetting _setting;
  final void Function(GuardedPairingStage stage)? _onStage;

  GuardedPairingStage? _stage;
  GrPairedCamera? _paired;
  PairingSettingHold? _hold;
  bool _holdEnded = false;
  PairingRun? _pairing;
  BleConnection? _proof;
  final Completer<void> _cancel = Completer();
  final Completer<GuardedPairingException> _expired = Completer();

  /// The [prepare] or [pair] that runs, without its error.
  Future<void> _running = Future.value();

  /// Set once turning the setting off has started; whether it worked.
  Future<bool>? _restoring;

  /// The stage reached last; null before [prepare].
  GuardedPairingStage? get stage => _stage;

  /// The camera from the moment it is paired, which is before the setting is
  /// off again and [pair] returns it.
  GrPairedCamera? get paired => _paired;

  /// Whether [cancel] was called.
  bool get cancelled => _cancel.isCompleted;

  /// Completes when the setting went off by itself while the run was
  /// [GuardedPairingStage.ready], with the
  /// [GuardedPairingFailure.overrideEnded] that [pair] fails with from then
  /// on. Never completes otherwise.
  Future<GuardedPairingException> get expired => _expired.future;

  /// Turns the setting on and waits until Bluetooth is back and runs with
  /// it; the run is then [GuardedPairingStage.ready]. Restarts Bluetooth, so
  /// every link and scan ends. Throws [GuardedPairingException].
  Future<void> prepare() {
    if (_stage != null) throw StateError('prepare called twice');
    return _run(_prepare);
  }

  /// Pairs the camera, which has to show Execute Pairing now, and returns
  /// what to save. [onPairingStage] hears of the stages within
  /// [GuardedPairingStage.pairing]. No link is open afterwards. Throws
  /// [GuardedPairingException].
  Future<GrPairedCamera> pair({
    void Function(GrPairingStage stage)? onPairingStage,
  }) {
    if (_hold == null || _pairing != null) {
      throw StateError('pair needs a run that is ready, once');
    }
    return _run(() => _pair(onPairingStage));
  }

  /// Ends the run wherever it is and completes once the setting is off
  /// again, which the running [prepare] or [pair] fails with
  /// [GuardedPairingFailure.cancelled] for. The system's prompt can't be
  /// taken back: a cancel during [GuardedPairingStage.approval] waits for
  /// the user's answer. Throws when the setting could not be turned off.
  Future<void> cancel() async {
    if (!cancelled) {
      _camera.event('pair.guarded.cancel', {'stage': _stage?.name});
      _cancel.complete();
    }
    await _pairing?.cancel();
    await _dropProof();
    await _running;
    if (_hold == null || await _restore()) return;
    throw const GuardedPairingException(
      GuardedPairingFailure.cancelled,
      settingLeftOn: true,
    );
  }

  Future<T> _run<T>(Future<T> Function() steps) {
    final result = steps();
    _running = result.then((_) {}, onError: (_) {});
    return result;
  }

  Future<void> _prepare() async {
    _enter(GuardedPairingStage.approval);
    if (await _camera.bluetoothState() != BleAdapterState.poweredOn) {
      _fail(GuardedPairingFailure.bluetoothNotOn);
    }
    final hold = await _turnOn();
    unawaited(hold.ended.then((_) => _onHoldEnded()));
    final (:failure, :cause) = await _confirm(hold);
    if (failure != null) {
      _fail(failure, cause: cause, settingLeftOn: !await _restore());
    }
    _enter(GuardedPairingStage.ready);
    // It may have gone off while Bluetooth came back.
    if (_holdEnded) unawaited(_expire());
  }

  /// Notes that the setting is GR Photo's before it changes, so that a
  /// later launch can tell, then has it turned on.
  Future<PairingSettingHold> _turnOn() async {
    PairingSettingRecord? leftover;
    try {
      if (await _setting.isHeld()) _fail(GuardedPairingFailure.settingInUse);
      final value = await _setting.value();
      final note = PairingSettingRecord(previous: value);
      if (value == PairingSetting.on) {
        // Left on by an earlier run; without a note someone else turned it
        // on, and it stays on after this run.
        leftover = await _setting.record();
      } else {
        await _setting.setRecord(note);
      }
      final hold = _hold = await _setting.turnOn(leftover: leftover);
      // Another copy that started during the prompt has dropped the note:
      // the setting wasn't on yet.
      if (value != PairingSetting.on) await _setting.setRecord(note);
      return hold;
    } on PairingSettingException catch (e) {
      if (leftover == null) await _dropNote();
      _fail(
        switch (e.failure) {
          PairingSettingFailure.declined =>
            GuardedPairingFailure.approvalDeclined,
          PairingSettingFailure.inUse => GuardedPairingFailure.settingInUse,
          _ => GuardedPairingFailure.settingUnavailable,
        },
        cause: e,
        settingLeftOn: leftover != null,
      );
    }
  }

  /// Waits until Bluetooth is on and says that it runs with the setting;
  /// returns what went wrong instead.
  Future<({GuardedPairingFailure? failure, Object? cause})> _confirm(
    PairingSettingHold hold,
  ) async {
    const stopped = (failure: GuardedPairingFailure.cancelled, cause: null);
    if (cancelled) return stopped;
    _enter(GuardedPairingStage.turningOn);
    final restart = _BluetoothRestart(_camera);
    try {
      await Future.any([hold.inEffect, _cancel.future]);
      if (cancelled) return stopped;
      _enter(GuardedPairingStage.waitingForBluetooth);
      final back = await restart.isOver(unless: _cancel.future);
      if (cancelled) return stopped;
      return (
        failure: back ? null : GuardedPairingFailure.bluetoothNotOn,
        cause: null,
      );
    } on PairingSettingException catch (e) {
      return (
        failure: e.failure == PairingSettingFailure.inUse
            ? GuardedPairingFailure.settingInUse
            : GuardedPairingFailure.overrideNotInEffect,
        cause: e,
      );
    } finally {
      restart.stopWatching();
    }
  }

  Future<GrPairedCamera> _pair(
    void Function(GrPairingStage stage)? onPairingStage,
  ) async {
    if (_holdEnded || cancelled) {
      _fail(
        cancelled
            ? GuardedPairingFailure.cancelled
            : GuardedPairingFailure.overrideEnded,
        settingLeftOn: !await _restore(),
      );
    }
    _enter(GuardedPairingStage.pairing);
    final run = _pairing = PairingRun(
      _camera,
      target: target,
      clientName: clientName,
    );
    final GrPairedCamera paired;
    try {
      paired = _paired = await run.start(onStage: onPairingStage);
    } on Object catch (e) {
      final failure = cancelled
          ? GuardedPairingFailure.cancelled
          : _holdEnded
          ? GuardedPairingFailure.overrideEnded
          : GuardedPairingFailure.pairingFailed;
      _fail(failure, cause: e, settingLeftOn: !await _restore());
    }

    final restart = _BluetoothRestart(_camera);
    try {
      if (!await _restore()) {
        _fail(
          GuardedPairingFailure.restoreFailed,
          paired: paired,
          settingLeftOn: true,
        );
      }
      final back = await restart.isOver(unless: _cancel.future);
      if (cancelled) _fail(GuardedPairingFailure.cancelled, paired: paired);
      if (!back) {
        _fail(GuardedPairingFailure.bluetoothNotOn, paired: paired);
      }
    } finally {
      restart.stopWatching();
    }
    _enter(GuardedPairingStage.proving);
    final problem = await _prove(paired);
    if (problem != null) {
      _fail(
        cancelled
            ? GuardedPairingFailure.cancelled
            : GuardedPairingFailure.proofFailed,
        paired: paired,
        cause: problem,
      );
    }
    _enter(GuardedPairingStage.done);
    return paired;
  }

  /// Reconnects once and reads the serial number, which the camera gives
  /// only over a link encrypted with the keys of the pairing. Returns what
  /// went wrong, null when nothing did.
  Future<Object?> _prove(GrPairedCamera paired) async {
    try {
      final connection = _proof = await _camera.ble.connect(
        paired.deviceId,
        timeout: _proofTimeout,
      );
      if (cancelled) return 'cancelled while connecting';
      final client = GrBleClient(connection, trace: _camera.trace);
      await client.discover();
      final serial = (await client.read(GrBleCatalog.serialNumber)).value;
      return serial == paired.serialNumber ? null : 'serial number $serial';
    } on BleException catch (e) {
      return e;
    } finally {
      await _dropProof();
    }
  }

  /// Best effort: `LeftoverPairingSetting` drops the note of a setting that
  /// isn't on as well. It stays while another copy of the app holds the
  /// setting, whose note it is too.
  Future<void> _dropNote() async {
    try {
      if (!await _setting.isHeld()) await _setting.setRecord(null);
    } on PairingSettingException catch (e) {
      _camera.event('pair.guarded.noteKept', {'error': '$e'});
    }
  }

  Future<void> _dropProof() async {
    try {
      await _proof?.disconnect();
    } on BleException {
      // Already dropped.
    }
  }

  void _onHoldEnded() {
    _holdEnded = true;
    // A bond made now would be one without the setting.
    unawaited(_pairing?.cancel());
    if (_stage == GuardedPairingStage.ready) unawaited(_expire());
  }

  Future<void> _expire() async {
    final restored = await _restore();
    _expired.complete(
      GuardedPairingException(
        GuardedPairingFailure.overrideEnded,
        settingLeftOn: !restored,
      ),
    );
  }

  /// Turns the setting off, once however often it is called; false when
  /// that failed. The note that it is GR Photo's goes only with the
  /// setting itself.
  Future<bool> _restore() => _restoring ??= () async {
    _enter(GuardedPairingStage.restoring);
    try {
      await _hold!.release();
    } on PairingSettingException catch (e) {
      // Another copy of the app turns off what it turned on.
      return e.failure == PairingSettingFailure.inUse;
    }
    await _dropNote();
    return true;
  }();

  void _enter(GuardedPairingStage stage) {
    _stage = stage;
    _camera.event('pair.guarded.stage', {'stage': stage.name});
    _onStage?.call(stage);
  }

  Never _fail(
    GuardedPairingFailure failure, {
    bool settingLeftOn = false,
    GrPairedCamera? paired,
    Object? cause,
  }) {
    final exception = GuardedPairingException(
      failure,
      settingLeftOn: settingLeftOn,
      paired: paired,
      cause: cause,
    );
    _camera.event('pair.guarded.failed', {'error': '$exception'});
    throw exception;
  }
}

/// A setting an earlier run of the app turned on for pairing and that is
/// still on, because what should have turned it off was ended as well, or
/// the computer lost power (research/macos-desktop.md §3).
///
/// Only GR Photo's own is ever touched: one without a note that GR Photo
/// turned it on stays as it is. So does one that is held right now, by
/// another copy of the app or by what puts it back after a copy has gone.
final class LeftoverPairingSetting {
  /// Looks after the setting of `camera`'s computer. Does nothing where
  /// `GrCameraEnvironment.pairsWithSetting` is false.
  new(this._camera);

  final GrCameraEnvironment _camera;

  /// Whether there is one; for the launch of the app.
  Future<bool> exists() async {
    final found = await _find() != null;
    if (found) _camera.event('pair.guarded.leftover');
    return found;
  }

  /// Turns it off after the user's approval, which restarts Bluetooth.
  /// Asks nothing when there is none any more. Throws
  /// [GuardedPairingException]: `approvalDeclined`, `settingUnavailable` or
  /// `restoreFailed`, and it is then still there, or `settingInUse`.
  Future<void> remove() async {
    final leftover = await _find();
    if (leftover == null) return;
    final setting = _camera.pairingSetting!;
    try {
      await setting.putBack(leftover);
    } on PairingSettingException catch (e) {
      throw GuardedPairingException(
        switch (e.failure) {
          PairingSettingFailure.declined =>
            GuardedPairingFailure.approvalDeclined,
          PairingSettingFailure.unavailable =>
            GuardedPairingFailure.settingUnavailable,
          PairingSettingFailure.inUse => GuardedPairingFailure.settingInUse,
          PairingSettingFailure.notInEffect ||
          PairingSettingFailure.notRestored =>
            GuardedPairingFailure.restoreFailed,
        },
        settingLeftOn: e.failure != PairingSettingFailure.inUse,
        cause: e,
      );
    }
    await setting.setRecord(null);
  }

  /// The note of a setting that is still on. Drops a note without one: the
  /// setting was turned off after the app had gone, or never went on, and
  /// if it is on again one day that is not GR Photo's doing.
  Future<PairingSettingRecord?> _find() async {
    final setting = _camera.pairingSetting;
    final record = await setting?.record();
    if (setting == null || record == null || await setting.isHeld()) {
      return null;
    }
    if (await setting.value() == PairingSetting.on) return record;
    await setting.setRecord(null);
    return null;
  }
}

/// Watches Bluetooth through a restart. Made before the restart: the state
/// can read as on until the system has noticed it.
final class _BluetoothRestart {
  new(this._camera) {
    _poll = Timer.periodic(const Duration(milliseconds: 100), (_) async {
      _isOn = await _camera.ble.adapterState() == BleAdapterState.poweredOn;
      if (!_isOn) _wentOff = true;
    });
  }

  /// For the system to notice a restart that is over already \[design\].
  static const _unnoticed = Duration(seconds: 3);

  final GrCameraEnvironment _camera;
  late final Timer _poll;
  bool _isOn = true;
  bool _wentOff = false;

  /// Waits, once Bluetooth's service runs again, until Bluetooth is on
  /// after having been off; false when it isn't in time, or when [unless]
  /// completes first.
  Future<bool> isOver({required Future<void> unless}) async {
    var stopped = false;
    unawaited(unless.then((_) => stopped = true));
    final watch = clock.stopwatch()..start();
    while (!stopped && watch.elapsed < GuardedPairingRun.bluetoothTimeout) {
      if (_isOn && (_wentOff || watch.elapsed > _unnoticed)) return true;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return false;
  }

  void stopWatching() => _poll.cancel();
}
