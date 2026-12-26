import 'package:flutter/foundation.dart';

/// A join waiting for the user to agree to the camera network; answered
/// with `ConnectionController.answerWifiConsent`.
@immutable
final class WifiConsentRequest {
  const new({required this.ssid, required this.cameraName, this.again = false});

  final String ssid;
  final String cameraName;

  /// Android showed its network list during a join of a camera network it
  /// had approved before, and the join failed: the question explains why
  /// the list came back and offers to try again.
  final bool again;
}
