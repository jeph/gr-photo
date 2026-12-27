import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:gr_camera/src/platform/background_time.dart';
import 'package:gr_camera/src/platform/ble_transport.dart';
import 'package:gr_camera/src/platform/inert.dart';
import 'package:gr_camera/src/platform/mac_wifi_control.dart';
import 'package:gr_camera/src/platform/pairing_setting.dart';
import 'package:gr_camera/src/platform/permissions.dart';
import 'package:gr_camera/src/platform/phone_location.dart';
import 'package:gr_camera/src/platform/tracer.dart';
import 'package:gr_camera/src/platform/tracing_pairing_setting.dart';
import 'package:gr_camera/src/platform/tracing_phone_location.dart';
import 'package:gr_camera/src/platform/tracing_wifi_control.dart';
import 'package:gr_camera/src/platform/wifi_control.dart';
import 'package:gr_protocol/gr_protocol.dart';

/// Everything the camera layer needs from the phone, built once at start-up.
/// The real device uses [GrCameraEnvironment.device]; the demo and tests
/// build one from a simulated camera's transport, Wi-Fi control and HTTP
/// client.
final class GrCameraEnvironment {
  /// [ble], [wifi], [location] and [pairingSetting] are wrapped so that
  /// every exchange reaches [trace]. Without [location] the app may never
  /// locate the phone, and without [pairingSetting] cameras are paired as
  /// this computer's Bluetooth is ([pairsWithSetting]).
  /// [httpFactory] overrides the HTTP client a session builds.
  /// [ensureBluetoothPermission] asks for the Bluetooth permission where the
  /// OS requires one; without it permission is assumed. `beginBackgroundTime`
  /// backs [backgroundTime] and `forgetLeftoverWifi` backs
  /// [forgetLeftoverWifi]; without them the time is unlimited and nothing is
  /// removed. `computerNetworkChanges` feeds [computerNetwork].
  new({
    required BleTransport ble,
    required WifiNetworkControl wifi,
    required this.trace,
    PhoneLocation? location,
    PairingSetting? pairingSetting,
    this.cameraHost = grCameraHost,
    this._httpFactory,
    this.sessionOptions = const GrSessionOptions(),
    this.wifiApprovalShown = const Stream.empty(),
    this._ensureBluetoothPermission,
    this._setNativeLogging,
    this._setWifiApprovalHint,
    this.wifiOutlivesApp = false,
    this._beginBackgroundTime,
    this._forgetLeftoverWifi,
    Stream<ComputerNetwork> computerNetworkChanges = const Stream.empty(),
  }) : _ble = TracingBleTransport(ble, trace),
       _wifi = TracingWifiControl(wifi, trace),
       location = TracingPhoneLocation(
         location ?? const InertPhoneLocation(),
         trace,
       ),
       _pairingSetting = pairingSetting == null
           ? null
           : TracingPairingSetting(pairingSetting, trace),
       _nativeLocation = location is PlatformPhoneLocation ? location : null {
    // For as long as the environment, which lives as long as the app.
    computerNetworkChanges.listen((network) {
      if (network == _computerNetwork.value) return;
      WifiTracer(trace).inbound('computerNetwork', {
        'staysOnline': network.staysOnline,
        'addressConflict': network.addressConflict,
        'stillOnCamera': network.stillOnCamera,
      });
      _computerNetwork.value = network;
    });
  }

  /// The real device, through `universal_ble` and this package's native
  /// code.
  factory device({required TraceSink trace}) {
    final wifi = PlatformWifiControl(trace: trace);
    final mac = Platform.isMacOS ? MacWifiControl(trace: trace) : null;
    return GrCameraEnvironment(
      ble: UniversalBleTransport(trace: trace),
      wifi: mac ?? wifi,
      trace: trace,
      sessionOptions: mac == null
          ? const GrSessionOptions()
          : const GrSessionOptions(
              accessPointDelay: Duration(seconds: 5),
              wlanOffAfterFailedStart: true,
            ),
      httpFactory: mac == null
          ? null
          : (host, trace) => GrHttpClient(
              host,
              trace: trace,
              sourceAddress: () => mac.cameraAddress,
            ),
      computerNetworkChanges: mac?.computerNetwork ?? const Stream.empty(),
      location: PlatformPhoneLocation(trace: trace),
      pairingSetting: Platform.isMacOS
          ? PlatformPairingSetting(trace: trace)
          : null,
      wifiApprovalShown: wifi.approvalShown,
      ensureBluetoothPermission: ensureBluetoothPermission,
      setNativeLogging: wifi.setLogging,
      setWifiApprovalHint: (hint) => wifi.approvalHint = hint,
      wifiOutlivesApp: Platform.isIOS,
      beginBackgroundTime: wifi.beginBackgroundTime,
      forgetLeftoverWifi: switch (mac) {
        final mac? => mac.forgetLeftovers,
        null when Platform.isIOS => wifi.forgetLeftovers,
        null => null,
      },
    );
  }

