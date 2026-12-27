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

  /// The user declined GR Photo's explanation or question
  /// (`ConnectionController.offlineQuestion`), or the OS prompt. Only the
  /// user asking again continues.
  wifiDeclined,

  /// The phone joined the camera's Wi-Fi, but Android would not let GR Photo
  /// use it while a VPN carried GR Photo's traffic: a VPN may be blocking it.
  /// Retried like [wifi].
  wifiVpn,

  /// Like [wifi], while another connection of this computer uses the camera's
  /// addresses (`ComputerNetwork.addressConflict`), which can be why.
  wifiAddressConflict,

  /// This device's Wi-Fi is off. Trying again changes nothing until the user
  /// turns it on.
  wifiOff,

  /// The camera answers over Bluetooth but does not turn its Wi-Fi on, and
  /// doesn't say why.
  wifiRefused,

  /// Like [wifiRefused], because the camera is in movie mode.
  wifiMovieMode,

  /// This computer has no Wi-Fi the camera's network could be joined with.
  wifiMissing,

  /// The camera turned off while its Wi-Fi was in use. It is left off: only
  /// the user asking turns it on and joins again.
  cameraOff;

  /// The camera's Wi-Fi could not be joined or kept for a reason that can be
  /// gone on the next try.
  bool get passingWifi =>
      this == wifi || this == wifiVpn || this == wifiAddressConflict;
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

@immutable
final class ConnectFailure {
  const new(this.kind, {this.step, this.cause, this.loss});

  final ConnectFailureKind kind;

  final ConnectStep? step;

  final Object? cause;

  /// Null for an attempt that never got through.
  final ConnectLoss? loss;

  bool get lost => loss != null;

  /// Untranslated technical detail: the step the session reports as failed,
  /// or the text of [cause].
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
