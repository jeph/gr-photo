import 'package:meta/meta.dart';

/// Security requested when joining the camera access point; chosen from the
/// camera's BLE `security` characteristic where present.
enum WifiSecurity {
  /// WPA2-Personal (wire value 0).
  wpa2,

  /// WPA3-Personal (wire value 1).
  wpa3,

  /// WPA2/WPA3 transition mode (wire value 2).
  transition,
}

/// Thrown by [WifiNetworkControl.join] when the user declined joining the
/// camera network (an app or OS prompt). Sessions never retry it: asking
/// again is the user's call.
final class WifiJoinDeclined implements Exception {
  /// Declined join, with a human-readable [message].
  const new([this.message = 'joining the camera Wi-Fi was declined']);

  /// Why the join was declined.
  final String message;

  @override
  String toString() => 'WifiJoinDeclined: $message';
}

/// Thrown by [WifiNetworkControl.join] when the phone joined the camera
/// network but the OS would not route the app's traffic over it while a VPN
/// carries that traffic. A VPN that apps cannot bypass blocks every other
/// network, but this is only a suspicion \[inferred\]: apps cannot ask
/// whether a VPN is bypassable, and a network that dropped just before the
/// routing step fails the same way. Sessions retry it like any failed join.
final class WifiJoinVpnSuspected implements Exception {
  /// Suspected VPN interference, with the platform's [message].
  const new(this.message);

  /// What the platform said, for the log.
  final String message;

  @override
  String toString() => 'WifiJoinVpnSuspected: $message';
}

/// Why there is no joining the camera's Wi-Fi until the user changes something:
/// on this device, thrown by [WifiNetworkControl.join], or at the camera, told
/// by a session.
enum WifiUnavailable implements Exception {
  /// This device's Wi-Fi is turned off.
  off,

  /// This device has no Wi-Fi hardware.
  missing,

  /// The camera answers over Bluetooth but does not turn its Wi-Fi on, and
  /// doesn't say why
  /// (research/protocol/connection-lifecycle.md, "When the camera refuses").
  refused,

  /// As [refused], by a camera in movie mode.
  movieMode;

  /// Set for [off] and [missing], which trying again never changes by itself.
  bool get onThisDevice => this == off || this == missing;

  @override
  String toString() => switch (this) {
    off => 'WifiUnavailable: Wi-Fi is turned off',
    missing => 'WifiUnavailable: there is no Wi-Fi hardware',
    refused => 'WifiUnavailable: the camera refuses to turn its Wi-Fi on',
    movieMode => 'WifiUnavailable: the camera is in movie mode',
  };
}

/// How a computer is connected apart from its Wi-Fi, which joins the
/// camera's network and leaves its own for it.
@immutable
final class ComputerNetwork {
  /// The state of the computer's other connections.
  const new({
    required this.staysOnline,
    this.addressConflict = false,
    this.stillOnCamera = false,
  });

  /// Another connection, such as Ethernet, has a route out of its own
  /// network, which stays while the computer uses the camera's Wi-Fi. Whether
  /// the internet is at its end is not known: a router that is offline itself
  /// counts too.
  final bool staysOnline;

  /// Another connection has an address in the camera's own network
  /// (`192.168.0.x`), so requests for the camera can go to that network
  /// instead (research/macos-desktop.md §5).
  final bool addressConflict;

  /// The computer is still on the Wi-Fi of a camera GR Photo has left, or
  /// that an earlier run of it never left, and so off its own network.
  /// Bluetooth was gone, so the camera's Wi-Fi could not be turned off. It
  /// ends when the app connects to that camera and leaves its Wi-Fi again,
  /// or when the user picks another network or turns the camera off.
  final bool stillOnCamera;

  @override
  bool operator ==(Object other) =>
      other is ComputerNetwork &&
      other.staysOnline == staysOnline &&
      other.addressConflict == addressConflict &&
      other.stillOnCamera == stillOnCamera;

  @override
  int get hashCode => Object.hash(staysOnline, addressConflict, stillOnCamera);

  @override
  String toString() =>
      'ComputerNetwork(staysOnline: $staysOnline, '
      'addressConflict: $addressConflict, stillOnCamera: $stillOnCamera)';
}

/// Platform control of the phone/computer Wi-Fi link to the camera AP,
/// implemented outside this package.
abstract interface class WifiNetworkControl {
  /// Joins the camera network within [timeout].
  ///
  /// [approved]: the user already approved this network for the app (the
  /// app knows; the session does not), so the platform may look for it
  /// harder without asking again. Android then repeats its request while
  /// the network has not been found (see `WifiChannel` in `gr_camera`).
  Future<void> join({
    required String ssid,
    required String passphrase,
    required WifiSecurity security,
    required Duration timeout,
    bool approved = false,
  });

  /// SSID of the current association, or null when unknown or not associated.
  Future<String?> currentSsid();

  /// Leaves the camera network.
  Future<void> leave();

  /// Emits when the OS reports that the joined camera network is gone.
  /// Platforms without that signal never emit; the session's liveness
  /// polling still notices the loss there, only later.
  Stream<void> get lost;
}