  /// A camera served over HTTP at [uri], without Wi-Fi joining or Bluetooth,
  /// for testing Wi-Fi-only cameras against a local emulator.
  factory directHttp({
    required Uri uri,
    required TraceSink trace,
    PhoneLocation? location,
    GrSessionOptions sessionOptions = const GrSessionOptions(),
  }) => GrCameraEnvironment(
    ble: const InertBleTransport(),
    wifi: DirectHttpWifiControl(),
    trace: trace,
    location: location ?? PlatformPhoneLocation(trace: trace),
    cameraHost: uri.host,
    sessionOptions: sessionOptions,
    httpFactory: (host, t) => GrHttpClient(
      uri.host,
      port: uri.hasPort ? uri.port : grCameraHttpPort,
      trace: t,
    ),
  );

  /// Receives every exchange with a camera and with the phone's Bluetooth,
  /// Wi-Fi and location service on its behalf.
  final TraceSink trace;

  /// The phone's location service, for live geotagging and the location
  /// history; every call and every position taken for a camera is traced.
  final PhoneLocation location;

  /// Address of the camera's HTTP API; [grCameraHost] for a real camera.
  final String cameraHost;

  /// Timing and retry settings for camera sessions this environment opens.
  final GrSessionOptions sessionOptions;

  /// Emits when the OS's own network screen covers the app while a join is
  /// in progress (Android's approval list), which can also happen for a
  /// camera approved before (see `WifiConsent`).
  final Stream<void> wifiApprovalShown;

  /// How this computer is connected apart from the camera's Wi-Fi, and so
  /// whether it can stay online while it uses it. Changes as cables come and
  /// go. Null where the platform doesn't tell (phones), and on a Mac for a
  /// moment after the start.
  ValueListenable<ComputerNetwork?> get computerNetwork => _computerNetwork;

  /// A camera network joined for the app stays joined when the OS suspends
  /// or ends the app, and a suspended app runs no code to leave it: iOS,
  /// whose `NEHotspotConfiguration` belongs to the system. The app then
  /// leaves the camera's Wi-Fi when it goes off screen, in time it asks for
  /// with [backgroundTime].
  /// Android's join is a request of the app's process, which ends with it,
  /// and Android does not suspend an app that leaves the screen within
  /// seconds, so there the Wi-Fi is left for lack of use only. A Mac's join
  /// outlives the app as well, but macOS suspends no app, so off screen the
  /// Mac is like Android and the app leaves the Wi-Fi before it quits.
  /// (research/protocol/connection-lifecycle.md §9, "What GR Photo does")
  final bool wifiOutlivesApp;

  /// This computer can only pair with a camera while a setting of its
  /// Bluetooth is on: a Mac. Cameras are then paired with a
  /// `GuardedPairingRun`, and `LeftoverPairingSetting` looks at launch for a
  /// setting an earlier run could not turn off. False on a phone, where a
  /// `PairingRun` is all it takes.
  bool get pairsWithSetting => _pairingSetting != null;

  final _computerNetwork = ValueNotifier<ComputerNetwork?>(null);
  final BleTransport _ble;
  final WifiNetworkControl _wifi;
  final PairingSetting? _pairingSetting;

  /// Set when the location service is this package's native one, whose
  /// logging [setNativeLogging] switches.
  final PlatformPhoneLocation? _nativeLocation;
  final GrHttpClient Function(String host, TraceSink? trace)? _httpFactory;
  final Future<bool> Function()? _ensureBluetoothPermission;
  final Future<void> Function({required bool enabled})? _setNativeLogging;
  final void Function(String Function(String ssid) hint)? _setWifiApprovalHint;
  final Future<BackgroundTime> Function()? _beginBackgroundTime;
  final Future<List<String>> Function()? _forgetLeftoverWifi;

