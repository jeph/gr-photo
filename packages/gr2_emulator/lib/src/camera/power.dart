import 'dart:async';

import 'package:gr2_emulator/src/camera/options.dart';
import 'package:gr2_emulator/src/camera/property.dart';

/// What the WLAN driver is told at a start of the access point
/// (`FUN_a00e55ea` copies the properties into the config block before
/// every start; `research/protocol/gr2-connection.md` §2.3).
final class AccessPointConfig {
  /// The parameters of one start.
  const new({
    required this.ssid,
    required this.passphrase,
    required this.channel,
  });

  /// `PROPID_WIFI_SSID`.
  final String ssid;

  /// `PROPID_WIFI_PASSWORD`.
  final String passphrase;

  /// `PROPID_WIFI_CHANNEL`: 0 to 11 through the web API, 0 lets the
  /// module choose (the module itself accepts 1 to 13).
  final int channel;
}

/// Something the power and Wi-Fi side reports, for the program that
/// owns the sockets.
sealed class PowerEvent {
  const new();
}

/// The camera came on, in the shooting screen.
final class PoweredOn extends PowerEvent {
  /// On.
  const new();
}

/// The camera went off; the access point and the web service are gone.
final class PoweredOff extends PowerEvent {
  /// Off.
  const new();
}

/// The access point is up with [config].
final class AccessPointStarted extends PowerEvent {
  /// Up.
  const new(this.config);

  /// What the driver was told.
  final AccessPointConfig config;
}

/// The access point stopped or its pending start was withdrawn; no stations
/// remain. Reporting a withdrawn start to the socket owner is \[design\],
/// not a firmware driver callback or evidence the access point was ever up.
final class AccessPointStopped extends PowerEvent {
  /// Down; [restarting] when a start with new settings follows
  /// (`JOBID_WIFI` with its restart argument, `FUN_a00ea026`).
  const new({required this.restarting});

  /// Whether an [AccessPointRestarted] follows.
  final bool restarting;
}

/// The access point is up again after a change of name, passphrase or
/// channel, with the new [config].
final class AccessPointRestarted extends PowerEvent {
  /// Up again.
  const new(this.config);

  /// What the driver was told.
  final AccessPointConfig config;
}

/// The media task asked for the web service start (message `0x25004002`).
/// The firmware posts it when its connect mode becomes 3, that is when
/// the first station associates (`FUN_a0299df2`, `FUN_a0299e08`; state
/// table `0xa03380f8`). The emulator keeps no connect mode: it starts the
/// web service when the first station associates outside power-off; a
/// station that joins while a movie records or a shooting sequence runs
/// is held until the next mode change job ([CameraPower]'s
/// `_onStationFlag`, `FUN_a00e5590`;
/// research/protocol/gr2-connection.md §2.2).
/// The start itself is job 0 of the web API task (`FUN_a02a88a8`), which
/// runs after whatever that task holds: it clears `PROPID_WEB_BUSY` and
/// `PROPID_WEB_GPS` (`FUN_a02b55f0`), reads `PROPID_MEDIA` for the
/// document root and tells the daemon to listen
/// (research/protocol/gr2-http-api.md §2.1, §2.2).
final class WebServiceStarted extends PowerEvent {
  /// Started.
  const new();
}

/// The media task asked for the web service stop (message `0x25004003`):
/// the last station left, the access point stopped, or the camera is
/// switching off (`FUN_a029776c`, `FUN_a029782a`). The stop itself is job
/// 1 of the web API task (`FUN_a02a8910`): the daemon stops, then
/// `FUN_a02b563e` clears the same two properties.
final class WebServiceStopped extends PowerEvent {
  /// Stopped.
  const new();
}

