import 'package:flutter/foundation.dart';
import 'package:gr_camera/gr_camera.dart';

enum LeftoverSettingState { on, turningOff, off }

/// Turns off the Bluetooth setting for pairing that is still on after a
/// pairing ([LeftoverPairingSetting]).
final class LeftoverSettingController extends ChangeNotifier {
  new(GrCameraEnvironment environment)
    : _leftover = LeftoverPairingSetting(environment);

  final LeftoverPairingSetting _leftover;

  LeftoverSettingState _state = LeftoverSettingState.on;
  GuardedPairingFailure? _failure;
  bool _disposed = false;

  LeftoverSettingState get state => _state;

  /// What went wrong last while the setting is still on.
  GuardedPairingFailure? get failure => _failure;

  /// Asks the user for approval.
  Future<void> turnOff() async {
    if (_state != LeftoverSettingState.on) return;
    _state = LeftoverSettingState.turningOff;
    _failure = null;
    notifyListeners();
    try {
      await _leftover.remove();
      _state = LeftoverSettingState.off;
    } on GuardedPairingException catch (e) {
      _state = LeftoverSettingState.on;
      _failure = e.failure;
    }
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