  /// Asks the OS for time to finish leaving a camera after the app went
  /// off screen; [why] goes to the trace. Unlimited where the platform has
  /// no such limit.
  Future<BackgroundTime> backgroundTime(String why) async {
    final begin = _beginBackgroundTime;
    if (begin == null) return BackgroundTime.unlimited();
    _wifiEvent(TraceDirection.outbound, 'backgroundTime', {'why': why});
    final granted = await begin();
    _wifiEvent(TraceDirection.inbound, 'backgroundTime.done', {
      'why': why,
      'remainingMs': granted.remaining?.inMilliseconds,
    });
    return BackgroundTime(
      remaining: granted.remaining,
      end: () async {
        _wifiEvent(TraceDirection.outbound, 'backgroundTime.end', {'why': why});
        await granted.end();
      },
    );
  }

  /// Where a camera network outlives the app (iOS and macOS), removes the
  /// ones an earlier run left joined, because it ended before it could
  /// leave. Call once at start-up, before any session joins.
  Future<void> forgetLeftoverWifi() async {
    final forget = _forgetLeftoverWifi;
    if (forget == null) return;
    _wifiEvent(TraceDirection.outbound, 'forgetLeftovers');
    final ssids = await forget();
    _wifiEvent(TraceDirection.inbound, 'forgetLeftovers.done', {
      'ssids': ssids,
    });
  }

  /// Turns logging in the native Wi-Fi and location code on or off. Native
  /// code logs nothing until this turns it on; environments without native
  /// code ignore it.
  Future<void> setNativeLogging({required bool enabled}) async {
    await _setNativeLogging?.call(enabled: enabled);
    await _nativeLocation?.setLogging(enabled: enabled);
  }

  /// Words the hint shown over the OS's own network screen
  /// ([wifiApprovalShown]), which names the network to choose there. [hint]
  /// is asked each time, so it can follow the app's language. Environments
  /// without such a screen ignore it.
  void setWifiApprovalHint(String Function(String ssid) hint) =>
      _setWifiApprovalHint?.call(hint);

  /// Asks for Bluetooth scan/connect permission where the OS requires it
  /// (Android 12+ Nearby devices, iOS's first-use prompt). False when the
  /// user denied it.
  Future<bool> requestBluetoothPermission() async {
    final ask = _ensureBluetoothPermission;
    final granted = ask == null || await ask();
    _event('bluetooth.permission', {'granted': granted});
    return granted;
  }

  /// Whether Bluetooth can be used now: asks for permission first
  /// ([requestBluetoothPermission]; a denial reads as
  /// [BleAdapterState.unauthorized]), then reads the adapter state. With
  /// [waitForStartup], waits up to 3 s while the state is unknown or
  /// resetting: CoreBluetooth reports unknown until its manager has
  /// started.
  Future<BleAdapterState> bluetoothState({bool waitForStartup = false}) async {
    if (!await requestBluetoothPermission()) {
      return BleAdapterState.unauthorized;
    }
    var state = await _ble.adapterState();
    for (
      var i = 0;
      waitForStartup &&
          i < 10 &&
          (state == BleAdapterState.unknown ||
              state == BleAdapterState.resetting);
      i++
    ) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      state = await _ble.adapterState();
    }
    return state;
  }

  void _wifiEvent(
    TraceDirection direction,
    String kind, [
    Map<String, Object?> fields = const {},
  ]) => trace(
    TraceEvent(
      channel: TraceChannel.wifi,
      direction: direction,
      kind: kind,
      fields: fields,
    ),
  );

  void _event(String kind, Map<String, Object?> fields) => trace(
    TraceEvent(
      channel: TraceChannel.session,
      direction: TraceDirection.internal,
      kind: kind,
      fields: fields,
    ),
  );
}

/// The phone's own location service without a camera environment around it,
/// to give a simulated camera the phone's real location. Its native log
/// lines go to [trace], and the environment it is given to switches its
/// logging.
PhoneLocation devicePhoneLocation({required TraceSink trace}) =>
    PlatformPhoneLocation(trace: trace);

/// What this package's own classes read from an environment. Not exported:
/// the app reaches cameras only through the layer's API.
extension EnvironmentInternals on GrCameraEnvironment {
  /// The traced transport.
  BleTransport get ble => _ble;

  /// The traced setting pairing needs; null where [pairsWithSetting] is
  /// false.
  PairingSetting? get pairingSetting => _pairingSetting;

  /// The traced phone Wi-Fi control.
  WifiNetworkControl get wifi => _wifi;

  /// Builds the HTTP client for a camera host; null uses the default client.
  GrHttpClient Function(String host, TraceSink? trace)? get httpFactory =>
      _httpFactory;

  /// Records one camera-layer decision on [TraceChannel.session].
  void event(String kind, [Map<String, Object?> fields = const {}]) =>
      _event(kind, fields);
}