/// Power, the Wi-Fi access point and the web service
/// (`research/protocol/gr2-connection.md` §3).
///
/// The firmware evaluates one rule after every system event
/// (`FUN_a00e54ee`): the access point shall be up while `PROPID_WIFI` is
/// set and the camera is not switching off. Everything a user or client
/// can do is a method here that changes a property or a mode and lets
/// the rule run.
class CameraPower {
  /// The power side of a camera whose WLAN module has [macAddress]
  /// (six bytes). `modeChangeJob` runs the capture side's part of the
  /// current system mode's change job again, as a station joining or
  /// leaving the idle camera or a shooting setting change does;
  /// `holdModeChange` holds such a posted `0x10c` while a picture is
  /// being captured and runs it later, returning whether it held it.
  new(
    this._properties, {
    required List<int> macAddress,
    this._options = const CameraOptions(),
    this._modeChangeJob,
    this._holdModeChange,
  }) : _mac = List.unmodifiable(macAddress) {
    if (macAddress.length != 6) {
      throw ArgumentError.value(macAddress, 'macAddress', 'not six bytes');
    }
    _subscriptions
      ..add(_properties.messages.listen(_onMessage))
      ..add(_properties.changes.listen(_onChange));
  }

  /// The origin the first boot stores (`FUN_a00e5ba2`).
  static const defaultAllowOrigin = 'http://www.ricoh-imaging.co.jp';

  final PropertyStore _properties;
  final CameraOptions _options;
  final List<int> _mac;
  final void Function()? _modeChangeJob;
  final bool Function(void Function() modeChange)? _holdModeChange;
  final _subscriptions = <StreamSubscription<void>>[];
  final _events = StreamController<PowerEvent>.broadcast(sync: true);
  final _stations = <String>[];

  bool _powered = false;
  // The camera job's state block: last request (+0x1b8), "config
  // changed" (+0x1bc), station flag (+0x1c0), access point state (+0x214).
  bool _lastWant = false;
  bool _configChanged = false;
  bool _stationFlag = false;
  bool _apUp = false;
  bool _radioUp = false;
  bool _restartPending = false;
  bool _modeEvaluationPending = false;
  bool _suppressWifiMessages = false;
  bool _evaluating = false;
  bool _webRunning = false;
  Timer? _radioTimer;
  Timer? _finishTimer;
  final _configTimers = <Timer>{};

  /// Power, access point and web service events, delivered inside the
  /// call that causes them.
  Stream<PowerEvent> get events => _events.stream;

  /// Whether the camera is on.
  bool get powered => _powered;

  /// Whether the camera job counts the access point as running
  /// (`+0x214`).
  bool get accessPointRequested => _apUp;

  /// Whether the access point can be joined: [accessPointRequested] and
  /// the driver's start time has passed.
  bool get accessPointUp => _radioUp;

  /// Whether the media task's last request was the web service start
  /// ([WebServiceStarted]); the daemon follows when the job has run.
  bool get webServiceRunning => _webRunning;

  /// Whether a Wi-Fi settings change message is still on its way to the
  /// system task, so a restart may follow (see `_onMessage`).
  bool get settingsChangePending => _configTimers.isNotEmpty;

  /// The associated stations, in the order they joined (the driver
  /// callback's list, `FUN_a00419a4`).
  List<String> get stations => List.unmodifiable(_stations);

  /// The parameters the driver would get now.
  AccessPointConfig get accessPointConfig => AccessPointConfig(
    ssid: _properties.getString(Gr2Property.wifiSsid),
    passphrase: _properties.getString(Gr2Property.wifiPassword),
    channel: _properties.get(Gr2Property.wifiChannel),
  );

  /// The network name the firmware derives from a MAC address
  /// (`FUN_a00e5ba2`): `RICOH_` and the last three bytes in upper-case
  /// hex.
  static String defaultSsid(List<int> mac) =>
      'RICOH_${_hex(mac[3])}${_hex(mac[4])}${_hex(mac[5])}';

  /// The passphrase it derives: the last four bytes in upper-case hex.
  static String defaultPassphrase(List<int> mac) =>
      '${_hex(mac[2])}${_hex(mac[3])}${_hex(mac[4])}${_hex(mac[5])}';

  /// The power button while the camera is off: the shooting screen comes
  /// up. Wi-Fi is off after every power-on (`PROPID_WIFI` is not saved).
  void powerOn() {
    if (_powered) return;
    _powered = true;
    _lastWant = false;
    _configChanged = false;
    _stationFlag = false;
    _modeEvaluationPending = false;
    _apUp = false;
    _suppressWifiMessages = true;
    _properties
      ..set(Gr2Property.wifi, 0)
      ..set(Gr2Property.webGps, 0)
      ..set(Gr2Property.systemMode, SystemMode.shooting);
    _suppressWifiMessages = false;
    // Boot step 0xc: a stored MAC of all zero means first boot.
    if (_properties.getBytes(Gr2Property.wifiMacAddress).every((b) => b == 0)) {
      _factoryNetworkSettings();
    }
    _events.add(const PoweredOn());
    _evaluate();
  }

