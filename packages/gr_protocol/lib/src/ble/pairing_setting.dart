import 'package:meta/meta.dart';

/// Why a [PairingSetting] could not be turned on or put back.
enum PairingSettingFailure {
  /// The user did not approve it.
  declined,

  /// The system offers no way to ask for the approval, or starting what
  /// changes the setting failed.
  unavailable,

  /// Another copy of the app holds the setting. Nothing was changed.
  inUse,

  /// The setting was changed, but Bluetooth never said that it runs with
  /// it, or it did not start again. It has been put back, unless
  /// [PairingSettingHold.release] says otherwise.
  notInEffect,

  /// The setting could not be put back, or nothing says that it was.
  notRestored,
}

/// A [PairingSetting] could not be turned on or put back.
final class PairingSettingException implements Exception {
  /// A failure with the platform's [message].
  const new(this.failure, this.message);

  /// Which step failed.
  final PairingSettingFailure failure;

  /// What the platform said, for the log.
  final String message;

  @override
  String toString() => 'PairingSettingException(${failure.name}): $message';
}

/// GR Photo's note that it turned the [PairingSetting] on, kept across
/// launches in case nothing could put it back.
@immutable
final class PairingSettingRecord {
  /// A note that the setting was [previous] before.
  const new({required this.previous});

  /// The setting's value before GR Photo changed it; null when it had none.
  final int? previous;

  @override
  bool operator ==(Object other) =>
      other is PairingSettingRecord && other.previous == previous;

  @override
  int get hashCode => previous.hashCode;

  @override
  String toString() => 'PairingSettingRecord(previous: $previous)';
}

/// The setting of this computer's Bluetooth that has to be on while it
/// pairs with a camera, and only then: macOS's `OverrideInitiatorKeys`,
/// without which a Mac that has paired can never reconnect
/// (research/macos-desktop.md §1). Implemented outside this package.
abstract interface class PairingSetting {
  /// The setting's value while it is on.
  static const on = 1;

  /// The setting's value now, null without one. Asks for no approval.
  Future<int?> value();

  /// Whether the setting is held on, or just being changed, by this or
  /// another copy of the app, also for a copy that has gone while the setting
  /// is put back. Asks for no approval.
  Future<bool> isHeld();

  /// The note [setRecord] left, in this run of the app or an earlier one.
  /// All copies of the app share it.
  Future<PairingSettingRecord?> record();

  /// Keeps [record] until the next call; null removes the note.
  Future<void> setRecord(PairingSettingRecord? record);

  /// Asks the user to approve and starts turning the setting on, which
  /// restarts Bluetooth; completes when they have approved. The setting is
  /// put back by [PairingSettingHold.release], and without it when the app
  /// ends, however that happens, and after a time limit.
  ///
  /// With [leftover] the setting is still on from an earlier run and is put
  /// back to what it was before that one.
  Future<PairingSettingHold> turnOn({PairingSettingRecord? leftover});

  /// Asks the user to approve and puts back a setting that is still on
  /// from an earlier run, which restarts Bluetooth.
  Future<void> putBack(PairingSettingRecord leftover);
}

/// The setting while it is on for one pairing ([PairingSetting.turnOn]).
abstract interface class PairingSettingHold {
  /// Completes once Bluetooth has started again and says that it runs with
  /// the setting. Fails with [PairingSettingFailure.notInEffect] or
  /// [PairingSettingFailure.inUse].
  Future<void> get inEffect;

  /// Completes, without an error, when nothing holds the setting on any
  /// more: it was put back, or what would have done that is gone.
  Future<void> get ended;

  /// Puts the setting back, which restarts Bluetooth; completes once that
  /// is done, at once when it was before. Fails with
  /// [PairingSettingFailure.notRestored], or [PairingSettingFailure.inUse]
  /// when it was never this hold's.
  Future<void> release();
}
