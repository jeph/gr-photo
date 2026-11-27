import 'dart:async';

import 'package:gr2_emulator/src/camera/capture.dart';
import 'package:gr2_emulator/src/camera/card.dart';
import 'package:gr2_emulator/src/camera/change.dart';
import 'package:gr2_emulator/src/camera/clock.dart';
import 'package:gr2_emulator/src/camera/options.dart';
import 'package:gr2_emulator/src/camera/poller.dart';
import 'package:gr2_emulator/src/camera/power.dart';
import 'package:gr2_emulator/src/camera/property.dart';

/// The camera behind the web API: its property database, media, capture
/// side, change poller, power and Wi-Fi, and clock, wired together as
/// the firmware's tasks are. No sockets and no wire text.
class Gr2Camera {
  /// A camera with [macAddress] on its WLAN module. [clock] supplies calendar
  /// timestamps; [elapsedClock] supplies monotonic durations (a stopwatch by
  /// default). [initial] overrides power-on properties; [poweredOn] presses
  /// the power button.
  new({
    required CaptureRecorder recorder,
    CameraOptions options = const CameraOptions(),
    DateTime Function() clock = DateTime.now,
    Duration Function()? elapsedClock,
    List<int> macAddress = syntheticMacAddress,
    Map<Gr2Property, int> initial = const {},
    bool poweredOn = true,
  }) : _options = options,
       properties = PropertyStore(initial: {...powerOnDefaults, ...initial}),
       clock = CameraClock(clock, elapsedClock: elapsedClock) {
    storages = Storages(properties, options);
    _frameBytes = storages.frameBytes;
    capture = CaptureEngine(
      properties: properties,
      storages: storages,
      clock: () => this.clock.now,
      elapsedClock: () => this.clock.elapsed,
      options: options,
      recorder: recorder,
      requestShootingScreen: () => power.showShooting(),
      runShootingModeChange: () => power.runShootingModeChange(),
    );
    poller = ChangePoller(properties);
    power = CameraPower(
      properties,
      macAddress: macAddress,
      options: options,
      modeChangeJob: capture.rerunModeChange,
      holdModeChange: capture.holdModeChange,
    );
    _subscriptions
      ..add(capture.events.listen(_changes.add))
      ..add(poller.events.listen(_changes.add))
      ..add(power.events.listen(_onPowerEvent))
      ..add(properties.changes.listen(_onPropertyChange));
    if (poweredOn) power.powerOn();
  }

  /// The documentation address `00:00:5E:00:53:01`, for cameras that
  /// are given none; it yields `RICOH_005301` and `5E005301`.
  static const syntheticMacAddress = [0x00, 0x00, 0x5e, 0x00, 0x53, 0x01];

  /// Values the emulator gives properties whose firmware table default
  /// is not what a running camera shows. All \[design\]: exposure mode
  /// P (the table holds 0 until the mode dial is read), firmware 3.00
  /// in the top bytes of the version (the value's setter was not found),
  /// and the made-up serial number `01234567` (eight BCD digits).
  static const Map<Gr2Property, int> powerOnDefaults = {
    Gr2Property.shootingMode: ShootingMode.p,
    Gr2Property.appVersion: 0x03000000,
    Gr2Property.serialNumber: 0x01234567,
  };

  final CameraOptions _options;
  final _subscriptions = <StreamSubscription<void>>[];
  final _changes = StreamController<ChangeEvent>.broadcast(sync: true);
  late int _frameBytes;

  /// The property database.
  final PropertyStore properties;

  /// The real-time clock.
  final CameraClock clock;

  /// Card slot and internal memory.
  late final Storages storages;

  /// Shooting and focus.
  late final CaptureEngine capture;

  /// The 2000 ms watcher of settings, orientation and battery.
  late final ChangePoller poller;

  /// Power, Wi-Fi and the web service.
  late final CameraPower power;

  /// Everything the handler task turns into a line of the change
  /// WebSocket: `storage` and focus changes from the capture side, and
  /// what the poller reports.
  Stream<ChangeEvent> get changes => _changes.stream;

  /// `PROPID_SYSTEM_MODE`.
  int get systemMode => properties.get(Gr2Property.systemMode);

  /// The shooting screen is up (`SYSTEM_MODE_SHOOTING`).
  bool get inShooting => systemMode == SystemMode.shooting;

  /// The playback screen is up.
  bool get inPlayback => systemMode == SystemMode.playback;

  /// `SYSTEM_MODE_MOVIE`, the mode several web API checks refuse in.
  bool get inMovie => systemMode == SystemMode.movie;

  /// Turns the mode dial to a [ShootingMode].
  void setModeDial(int shootingMode) {
    properties.set(Gr2Property.shootingMode, shootingMode);
    if (!_options.movieScreenIsMovieMode) return;
    if (shootingMode == ShootingMode.movie && inShooting) {
      properties.set(Gr2Property.systemMode, SystemMode.movie);
    } else if (shootingMode != ShootingMode.movie &&
        inMovie &&
        !capture.recording) {
      properties.set(Gr2Property.systemMode, SystemMode.shooting);
    }
  }

  /// Whether a web position is held (`PROPID_WEB_GPS` bit 0, value 1).
  bool get hasWebPosition =>
      properties.get(Gr2Property.webGps) & WebGps.position != 0;

  /// Writes the access point settings as `PUT /v1/params/device` does:
  /// the three properties under one property lock. A running access
  /// point restarts only when one of the three values changes: the
  /// setter posts message `0x208` only for a value that differs from the
  /// stored one (`FUN_a003759e`; `research/protocol/gr2-connection.md`
  /// §1, §2.2, §3.2).
  void setAccessPoint({
    required String ssid,
    required String passphrase,
    required int channel,
  }) {
    properties.locked(() {
      properties
        ..setString(Gr2Property.wifiSsid, ssid)
        ..setString(Gr2Property.wifiPassword, passphrase)
        ..set(Gr2Property.wifiChannel, channel);
    });
  }

  /// Releases every timer and stream.
  Future<void> dispose() async {
    poller.stop();
    storages.dispose();
    final closing = <Future<void>>[
      for (final subscription in _subscriptions) subscription.cancel(),
      capture.dispose(),
      poller.dispose(),
      power.dispose(),
    ];
    await Future.wait(closing);
    await _changes.close();
    await properties.dispose();
  }

  void _onPowerEvent(PowerEvent event) {
    switch (event) {
      case PoweredOn():
        // RAM state of a boot: nothing captured, nothing locked, the
        // list bound `U` at 0, the poller with nothing remembered. The
        // abort resets the sequence and capture status.
        capture
          ..abort()
          ..clearTouch();
        properties
          ..set(Gr2Property.threeAStatus, 0)
          ..set(Gr2Property.afTouchPos, -1);
        storages.resetUpperBound();
        poller.start();
      case PoweredOff():
        capture
          ..abort()
          ..clearTouch();
        poller.stop();
      case AccessPointStarted() ||
          AccessPointStopped() ||
          AccessPointRestarted() ||
          WebServiceStarted() ||
          WebServiceStopped():
        break;
    }
  }

  /// `PROPID_REMAINING_FRAME` follows the counted cost of the picture
  /// format (`FUN_a00dca94`; `research/protocol/gr2-http-api.md` §5.3).
  void _onPropertyChange(PropertyChange change) {
    final bytes = storages.frameBytes;
    if (bytes != _frameBytes) {
      _frameBytes = bytes;
      storages.refreshRemaining();
    }
  }
}