  /// The power button while the camera is on.
  void powerOff() => _powerOff();

  /// `POST /v1/device/finish`: the worker posts `MSGID_INT_POWER_OFF`
  /// (`FUN_a00361e0`), so the camera acts on it in a later turn, after
  /// the handler has built its answer. Whether the answer always leaves
  /// before the socket closes is \[unknown\].
  void finishFromWeb() {
    if (!_powered) return;
    _finishTimer?.cancel();
    _finishTimer = Timer(Duration.zero, () {
      _finishTimer = null;
      _powerOff();
    });
  }

  /// The setup menu's Wi-Fi item. The manual documents it; its writer
  /// was not found in the firmware, so this is the plain property write
  /// \[inferred\].
  void setWifiFromMenu({required bool on}) {
    if (!_powered) return;
    _properties.set(Gr2Property.wifi, on ? 1 : 0);
    _evaluate();
  }

  /// A station associated with the access point (driver event 3). The
  /// driver takes eight at most. Returns false when the access point is
  /// down, full, or [mac] is already listed.
  bool stationJoined(String mac) {
    if (!_radioUp || _stations.length >= 8 || _stations.contains(mac)) {
      return false;
    }
    _stations.add(mac);
    _onStationCount();
    return true;
  }

  /// A station left (driver event 4). Returns false when [mac] is not
  /// listed.
  bool stationLeft(String mac) {
    if (!_stations.remove(mac)) return false;
    _onStationCount();
    return true;
  }

  /// The Playback button in the shooting screen.
  void showPlayback() => _showScreen(SystemMode.playback);

  /// The shutter button half-pressed in playback, or Playback again.
  void showShooting() => _showScreen(SystemMode.shooting);

  /// `JOBID_MODE_CHANGE` for the shooting screen, as `FUN_a00c4dc0`
  /// queues it on message `0x118` when an interval run ends by itself
  /// (`0xa00c5196`): a station change held during the run takes effect
  /// (research/protocol/gr2-connection.md §2.2). The job's write of the
  /// shooting context is not modelled \[design\].
  void runShootingModeChange() {
    if (!_powered ||
        _properties.get(Gr2Property.systemMode) != SystemMode.shooting) {
      return;
    }
    _rerunModeChange();
  }

  /// Cancels every timer and closes [events].
  Future<void> dispose() async {
    _cancelTimers();
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    await _events.close();
  }

  static String _hex(int byte) =>
      byte.toRadixString(16).toUpperCase().padLeft(2, '0');

  void _showScreen(int mode) {
    if (!_powered) return;
    final current = _properties.get(Gr2Property.systemMode);
    if (current != SystemMode.shooting && current != SystemMode.playback) {
      return;
    }
    _properties.set(Gr2Property.systemMode, mode);
    _evaluateMode();
  }

  void _powerOff() {
    if (!_powered) return;
    // The media task's mode-change handler (`FUN_a029782a`): next mode
    // "off" while the connect mode is Wi-Fi stops the web service.
    _stopWebService();
    _properties.set(Gr2Property.systemMode, SystemMode.powerOff);
    _stationFlag = false;
    _evaluate();
    _cancelTimers();
    _powered = false;
    _events.add(const PoweredOff());
  }

  void _cancelTimers() {
    _radioTimer?.cancel();
    _finishTimer?.cancel();
    _radioTimer = null;
    _finishTimer = null;
    for (final timer in _configTimers) {
      timer.cancel();
    }
    _configTimers.clear();
  }

  /// `FUN_a00e5ba2` at first boot: the MAC-derived name and passphrase,
  /// the table's channel, and the allowed origin. The firmware counts the
  /// configuration as changed once; the emulator drops that `0x208`
  /// \[design\], because the restart it asks for would run in
  /// [powerOn]'s evaluation with the access point down and do nothing.
  void _factoryNetworkSettings() {
    _suppressWifiMessages = true;
    final ssid = defaultSsid(_mac);
    final key = defaultPassphrase(_mac);
    _properties.locked(() {
      _properties
        ..setBytes(Gr2Property.wifiMacAddress, _mac)
        ..setString(Gr2Property.wifiSsid, ssid)
        ..setString(Gr2Property.wifiPassword, key)
        ..set(Gr2Property.wifiChannel, Gr2Property.wifiChannel.tableDefault);
    });
    _properties.setString(Gr2Property.webAllowOrigin, defaultAllowOrigin);
    _suppressWifiMessages = false;
  }

