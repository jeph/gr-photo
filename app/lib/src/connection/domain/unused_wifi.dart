import 'package:flutter/foundation.dart';

/// Why the app left the camera's Wi-Fi by itself
/// (`ConnectionController.leaveUnusedWifi`, from `IdleDisconnect`).
@immutable
sealed class UnusedWifi {
  const new();
}

/// The app was not used for [after].
@immutable
final class UnusedFor extends UnusedWifi {
  const new(this.after);

  final Duration after;

  @override
  bool operator ==(Object other) => other is UnusedFor && other.after == after;

  @override
  int get hashCode => after.hashCode;
}

/// The app went off screen on a phone where the camera network outlives
/// the app (`GrCameraEnvironment.wifiOutlivesApp`, iOS).
@immutable
final class UnusedInBackground extends UnusedWifi {
  const new();

  @override
  bool operator ==(Object other) => other is UnusedInBackground;

  @override
  int get hashCode => (UnusedInBackground).hashCode;
}
