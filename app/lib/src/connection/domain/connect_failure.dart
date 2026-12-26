import 'package:flutter/foundation.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';

enum ConnectFailureKind {
  bluetoothOff,
  bluetoothDenied,

  /// The camera did not answer over Bluetooth (out of range, battery empty,
  /// Bluetooth off in the camera's Action Mode).
  unreachable,

  /// The camera refused this phone's bond; only pairing again recovers.
  needsPairing,

  /// The camera's Wi-Fi could not be joined or verified, or it was lost.
  wifi,

  /// The user chose not to join the camera's Wi-Fi (GR Photo's explanation or
  /// the OS prompt). Only the user asking again continues.
  wifiDeclined,

  /// The phone joined the camera's Wi-Fi, but Android would not let GR Photo
  /// use it while a VPN carried GR Photo's traffic: a VPN may be blocking it.
  /// Retried like [wifi].
  wifiVpn,

  /// The camera turned off while its Wi-Fi was in use (its power button,
  /// or the camera itself), so the Wi-Fi went with it. It is left off:
  /// only the user asking turns it on and joins again.
  cameraOff,
}

/// The link a [ConnectFailure] lost after it had been up.
enum ConnectLoss {
  /// Bluetooth went and the session's reconnect gave up.
  bluetooth,

  /// Neither the camera's Wi-Fi nor Bluetooth came back: the camera was
  /// switched off with its Bluetooth, or is out of range.
  camera,

  /// The camera's Wi-Fi went and could not be got back; Bluetooth stays.
  wifi,
}

/// Why connecting failed, as data: the view words it (AGENTS.md, "Text the
/// user sees").
@immutable
final class ConnectFailure {
  const new(this.kind, {this.step, this.cause, this.loss});

  final ConnectFailureKind kind;

  /// The link that failed.
  final ConnectStep? step;

  /// The error that ended the attempt.
  final Object? cause;

  /// The link that had been up and was lost (mock `b-home-lost`); null for
  /// an attempt that never got through.
  final ConnectLoss? loss;

  /// The link had been up and was lost, rather than an attempt that never
  /// got through.
  bool get lost => loss != null;

  /// What [cause] says, untranslated technical detail: the step the
  /// session reports as failed, or the error's own text.
  String? get detail => switch (cause) {
    null => null,
    GrSessionException(:final message) => message,
    final error => '$error',
  };

  @override
  String toString() =>
      'ConnectFailure(${kind.name}, step: ${step?.name}, '
      'loss: ${loss?.name}): $cause';
}