  /// A change message of the property layer. `MSGID_PROP_UI_WIFI`
  /// (0x208) for anything but `PROPID_WIFI` marks the configuration
  /// changed (`FUN_a00e82e0`); 0x201, a shooting setting, re-runs the
  /// mode change in the shooting screen (`FUN_a00e7e3e`,
  /// `0xa00e8230`-`0xa00e8260`, with no busy check;
  /// research/protocol/gr2-connection.md §2.2). The emulator runs that
  /// re-run at once, or after the frame being exposed ([_postModeChange])
  /// \[design\]: it stops a countdown, or an interval run that has not yet
  /// taken its first frame; an interval run that has taken its first
  /// frame goes on.
  ///
  /// The 0x208 message reaches the system task through its mailbox
  /// (`FUN_a00361e0` → `FUN_a0035ff0`), so it is acted on in a later
  /// turn: the `PUT /v1/params/device` handler publishes its 200 in its
  /// own turn, before the restart is even requested
  /// (research/protocol/gr2-http-api.md §7.2).
  void _onMessage(PropertyMessage message) {
    if (message.id == 0x201) {
      if (_powered &&
          _properties.get(Gr2Property.systemMode) == SystemMode.shooting) {
        _postModeChange();
      }
      return;
    }
    if (message.id != 0x208) return;
    if (message.propertyId == Gr2Property.wifi.id) {
      if (_powered && !_suppressWifiMessages) _evaluate();
      return;
    }
    if (_suppressWifiMessages) return;
    if (!_powered) return;
    late final Timer timer;
    timer = Timer(Duration.zero, () {
      _configTimers.remove(timer);
      _configChanged = true;
      _evaluate();
    });
    _configTimers.add(timer);
  }

  /// `JOBID_MODE_CHANGE` for the current mode: the capture side's change
  /// job, then the connect mode.
  void _rerunModeChange() {
    _modeChangeJob?.call();
    _evaluateMode();
  }

  /// `0x10c` posted with the current system mode: the control task's
  /// gate `FUN_a00c7640` holds it while a picture is being captured, and
  /// it runs the change job once the capture has ended
  /// (research/protocol/gr2-connection.md §2.2).
  void _postModeChange() {
    if (_holdModeChange?.call(_postModeChange) ?? false) return;
    _rerunModeChange();
  }

  /// A system mode change is `JOBID_MODE_CHANGE` (`FUN_a00e92bc`), which
  /// recomputes the connect mode when a station change was held back
  /// while the camera was busy. Only an interval run that ends by itself
  /// queues the change job ([runShootingModeChange];
  /// research/protocol/gr2-connection.md §2.2).
  void _onChange(PropertyChange change) {
    if (!_powered || _evaluating) return;
    if (change.property != Gr2Property.systemMode) return;
    if (_modeEvaluationPending) _evaluateMode();
  }

  /// The driver's hook (`FUN_a00e86ae`): `MSGID_EVT_WIFI_CONNECT` while
  /// the count is above zero, else `MSGID_EVT_WIFI_DISCONNECT`.
  void _onStationCount() {
    _stationFlag = _stations.isNotEmpty;
    _onStationFlag();
  }

  /// The handler of those two events (`FUN_a00e7e3e`): outside movie
  /// recording and with no shooting sequence it posts `0x10c` with the
  /// current system mode, so `JOBID_MODE_CHANGE` (`FUN_a00e92bc`) runs
  /// again for the mode the camera is in and recomputes the connect
  /// mode; otherwise the connect mode stays until the next mode change
  /// job: a later idle station event, a shooting setting change, a
  /// screen change, a movie's start or end, an interval run ending for
  /// lack of room ([runShootingModeChange]), or power-off. The control
  /// task holds the posted `0x10c` while a picture is being captured
  /// (`FUN_a00c7640`, [_postModeChange]).
  void _onStationFlag() {
    final busy =
        _properties.get(Gr2Property.systemMode) == SystemMode.movie ||
        _properties.get(Gr2Property.shootingSequence) !=
            ShootingSequence.normal;
    if (busy) {
      _modeEvaluationPending = true;
      return;
    }
    _postModeChange();
  }

