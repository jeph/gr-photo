import 'package:gr_camera/src/platform/wifi_control.dart';
import 'package:gr_protocol/gr_protocol.dart';

/// A [BleTransport] for direct-HTTP testing environments (such as a GR II
/// emulator reachable over loopback/LAN) where no Bluetooth radio is used.
final class InertBleTransport implements BleTransport {
  /// A transport that reports Bluetooth off and never connects.
  const new();

  @override
  Future<BleAdapterState> adapterState() async => BleAdapterState.poweredOff;

  @override
  Stream<BleAdvertisement> scan({
    List<String> serviceUuids = const [],
    BleScanRate? rate,
  }) => const Stream.empty();

  @override
  Future<BleConnection> connect(
    String deviceId, {
    Duration timeout = const Duration(seconds: 35),
  }) => throw const BleException(
    BleErrorCode.poweredOff,
    'Bluetooth is not available in direct-HTTP mode',
  );

  @override
  Future<void> close() async {}
}

/// A [WifiNetworkControl] for direct-HTTP testing environments (such as a
/// standalone local HTTP emulator reachable over `10.0.2.2` or `127.0.0.1`
/// without a Wi-Fi radio): validates non-empty credentials and reports joined
/// immediately.
final class DirectHttpWifiControl implements WifiNetworkControl {
  /// Creates a direct-HTTP Wi-Fi control.
  new();

  String? _ssid;

  @override
  Future<void> join({
    required String ssid,
    required String passphrase,
    required WifiSecurity security,
    required Duration timeout,
    bool approved = false,
  }) async {
    if (ssid.trim().isEmpty || passphrase.isEmpty) {
      throw const WifiJoinException('invalid', 'SSID and password required');
    }
    _ssid = ssid;
  }

  @override
  Future<String?> currentSsid() async => _ssid;

  @override
  Future<void> leave() async {
    _ssid = null;
  }

  @override
  Stream<void> get lost => const Stream.empty();
}

/// The [PhoneLocation] of an environment built without one: the app may
/// never locate the phone, no position ever comes and no run can be held.
final class InertPhoneLocation implements PhoneLocation {
  /// A location service that never locates the phone.
  const new();

  @override
  Future<LocationAccess> access() async => LocationAccess.none;

  @override
  Stream<LocationAccess> get accessChanges => const Stream.empty();

  @override
  Future<LocationAccess> requestWhileInUse() async => LocationAccess.none;

  @override
  Future<LocationAccess> requestAlways() async => LocationAccess.none;

  @override
  Future<String?> alwaysSettingsChoice() async => null;

  @override
  Future<void> openSettings(LocationSettingsPage page) async {}

  @override
  Stream<LocationFix> get updates => const Stream.empty();

  @override
  Future<LocationFix?> current({required Duration timeout}) async => null;

  @override
  Future<void> holdRun(LocationRunNotice notice, {required bool awake}) async {
    throw const LocationRunException(LocationRunRefusal.unsupported);
  }

  @override
  Future<void> releaseRun() async {}

  @override
  Stream<void> get runStops => const Stream.empty();

  @override
  Future<String?> takeRunStop() async => null;

  @override
  Stream<void> get runStopPending => const Stream.empty();

  @override
  Future<bool> backgroundUnrestricted() async => true;

  @override
  Future<bool> requestBackgroundUnrestricted() async => true;

  @override
  Future<void> setHistory({required bool enabled}) async {}

  @override
  Future<List<LocationFix>> takeHistory() async => const [];

  @override
  Stream<void> get historyPending => const Stream.empty();
}
