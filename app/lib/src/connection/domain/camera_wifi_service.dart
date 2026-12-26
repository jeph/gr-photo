import 'package:flutter/foundation.dart';

/// Keeps GR Photo running while the phone is on a camera's Wi-Fi, where
/// the platform would otherwise freeze an app that is not in front and with
/// it the auto-disconnect timer (`IdleDisconnect`): Android runs a
/// foreground service, whose notification shows the Wi-Fi with a
/// Disconnect button while there are no downloads (`BackgroundDownloads`
/// shares it). iOS, where the camera network outlives the app, has its own
/// rule (`GrCameraEnvironment.wifiOutlivesApp`) and nothing here.
/// `research/protocol/connection-lifecycle.md` §9.
abstract interface class CameraWifiService {
  /// Holds the service, showing [notice]; again to change what it shows.
  /// Android starts it only for an app in front.
  Future<void> hold(CameraWifiNotice notice);

  /// Keeps the phone awake for [duration] from now, so the auto-disconnect
  /// runs with the screen off; [Duration.zero] for not at all.
  Future<void> keepAwake(Duration duration);

  /// Lets the service go: the phone left the camera's Wi-Fi.
  Future<void> release();

  /// The user pressed Disconnect outside the app.
  Stream<void> get disconnects;
}

/// The camera's Wi-Fi as the platform shows it while GR Photo holds
/// [CameraWifiService]. The texts are in the app's language.
@immutable
final class CameraWifiNotice {
  const new({
    required this.title,
    required this.text,
    required this.cameraName,
    required this.disconnectLabel,
    required this.channelName,
  });

  /// `Connected to the camera's Wi-Fi`.
  final String title;

  /// When auto-disconnect leaves the Wi-Fi; empty when it never does.
  final String text;

  /// The camera, as the user named it.
  final String cameraName;

  /// The button that leaves the Wi-Fi.
  final String disconnectLabel;

  /// What Android's notification settings call these notifications.
  final String channelName;

  @override
  bool operator ==(Object other) =>
      other is CameraWifiNotice &&
      other.title == title &&
      other.text == text &&
      other.cameraName == cameraName &&
      other.disconnectLabel == disconnectLabel &&
      other.channelName == channelName;

  @override
  int get hashCode =>
      Object.hash(title, text, cameraName, disconnectLabel, channelName);
}

/// Words the notice in the app's language as it is at the call: while the
/// phone joins the camera's Wi-Fi, or once it is [connected]. [countdown]
/// is the time without use after which auto-disconnect leaves the Wi-Fi;
/// null for none.
typedef CameraWifiNoticeText = CameraWifiNotice Function({
  required bool connected,
  required Duration? countdown,
  required String cameraName,
});