  /// Whether the connect mode for a system mode is Wi-Fi
  /// (`CONNECT_MODE_WIFI`, 3; `FUN_a00e3b68`): a station is associated
  /// outside power-off.
  bool _connectModeIsWifi(int mode) =>
      mode != SystemMode.powerOff && _stationFlag;

  void _evaluateMode() {
    _modeEvaluationPending = false;
    _mediaTaskFollows(
      _connectModeIsWifi(_properties.get(Gr2Property.systemMode)),
    );
    _evaluate();
  }

  /// The media task's reaction to a connect mode (state table
  /// `0xa03380f8`; its states 6 idle and 7 web service).
  void _mediaTaskFollows(bool wifi) {
    if (wifi) {
      if (!_webRunning) _startWebService();
    } else {
      _stopWebService();
    }
  }

  /// Posts the start (`0x25004002`); its job does the rest
  /// ([WebServiceStarted]).
  void _startWebService() {
    _webRunning = true;
    _events.add(const WebServiceStarted());
  }

  /// Posts the stop (`0x25004003`); its job does the rest
  /// ([WebServiceStopped]).
  void _stopWebService() {
    if (!_webRunning) return;
    _webRunning = false;
    _events.add(const WebServiceStopped());
  }

  /// `FUN_a00e54ee`.
  void _evaluate() {
    if (_evaluating) return;
    _evaluating = true;
    try {
      final want =
          _properties.get(Gr2Property.wifi) != 0 &&
          _properties.get(Gr2Property.systemMode) != SystemMode.powerOff;
      if (_configChanged) {
        _configChanged = false;
        _lastWant = want;
        _wifiJob(want: want, restart: true);
      } else if (_lastWant != want) {
        _lastWant = want;
        _wifiJob(want: want, restart: false);
      }
    } finally {
      _evaluating = false;
    }
  }

  /// `JOBID_WIFI` (`FUN_a00ea026`).
  void _wifiJob({required bool want, required bool restart}) {
    var restarting = false;
    if (restart && _apUp) {
      restarting = want;
      _driverStop(restarting: restarting);
      _apUp = false;
    }
    if (_apUp != want) {
      if (want) {
        _driverStart(restarting: restarting);
      } else {
        _driverStop(restarting: false);
      }
      _apUp = want;
    }
  }

  /// The WLAN thread's start path (`FUN_a0041c72`).
  void _driverStart({required bool restarting}) {
    final config = accessPointConfig;
    // "Restarted" is reported only when listeners saw the stop.
    final delay = restarting
        ? _options.accessPointStopDuration + _options.accessPointStartDuration
        : _options.accessPointStartDuration;
    _radioTimer?.cancel();
    _radioTimer = Timer(delay, () {
      _radioTimer = null;
      _radioUp = true;
      final restarted = _restartPending;
      _restartPending = false;
      _events.add(
        restarted ? AccessPointRestarted(config) : AccessPointStarted(config),
      );
    });
  }

  /// Its stop path: the client list is emptied and the hook told that
  /// nobody is left, whether or not a station was listed
  /// (`0xa0041f60`–`0xa0041fa0`), which reaches the same busy check as a
  /// station leaving ([_onStationFlag]), then DHCP, the access point and
  /// the module go down.
  void _driverStop({required bool restarting}) {
    final starting = _radioTimer != null;
    _radioTimer?.cancel();
    _radioTimer = null;
    _stations.clear();
    _stationFlag = false;
    _onStationFlag();
    if (_radioUp) {
      _radioUp = false;
      _restartPending = restarting;
      _events.add(AccessPointStopped(restarting: restarting));
    } else if (!restarting) {
      _restartPending = false;
      // A settings restart replaces the timer rather than withdrawing the
      // request. Only a final stop cancels the owner's initial readiness.
      if (starting) _events.add(const AccessPointStopped(restarting: false));
    }
  }
}
