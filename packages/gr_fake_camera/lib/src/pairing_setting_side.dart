part of 'fake_camera.dart';

/// What comes of the simulated Mac's administrator prompt.
enum FakePairingSettingOutcome {
  /// The user approves, and everything works.
  allow,

  /// The user cancels the prompt.
  decline,

  /// Another copy of the app holds the setting. One that asks all the same
  /// is approved and then turned away.
  inUse,

  /// The user approves, but Bluetooth doesn't say that it runs with the
  /// setting.
  notInEffect,

  /// The user approves, but Bluetooth is off after its restart, until the
  /// setting is put back.
  bluetoothStaysOff,

  /// The user approves, but the setting can't be put back.
  notRestored,
}

/// The simulated Mac's setting. What it holds outlives the app, so it is
/// part of the camera's state, as the bond is.
final class _FakePairingSetting implements PairingSetting {
  new(this._camera);

  final FakeGrCamera _camera;

  @override
  Future<int?> value() async => _camera.pairingSettingValue;

  @override
  Future<bool> isHeld() async =>
      _camera.holdsPairingSetting ||
      _camera.pairingSettingOutcome == FakePairingSettingOutcome.inUse;

  @override
  Future<PairingSettingRecord?> record() async => _camera.pairingSettingRecord;

  @override
  Future<void> setRecord(PairingSettingRecord? record) async =>
      _camera.pairingSettingRecord = record;

  @override
  Future<PairingSettingHold> turnOn({PairingSettingRecord? leftover}) async {
    await _approve();
    if (await isHeld()) {
      return const _RefusedSettingHold();
    }
    final value = _camera.pairingSettingValue;
    final hold = _camera._settingHold = _FakeSettingHold(
      _camera,
      previous: value == PairingSetting.on && leftover != null
          ? leftover.previous
          : value,
    );
    _camera.pairingSettingValue = PairingSetting.on;
    final outcome = _camera.pairingSettingOutcome;
    _camera._restartBluetooth(
      comeBack: outcome != FakePairingSettingOutcome.bluetoothStaysOff,
      onRunning: () {
        if (outcome != FakePairingSettingOutcome.notInEffect) {
          return hold._takesEffect();
        }
        hold
          .._fails('no word of the setting')
          .._end(restores: true);
      },
    );
    return hold;
  }

  @override
  Future<void> putBack(PairingSettingRecord leftover) async {
    await _approve();
    if (await isHeld()) throw _inUse;
    if (!_camera._putSettingBack(leftover.previous)) throw _notRestored;
  }

  Future<void> _approve() async {
    await Future<void>.delayed(_camera.config.approvalDelay);
    if (_camera.pairingSettingOutcome == FakePairingSettingOutcome.decline) {
      throw const PairingSettingException(
        PairingSettingFailure.declined,
        'the administrator prompt was cancelled',
      );
    }
  }
}

const _inUse = PairingSettingException(
  PairingSettingFailure.inUse,
  'the setting is held already',
);

const _notRestored = PairingSettingException(
  PairingSettingFailure.notRestored,
  'the setting is still on',
);

/// A root process that found the setting held by another one.
final class _RefusedSettingHold implements PairingSettingHold {
  const new();

  @override
  Future<void> get inEffect async => throw _inUse;

  @override
  Future<void> get ended async {}

  @override
  Future<void> release() async => throw _inUse;
}

/// The root process of a Mac that holds the setting on.
final class _FakeSettingHold implements PairingSettingHold {
  new(this._camera, {required this.previous}) {
    _inEffect.future.ignore();
  }

  final FakeGrCamera _camera;

  /// The value to put back.
  final int? previous;

  final Completer<void> _inEffect = Completer();
  final Completer<void> _ended = Completer();
  bool _restored = false;

  @override
  Future<void> get inEffect => _inEffect.future;

  @override
  Future<void> get ended => _ended.future;

  @override
  Future<void> release() async {
    await Future<void>.delayed(_camera.config.bleLatency);
    _end(restores: true);
    if (!_restored) throw _notRestored;
  }

  void _takesEffect() {
    if (!_inEffect.isCompleted) _inEffect.complete();
  }

  void _fails(String why) {
    if (_inEffect.isCompleted) return;
    _inEffect.completeError(
      PairingSettingException(PairingSettingFailure.notInEffect, why),
    );
  }

  /// Ends the process; one that was killed [restores] nothing.
  void _end({required bool restores}) {
    if (_ended.isCompleted) return;
    _camera._settingHold = null;
    _restored = restores && _camera._putSettingBack(previous);
    _fails('the root process ended');
    _ended.complete();
  }
}

extension on FakeGrCamera {
  /// False when it can't be put back.
  bool _putSettingBack(int? previous) {
    if (pairingSettingOutcome == FakePairingSettingOutcome.notRestored) {
      return false;
    }
    if (pairingSettingValue == PairingSetting.on) {
      pairingSettingValue = previous;
    }
    _restartBluetooth();
    return true;
  }

  /// Drops every link and has Bluetooth back on after
  /// [FakeCameraConfig.bluetoothRestart], or off when it doesn't
  /// [comeBack]; then calls [onRunning]. A later restart replaces this one.
  void _restartBluetooth({bool comeBack = true, void Function()? onRunning}) {
    adapterState = BleAdapterState.resetting;
    dropBluetooth();
    _cancel(_bluetoothRestart);
    _bluetoothRestart = _after(config.bluetoothRestart, () {
      adapterState = comeBack
          ? BleAdapterState.poweredOn
          : BleAdapterState.poweredOff;
      onRunning?.call();
    });
  }
}
