import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/src/cameras/domain/camera_store.dart';
import 'package:grphoto/src/cameras/domain/saved_camera.dart';
import 'package:grphoto/src/connection/domain/camera_power_change.dart';
import 'package:grphoto/src/connection/domain/camera_tab.dart';
import 'package:grphoto/src/connection/domain/connect_failure.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';
import 'package:grphoto/src/connection/domain/unused_wifi.dart';
import 'package:grphoto/src/connection/domain/wifi_consent_request.dart';

/// One [CameraSession] for the current camera, in two stages: Bluetooth
/// ([connect]) is meant to link by itself whenever a camera is current, and
/// the camera's Wi-Fi ([joinWifi]) is joined when the Library or live view
/// needs it ([wifiNeeded]) or the user asks for it on the camera sheet.
///
/// Joining is slow, so the Wi-Fi then stays up on other pages and on the
/// Cameras screen, until the user disconnects it ([disconnectWifi]) or the
/// camera ([disconnect]), or the app was not used for the auto-disconnect
/// time or went off screen on iOS ([leaveUnusedWifi]).
///
/// When a link is lost:
///
/// - Bluetooth: the session links it again, shown as [reconnecting]. On
///   Bluetooth alone the session ends once it counts the camera as gone
///   (`GrSessionOptions.bleLostAfter`), and the pages close.
/// - Wi-Fi a page needs: the session gets it back while the pages stay, also
///   [reconnecting]. If that fails, the pages stay as long as Bluetooth is
///   there; otherwise the session ends and they close.
/// - Wi-Fi nothing needs is let go without a word.
/// - A camera that turned off is not turned back on \[design\]: the pages
///   stay on Bluetooth ([ConnectFailureKind.cameraOff]) until the user turns
///   it on, in the app or at the camera, which joins its Wi-Fi again for a
///   page that needs it.
///
/// Leaving the pages turns a camera the app turned on back off, once its
/// Wi-Fi is left too. The OS only joins camera networks for the app in
/// front, so a join or recovery that failed in the background is tried again
/// on return ([redialDelays]).
final class ConnectionController extends ChangeNotifier {
  new({
    required this.environment,
    required this.cameras,
    required this.askBeforeWifiJoin,
    required this.askBeforeOffline,
    required this.redialDelays,
  }) {
    cameras.addListener(_onCamerasChanged);
    _cameraSerial = cameras.current?.serial;
  }

  final GrCameraEnvironment environment;
  final CameraStore cameras;

  /// Explain the camera network before the first join of each camera.
  /// Android's approval screen names only the network, and on some phones
  /// fills the screen like a settings page; iOS asks in a small alert.
  final bool askBeforeWifiJoin;

  /// Whether joining the camera's Wi-Fi now would take this device offline
  /// and the user wants to be asked before it does ([offlineQuestion]).
  final bool Function() askBeforeOffline;

  /// Pauses before each quiet retry of a Wi-Fi join that failed because
  /// the app was in the background; its length is the number of tries
  /// before the failure is shown.
  final List<Duration> redialDelays;

  ConnectionStatus _status = ConnectionStatus.offline;
  ConnectStep? _step;

  /// The Wi-Fi join under way is a quiet rejoin after a loss, or one
  /// waiting to run ([_scheduleRedial]).
  bool _quietRejoin = false;
  ConnectFailure? _failure;
  CameraSession? _session;
  StreamSubscription<GrSessionEvent>? _events;
  String? _cameraSerial;

  /// The session's BLE reconnect gave up for good.
  bool _bleGaveUp = false;

  /// Bumped for every session; events and results of older ones are
  /// dropped.
  int _generation = 0;

  /// Bumped for every Wi-Fi start and [closeCamera].
  int _wifiRun = 0;

  /// The Library (or live view) asked for the camera's Wi-Fi while
  /// Bluetooth was still being linked; [joinWifi] starts it once the link
  /// is up. Closing the pages, leaving the Wi-Fi, switching tabs away and
  /// ending the session cancel the request; the latest of these and a new
  /// request wins.
  bool _wifiWanted = false;

  bool _offlineQuestion = false;

  /// The user asked for the camera's Wi-Fi, or answered [offlineQuestion]
  /// with joining. Until the Wi-Fi is left for another reason than a loss,
  /// or the session ends, it is not asked again.
  bool _offlineAgreed = false;
  final _wifiUp = StreamController<void>.broadcast();

  /// The Bluetooth attempt [connect] started last; [joinWifi] waits for it.
  Future<void> _linking = Future.value();

  /// Every session close still running; the next Bluetooth attempt waits
  /// for all of them ([_endSession]).
  Future<void> _closing = Future.value();
  Future<void> _stoppingWifi = Future.value();

  bool _foreground = true;
  int _redials = 0;
  Timer? _redialTimer;
  bool _redialOnResume = false;

  WifiConsentRequest? _consent;
  Completer<bool>? _consentAnswer;
  CameraTab? _tab;
  CameraPowerChange? _powerChange;
  bool _disposed = false;

  ConnectionStatus get status => _status;

  /// What the camera is needed for: the open tab of the camera's pages; null
  /// on the Cameras screen. Cleared when the session fails or ends, which
  /// closes a phone's pages and leaves a desktop window's open ([require]).
  CameraTab? get tab => _tab;

  /// The link being set up while [status] is connecting.
  ConnectStep? get step => _step;

  /// Getting a lost link back: Bluetooth while [status] is bluetooth, the
  /// camera's Wi-Fi while connected, or a quiet rejoin while connecting.
  bool get reconnecting => switch (_status) {
    ConnectionStatus.connecting => _quietRejoin,
    ConnectionStatus.bluetooth => _session?.bleReconnecting ?? false,
    ConnectionStatus.connected => _session?.wifiRecovering ?? false,
    ConnectionStatus.offline || ConnectionStatus.failed => false,
  };

  /// The connection is set up and its Bluetooth link is up now. Shoot and
  /// Looks talk to the camera only then.
  bool get bleLinked =>
      (_status == ConnectionStatus.bluetooth ||
          _status == ConnectionStatus.connected) &&
      (_session?.bleLinked ?? false);

  /// Bluetooth is being linked: for a new connection, or by the session
  /// after the camera dropped the link (as it does when it is turned off or
  /// woken for its Wi-Fi), until its reconnect gives up. Not while [parked].
  bool get bleLinking => switch (_status) {
    ConnectionStatus.connecting when _step == ConnectStep.bluetooth => true,
    ConnectionStatus.connecting ||
    ConnectionStatus.bluetooth ||
    ConnectionStatus.connected =>
      !_bleGaveUp && !parked && !(_session?.bleLinked ?? false),
    ConnectionStatus.offline || ConnectionStatus.failed => false,
  };

  /// The current camera connects over Wi-Fi alone without Bluetooth (GR II).
  bool get isWifiOnly => camera?.isWifiOnly ?? false;

  /// The current camera supports a Bluetooth link (GR III / GR IV).
  bool get supportsBluetooth => body.supports(CameraFeature.bluetooth);

  /// The camera is off and the session has let go of it: an off camera
  /// drops a link that does not turn it on within seconds, so the session
  /// only reads its advertisements and links it again when they say it is
  /// on (`CameraSession.parked`). [powerOn] links it itself.
  bool get parked => _session?.parked ?? false;

  /// The camera can be asked to turn on: over its Bluetooth link, or while
  /// [parked] by the session linking it for the wake.
  bool get canWake => supportsBluetooth && (bleLinked || parked);

  /// The camera can be asked to turn off now: over Bluetooth, or over HTTP
  /// (`POST /v1/device/finish`) while Wi-Fi is connected on a GR II.
  bool get canPowerOff =>
      supportsBluetooth ||
      (_status == ConnectionStatus.connected &&
          body.supports(CameraFeature.httpPowerOff));

  /// A page needs the camera's Wi-Fi, which would take this device offline,
  /// and shows the question whether to join ([askBeforeOffline],
  /// [answerOfflineQuestion]). [status] is bluetooth meanwhile. Closing the
  /// pages, or showing one that doesn't need the Wi-Fi, withdraws it.
  bool get offlineQuestion => _offlineQuestion;

  /// Why the last attempt failed; with [ConnectionStatus.bluetooth] when
  /// only the Wi-Fi failed.
  ConnectFailure? get failure => _failure;

  /// Why [leaveUnusedWifi] left the camera's Wi-Fi, when that left the app
  /// on the Cameras screen; cleared by the next Wi-Fi start or [disconnect].
  UnusedWifi? get unusedWifiLeft => _unusedWifiLeft;
  UnusedWifi? _unusedWifiLeft;

  /// Wi-Fi is up, or being got back after a loss ([reconnecting]): the
  /// Library and live view can use it.
  bool get inSession => _status == ConnectionStatus.connected;

  /// Set by the Shoot page (`LiveViewController.wanted`).
  bool liveViewWanted = false;

  /// Work over the camera's Wi-Fi is running, whatever page shows; set by
  /// `IdleDisconnect.hold`. A change is told by [wifiBusyChanges] and not
  /// by this controller, whose listeners start and end such work.
  bool get wifiBusy => _wifiBusy.value;
  set wifiBusy(bool busy) => _wifiBusy.value = busy;

  /// Not disposed: work may end after this controller does.
  ValueListenable<bool> get wifiBusyChanges => _wifiBusy;
  final ValueNotifier<bool> _wifiBusy = ValueNotifier(false);

  /// The camera's Wi-Fi is in use: the Library or live view is showing, or
  /// work over it is running ([wifiBusy]). Only then is a lost Wi-Fi got
  /// back, and only then does leaving the Wi-Fi close the pages
  /// ([leaveUnusedWifi]).
  bool get wifiNeeded => _pageNeedsWifi || wifiBusy;

  bool get _pageNeedsWifi =>
      _tab == CameraTab.library ||
      (_tab == CameraTab.shoot && isWifiOnly) ||
      liveViewWanted;

  /// A page of a window that stays open without the camera ([require]) has
  /// to say that it is not connected, as nothing is under way to change it:
  /// there is no link, or for a page that needs the [wifi] only Bluetooth,
  /// with the Wi-Fi left or its join failed ([failure]).
  bool needsConnect({required bool wifi}) => switch (_status) {
    ConnectionStatus.connecting || ConnectionStatus.connected => false,
    ConnectionStatus.offline || ConnectionStatus.failed => true,
    ConnectionStatus.bluetooth => wifi && (_failure != null || _tab == null),
  };

  /// The camera's Wi-Fi is up and sound, so worth keeping for the next
  /// page that needs it: not being got back after a loss, and not without
  /// its Bluetooth link for good (leaving the Wi-Fi is what links the
  /// camera again then).
  bool get _wifiWorthKeeping =>
      _status == ConnectionStatus.connected &&
      !(_session?.wifiRecovering ?? false) &&
      !_bleGaveUp;

  /// The camera is off with only Bluetooth on, or reported turning off.
  bool get cameraOff => _session?.cameraOff ?? false;

  /// The camera is linked over Bluetooth and on, so what it has can be asked
  /// for without turning it on.
  bool get isAwake => bleLinked && !cameraOff;

  /// The camera is being turned on or off, until it has settled: by
  /// [powerOn] or [powerOff], by the session (until the camera is linked
  /// again in its off state), or woken over Bluetooth alone for Shoot or
  /// Looks. The link drops meanwhile are the camera's own
  /// (research/protocol/firmware-bonding.md §6), so the link is worded as
  /// this change, not as reconnecting.
  CameraPowerChange? get powerChange {
    final requested = _powerChange;
    if (requested != null) return requested;
    final session = _session;
    if (session == null) return null;
    if (session.turningOff) return CameraPowerChange.off;
    final waking =
        _status == ConnectionStatus.bluetooth &&
        session.phase == GrSessionPhase.waking;
    return waking ? CameraPowerChange.on : null;
  }

  /// Turns [camera] on, as GR WORLD's power button does, linking it over
  /// Bluetooth first when needed. It stays on when the app leaves it. A
  /// camera found on is left as it is.
  /// Returns false when the camera could not be linked (see [failure]) or
  /// did not turn on.
  Future<bool> powerOn() => _changePower(CameraPowerChange.on, (session) async {
    if (!session.cameraOff) return true;
    try {
      await session.powerOn();
      return true;
    } on GrSessionException {
      return false;
    }
  });

  /// Turns [camera] off: over Bluetooth for GR III/IV, or over HTTP
  /// (`POST /v1/device/finish`) while Wi-Fi is connected for GR II.
  /// Returns false when the camera could not be reached or did not take the
  /// request.
  Future<bool> powerOff() {
    if (isWifiOnly) return _powerOffWifiOnly();
    return _changePower(CameraPowerChange.off, (session) async {
      if (session.cameraOff) return true;
      await _leaveWifi(reason: WifiStopReason.powerOff, powerOff: false);
      // The user may have left it a moment ago, which turns a camera the app
      // turned on back off.
      await _stoppingWifi;
      if (!identical(session, _session)) return false;
      if (session.cameraOff) return true;
      return await session.powerOff();
    });
  }

  Future<bool> _powerOffWifiOnly() async {
    final session = _session;
    if (_powerChange != null ||
        session == null ||
        _status != ConnectionStatus.connected) {
      return false;
    }
    _powerChange = CameraPowerChange.off;
    notifyListeners();
    try {
      final ok = await session.powerOff();
      if (ok && identical(session, _session)) {
        _generation++;
        _wifiRun++;
        _forgetOfflineAnswer();
        _cancelRedial();
        _tab = null;
        _status = ConnectionStatus.offline;
        _step = null;
        _quietRejoin = false;
        _failure = null;
        _unusedWifiLeft = null;
        await _endSession();
      }
      return ok;
    } finally {
      _powerChange = null;
      if (!_disposed) notifyListeners();
    }
  }

  /// Links the camera when needed, then runs [body] on the session; returns
  /// false while another power request is running.
  Future<bool> _changePower(
    CameraPowerChange change,
    Future<bool> Function(CameraSession session) body,
  ) async {
    if (_powerChange != null) return false;
    _powerChange = change;
    notifyListeners();
    try {
      final linking =
          _status == ConnectionStatus.connecting &&
          _step == ConnectStep.bluetooth;
      await (linking ? _linking : connect());
      final session = _session;
      if (session == null ||
          _status == ConnectionStatus.offline ||
          _status == ConnectionStatus.failed) {
        return false;
      }
      return await body(session);
    } finally {
      _powerChange = null;
      if (!_disposed) notifyListeners();
    }
  }

  /// A Library request failed: asks the camera once whether its Wi-Fi
  /// still works; when it does not, the session counts the link as lost
  /// and gets it back ([reconnecting]). True while the camera answers.
  Future<bool> checkWifi() async {
    final session = _session;
    if (session == null || _status != ConnectionStatus.connected) {
      return false;
    }
    return await session.checkWifi();
  }

  /// Non-null while a join waits for the user to agree to the camera
  /// network (see [askBeforeWifiJoin]).
  WifiConsentRequest? get wifiConsent => _consent;

  SavedCamera? get camera => cameras.current;

  /// [camera]'s model and firmware, for what it supports: the session's
  /// (`CameraSession.body`, which fills what a link did not read from the
  /// saved camera), else as last saved.
  CameraBody get body => _session?.body ?? camera?.body ?? CameraBody.unknown;

  /// The tabs of [camera]'s pages: Looks only on a model GR Photo can load
  /// looks into ([CameraFeature.lookSlots]). A camera whose firmware is too
  /// old for it keeps the tab, which asks for the update.
  List<CameraTab> get tabs {
    final slots = body.minimumFirmware(CameraFeature.lookSlots) != null;
    return [
      for (final tab in CameraTab.values)
        if (tab != CameraTab.looks || slots) tab,
    ];
  }

  /// Non-null from the start of an attempt until the session ends.
  CameraSession? get cameraSession => _session;

  /// Null without a session. Its changes notify this controller's listeners.
  CameraStatus? get cameraStatus => _session?.status;

  /// The camera keeps [cameraStatus] current: over Bluetooth, or over its
  /// Wi-Fi. Without either the last values stay, and may be old.
  bool get statusLive =>
      (_session?.bleLinked ?? false) || (inSession && !reconnecting);

  /// The camera network's name, once the session has read it or as saved for
  /// a Wi-Fi-only camera.
  String? get ssid => _session?.ssid ?? camera?.wifiSsid;

  /// The camera network's password, known when [ssid] is.
  String? get passphrase => _session?.passphrase ?? camera?.wifiPassphrase;

  /// Emits every time the Wi-Fi link comes up, or comes back after a loss.
  Stream<void> get wifiUp => _wifiUp.stream;

  /// Whether the app is in front; its changes notify the listeners. A
  /// quiet rejoin that comes due in the background waits until this turns
  /// true again, and a camera that could not be reached over Bluetooth is
  /// tried again on return.
  bool get foreground => _foreground;
  set foreground(bool value) {
    if (_foreground == value) return;
    _foreground = value;
    notifyListeners();
    if (!value) return;
    if (_redialOnResume) {
      _redialOnResume = false;
      _redials = 0;
      unawaited(
        isWifiOnly ? _connectWifiOnly(quiet: true) : _startWifi(quiet: true),
      );
    } else if (!isWifiOnly &&
        _status == ConnectionStatus.failed &&
        _failure?.kind == ConnectFailureKind.unreachable) {
      unawaited(connect());
    }
  }

  /// Links [camera] over Bluetooth, or over Wi-Fi for a Wi-Fi-only camera
  /// (GR II). Does nothing unless offline or failed. Completes when the
  /// attempt ends; check [status].
  Future<void> connect() {
    if (isWifiOnly) return joinWifi();
    if (_status != ConnectionStatus.offline &&
        _status != ConnectionStatus.failed) {
      return Future.value();
    }
    return _linking = _connectBluetooth();
  }

  /// Makes the paired camera [serial] the current one and links it;
  /// changing the current camera ends any attempt or session with the
  /// previous one.
  Future<void> connectTo(String serial) async {
    if (cameras.current?.serial != serial) await cameras.select(serial);
    return await connect();
  }

  /// Opens the camera's pages on [tab], linking what it needs: Wi-Fi for the
  /// Library and any page of a Wi-Fi-only camera, else Bluetooth. [byUser] is
  /// that of [joinWifi].
  Future<void> openCamera(CameraTab tab, {bool byUser = false}) {
    _tab = tab;
    notifyListeners();
    return (isWifiOnly || tab == CameraTab.library)
        ? joinWifi(byUser: byUser)
        : connect();
  }

  /// Says what the page in front needs, for a window whose pages stay open
  /// without the camera: what [openCamera] links for [tab], or nothing.
  ///
  /// Wi-Fi that is up, being joined or being got back stays when nothing
  /// needs it any more: a page that does is a click away, and joining is
  /// slow. Without it this is [closeCamera]. [byUser] is that of [joinWifi].
  Future<void> require(CameraTab? tab, {bool byUser = false}) {
    if (tab != CameraTab.library) {
      // A join still waiting for Bluetooth was for the page before.
      _wifiWanted = false;
      // Live view can have asked for the page that is shown now.
      if (!liveViewWanted) _offlineQuestion = false;
    }
    if (tab != null) return openCamera(tab, byUser: byUser);
    if (_tab == null) return Future.value();
    final onWifi =
        _status == ConnectionStatus.connected ||
        (_status == ConnectionStatus.connecting && _step == ConnectStep.wifi);
    if (!onWifi) return closeCamera();
    _tab = null;
    notifyListeners();
    return Future.value();
  }

  /// Switches the open camera pages to [tab]. The Library joins the
  /// camera's Wi-Fi unless the last join failed, which shows with Try again
  /// instead. While Bluetooth is still being linked, the join waits for it,
  /// and switching away again cancels it.
  void selectTab(CameraTab tab) {
    if (_tab == null || _tab == tab) return;
    _tab = tab;
    notifyListeners();
    if (isWifiOnly) {
      if (_status == ConnectionStatus.offline && _failure == null) {
        unawaited(joinWifi(byUser: false));
      }
      return;
    }
    if (tab != CameraTab.library) {
      _wifiWanted = false;
      return;
    }
    final linking =
        _status == ConnectionStatus.connecting &&
        _step == ConnectStep.bluetooth;
    if (linking ||
        (_status == ConnectionStatus.bluetooth && _failure == null)) {
      unawaited(joinWifi(byUser: false));
    }
  }

  /// Joins the camera's Wi-Fi, linking Bluetooth first when needed (or
  /// waiting for the link being made). A Wi-Fi-only camera (GR II) is joined
  /// directly.
  ///
  /// Does nothing while Wi-Fi is up or being joined, except that it cuts
  /// short the wait before a quiet rejoin. Leaving the Wi-Fi or the pages
  /// before Bluetooth is up cancels the join.
  ///
  /// [byUser] is false when a page opens or the camera comes back rather than
  /// the user asking for the Wi-Fi. Such a join waits for the user where it
  /// would take this device offline ([offlineQuestion]).
  Future<void> joinWifi({bool byUser = true}) async {
    if (byUser) _offlineAgreed = true;
    final waitingToRedial = _redialTimer != null || _redialOnResume;
    if (_status == ConnectionStatus.connected ||
        (_status == ConnectionStatus.connecting &&
            _step == ConnectStep.wifi &&
            !waitingToRedial)) {
      return;
    }
    if (isWifiOnly) {
      _wifiWanted = false;
      _cancelRedial();
      _redials = 0;
      return await _connectWifiOnly(quiet: false);
    }
    final linking =
        _status == ConnectionStatus.connecting &&
        _step == ConnectStep.bluetooth;
    if (linking ||
        _status == ConnectionStatus.offline ||
        _status == ConnectionStatus.failed) {
      _wifiWanted = true;
      await (linking ? _linking : connect());
      // Cancelled, started by another request, or the link did not come up.
      if (!_wifiWanted || _status != ConnectionStatus.bluetooth) return;
    }
    _wifiWanted = false;
    if (_status == ConnectionStatus.bluetooth &&
        !_offlineAgreed &&
        askBeforeOffline()) {
      _failure = null;
      _unusedWifiLeft = null;
      _offlineQuestion = true;
      notifyListeners();
      return;
    }
    _cancelRedial();
    _redials = 0;
    return await _startWifi(quiet: false);
  }

  /// Answers [offlineQuestion]. Not joining is a [failure], as declining the
  /// system's own question is, so nothing joins until the user acts.
  void answerOfflineQuestion({required bool join}) {
    if (!_offlineQuestion) return;
    if (join) {
      unawaited(joinWifi());
      return;
    }
    _offlineQuestion = false;
    _failure = const ConnectFailure(
      ConnectFailureKind.wifiDeclined,
      step: ConnectStep.wifi,
    );
    notifyListeners();
  }

  void _forgetOfflineAnswer() {
    _offlineQuestion = false;
    _offlineAgreed = false;
  }

  /// Closes the camera's pages, keeping Bluetooth. Wi-Fi that is up stays up
  /// for the next visit ([leaveUnusedWifi] leaves it), and a camera the app
  /// turned on stays on with it. Without such a Wi-Fi this is
  /// [disconnectWifi].
  Future<void> closeCamera() {
    if (!_wifiWorthKeeping) return disconnectWifi();
    if (_tab == null) return Future.value();
    _tab = null;
    notifyListeners();
    return Future.value();
  }

  /// Closes the camera's pages and leaves the camera's Wi-Fi, or stops
  /// joining it or getting it back, keeping Bluetooth. A camera the app
  /// turned on is turned back off, and a Wi-Fi failure is cleared.
  Future<void> disconnectWifi() {
    final hadTab = _tab != null;
    _tab = null;
    return _leaveWifi(
      reason: WifiStopReason.user,
      powerOff: true,
      changed: hadTab,
    );
  }

  /// Leaves the camera's Wi-Fi as [disconnectWifi] does, for a window whose
  /// page stays open ([require]): one that needs the Wi-Fi says
  /// that it is not connected ([needsConnect]), and the camera stays on for
  /// any other.
  Future<void> leaveWifi() {
    if (_tab == null || _pageNeedsWifi) return disconnectWifi();
    return _leaveWifi(reason: WifiStopReason.user, powerOff: false);
  }

  /// Live view was switched back to Remote: stops a join of the camera's
  /// Wi-Fi still under way, or its recovery, and clears a Wi-Fi failure,
  /// keeping the camera's pages open over Bluetooth and the camera on.
  /// Wi-Fi that is up stays up ([leaveUnusedWifi] leaves it).
  Future<void> cancelWifiJoin() => _wifiWorthKeeping
      ? Future.value()
      : _leaveWifi(reason: WifiStopReason.user, powerOff: false);

  /// Leaves the camera's Wi-Fi because the app was not used, keeping
  /// Bluetooth. A page that needs the Wi-Fi ([wifiNeeded]) closes with it;
  /// one that does not stays open, with the camera on. With no page open, a
  /// camera the app turned on is turned back off and [unusedWifiLeft] is set.
  Future<void> leaveUnusedWifi(UnusedWifi why) {
    final hadTab = _tab != null;
    if (wifiNeeded) _tab = null;
    final onCameras = _tab == null;
    return _leaveWifi(
      reason: switch (why) {
        UnusedFor() => WifiStopReason.idle,
        UnusedInBackground() => WifiStopReason.background,
      },
      powerOff: onCameras,
      unused: onCameras ? why : null,
      changed: hadTab && onCameras,
    );
  }

  Future<void> _leaveWifi({
    required WifiStopReason reason,
    required bool powerOff,
    UnusedWifi? unused,
    bool changed = false,
  }) async {
    _wifiWanted = false;
    final asked = _offlineQuestion;
    _offlineQuestion = false;
    // Coming back to a camera whose Wi-Fi was lost doesn't ask again.
    if (reason != WifiStopReason.bluetoothLost &&
        reason != WifiStopReason.lostUnneeded) {
      _offlineAgreed = false;
    }
    final session = _session;
    final onWifi =
        _status == ConnectionStatus.connected ||
        (_status == ConnectionStatus.connecting && _step == ConnectStep.wifi);
    if (session == null || !onWifi) {
      final wifiFailure = _failure?.step == ConnectStep.wifi;
      if (wifiFailure) {
        _failure = null;
        if (_status == ConnectionStatus.failed && isWifiOnly) {
          _status = ConnectionStatus.offline;
        }
      }
      if (changed || wifiFailure || asked) notifyListeners();
      if (powerOff &&
          session != null &&
          _status == ConnectionStatus.bluetooth) {
        await _stoppingWifi;
        if (identical(session, _session)) await session.powerOffIfWoken();
      }
      return;
    }
    if (session.wifiOnly) {
      _generation++;
      _wifiRun++;
      _cancelRedial();
      _declineConsent();
      _status = ConnectionStatus.offline;
      _step = null;
      _quietRejoin = false;
      _failure = null;
      _unusedWifiLeft = unused;
      notifyListeners();
      await _endSession();
      return;
    }
    _wifiRun++;
    _cancelRedial();
    _declineConsent();
    _status = ConnectionStatus.bluetooth;
    _step = null;
    _quietRejoin = false;
    _failure = null;
    _unusedWifiLeft = unused;
    notifyListeners();
    final stopping = _stoppingWifi = _stopWifi(
      session,
      reason,
      powerOff: powerOff,
    );
    await stopping;
    if (_bleGaveUp && identical(session, _session)) await _relinkLater();
  }

  Future<void> _stopWifi(
    CameraSession session,
    WifiStopReason reason, {
    required bool powerOff,
  }) async {
    await session.stopWifi(reason: reason, powerOffIfWoken: powerOff);
    // A start that failed within [_shortestJoin] left nothing to stop, and a
    // camera it woke is still on.
    if (powerOff && identical(session, _session)) {
      await session.powerOffIfWoken();
    }
  }

  void answerWifiConsent({required bool join}) {
    final answer = _consentAnswer;
    _consentAnswer = null;
    _consent = null;
    notifyListeners();
    if (answer != null && !answer.isCompleted) answer.complete(join);
  }

  Future<void> _connectBluetooth() async {
    final target = camera;
    if (target == null) return;
    final generation = ++_generation;
    _failure = null;
    _quietRejoin = false;
    _bleGaveUp = false;
    _status = ConnectionStatus.connecting;
    _step = ConnectStep.bluetooth;
    notifyListeners();

    // A disconnect may still be releasing the previous BLE link.
    await _closing;
    if (generation != _generation) return;

    final adapter = await environment.bluetoothState();
    if (generation != _generation) return;
    if (adapter == BleAdapterState.poweredOff) {
      return _fail(
        generation,
        const ConnectFailure(
          ConnectFailureKind.bluetoothOff,
          step: ConnectStep.bluetooth,
        ),
      );
    }
    // Also a denied permission.
    if (adapter == BleAdapterState.unauthorized) {
      return _fail(
        generation,
        const ConnectFailure(
          ConnectFailureKind.bluetoothDenied,
          step: ConnectStep.bluetooth,
        ),
      );
    }

    final session = CameraSession(
      environment,
      consent: WifiConsent(
        ask: (ssid) => _askWifi(generation, target, ssid),
        askAgain: (ssid) => _askWifi(generation, target, ssid, again: true),
        cameraApproved: () => _wifiApproved(target),
        joined: () => cameras.markWifiApproved(target.serial),
      ),
    );
    _session = session;
    _events = session.events.listen((e) => _onEvent(generation, e));
    session.status.addListener(notifyListeners);
    try {
      await session.connectBluetooth(
        deviceId: target.paired.deviceId,
        serial: target.serial,
        saved: target.body,
      );
    } on Object catch (e) {
      if (generation != _generation) return;
      await _endSession();
      return _fail(generation, _failureFor(e, ConnectStep.bluetooth));
    }
    if (generation != _generation) return;
    _status = ConnectionStatus.bluetooth;
    _step = null;
    notifyListeners();
  }

  Future<void> _connectWifiOnly({required bool quiet}) async {
    final target = camera;
    final ssid = target?.wifiSsid;
    final passphrase = target?.wifiPassphrase;
    if (target == null || ssid == null || passphrase == null) return;
    final generation = ++_generation;
    final run = ++_wifiRun;
    bool stale() => generation != _generation || run != _wifiRun;
    _failure = null;
    _unusedWifiLeft = null;
    _quietRejoin = quiet;
    _bleGaveUp = false;
    _status = ConnectionStatus.connecting;
    _step = ConnectStep.wifi;
    notifyListeners();

    await _closing;
    if (stale()) return;

    final session = CameraSession(
      environment,
      consent: WifiConsent(
        ask: (s) => _askWifi(generation, target, s),
        askAgain: (s) => _askWifi(generation, target, s, again: true),
        cameraApproved: () => _wifiApproved(target),
        joined: () => cameras.markWifiApproved(target.serial),
      ),
    );
    _session = session;
    _events = session.events.listen((e) => _onEvent(generation, e));
    session.status.addListener(notifyListeners);
    try {
      await session.connectWifi(
        ssid: ssid,
        passphrase: passphrase,
        serial: target.serial,
        saved: target.body,
      );
    } on Object catch (e) {
      if (stale()) return;
      await _endSession();
      if (stale()) return;
      return _wifiOnlyFailed(generation, _failureFor(e, ConnectStep.wifi));
    }
    if (stale()) return;
    final firmware = session.firmwareRevision;
    if (firmware != null) {
      unawaited(cameras.recordFirmware(target.serial, firmware));
    }
    _status = ConnectionStatus.connected;
    _step = null;
    _quietRejoin = false;
    _redials = 0;
    notifyListeners();
    _wifiUp.add(null);
  }

  void _wifiOnlyFailed(int generation, ConnectFailure failure) {
    if (generation != _generation) return;
    final redial = failure.kind.passingWifi && (_quietRejoin || !_foreground);
    if (redial && _scheduleRedial()) return;
    _failure = failure;
    _step = null;
    _quietRejoin = false;
    _status = ConnectionStatus.failed;
    notifyListeners();
  }

  /// A join that fails is under way for at least this long: a camera that
  /// refuses answers within 50 ms, and the page would only flicker when the
  /// user tries again \[design\].
  static const _shortestJoin = Duration(milliseconds: 700);

  Future<void> _startWifi({required bool quiet}) async {
    final session = _session;
    if (session == null) return;
    final started = clock.now();
    final generation = _generation;
    final run = ++_wifiRun;
    bool stale() => generation != _generation || run != _wifiRun;
    _failure = null;
    _unusedWifiLeft = null;
    _offlineQuestion = false;
    _quietRejoin = quiet;
    _status = ConnectionStatus.connecting;
    _step = ConnectStep.wifi;
    notifyListeners();

    // A lost link is still being released before the rejoin.
    await _stoppingWifi;
    if (stale()) return;
    try {
      await session.startWifi();
    } on Object catch (e) {
      if (stale()) return;
      final left = _shortestJoin - clock.now().difference(started);
      if (!quiet && left > Duration.zero) {
        await Future<void>.delayed(left);
        if (stale()) return;
      }
      return _wifiFailed(_failureFor(e, ConnectStep.wifi));
    }
    if (stale()) return;
    _status = ConnectionStatus.connected;
    _step = null;
    _quietRejoin = false;
    _redials = 0;
    notifyListeners();
    _wifiUp.add(null);
  }

  /// Ends the session or cancels an attempt, leaving the camera's Wi-Fi
  /// with its Bluetooth. The state goes offline at once so a [connect]
  /// issued in the same tick (switching cameras) starts a new attempt
  /// instead of seeing the old one. Completes once every session close still
  /// running has finished.
  Future<void> disconnect() {
    _generation++;
    _wifiRun++;
    _wifiWanted = false;
    _forgetOfflineAnswer();
    _cancelRedial();
    _tab = null;
    _status = ConnectionStatus.offline;
    _step = null;
    _quietRejoin = false;
    _failure = null;
    _unusedWifiLeft = null;
    _declineConsent();
    final closing = _endSession();
    notifyListeners();
    return closing;
  }

  void dismissFailure() {
    if (_failure == null) return;
    if (_status == ConnectionStatus.failed) _status = ConnectionStatus.offline;
    _failure = null;
    notifyListeners();
  }

  bool _wifiApproved(SavedCamera target) =>
      cameras.cameras.any((c) => c.serial == target.serial && c.wifiApproved);

  Future<bool> _askWifi(
    int generation,
    SavedCamera target,
    String ssid, {
    bool again = false,
  }) {
    if (!askBeforeWifiJoin) return Future.syncValue(!again);
    if (!again && _wifiApproved(target)) return Future.syncValue(true);
    if (generation != _generation) return Future.syncValue(false);
    _declineConsent();
    final answer = _consentAnswer = Completer<bool>();
    _consent = WifiConsentRequest(
      ssid: ssid,
      cameraName: target.name,
      again: again,
    );
    notifyListeners();
    return answer.future;
  }

  void _declineConsent() {
    final answer = _consentAnswer;
    _consentAnswer = null;
    _consent = null;
    if (answer != null && !answer.isCompleted) answer.complete(false);
  }

  void _onEvent(int generation, GrSessionEvent e) {
    if (generation != _generation) return;
    if (_failure?.kind == ConnectFailureKind.cameraOff && !cameraOff) {
      // On again: no join was asked for, so a page that needs the Wi-Fi gets
      // it back here.
      _failure = null;
      if (wifiNeeded) unawaited(joinWifi(byUser: false));
    }
    switch (e.kind) {
      case 'ble.ready' || 'connected':
        // A firmware update shows on the next link.
        final firmware = _session?.firmwareRevision;
        final serial = camera?.serial;
        if (firmware != null && serial != null) {
          unawaited(cameras.recordFirmware(serial, firmware));
        }
      case 'ble.gaveUp' || 'ble.needsPairing':
        _bleGaveUp = true;
        // Wi-Fi in use carries on without Bluetooth, and the link is dealt
        // with when the Wi-Fi is left: at once when nothing uses it.
        if (_status == ConnectionStatus.connected && !wifiNeeded) {
          unawaited(
            _leaveWifi(
              reason: WifiStopReason.bluetoothLost,
              powerOff: _tab == null,
            ),
          );
          return;
        }
        // Nothing reaches the camera now, also when a Wi-Fi start (or a
        // rejoin still to come) waits for the link, so the session ends.
        final awaitingLink =
            _status == ConnectionStatus.connecting &&
            _session?.phase == GrSessionPhase.bluetooth;
        if (_status == ConnectionStatus.bluetooth || awaitingLink) {
          _wifiRun++;
          _cancelRedial();
          unawaited(_endSession());
          return _fail(
            generation,
            ConnectFailure(
              e.kind == 'ble.needsPairing'
                  ? ConnectFailureKind.needsPairing
                  : ConnectFailureKind.unreachable,
              step: ConnectStep.bluetooth,
              loss: ConnectLoss.bluetooth,
            ),
          );
        }
      case 'wifi.lost'
          when _status == ConnectionStatus.connected && !wifiNeeded:
        unawaited(
          _leaveWifi(
            reason: WifiStopReason.lostUnneeded,
            powerOff: _tab == null,
          ),
        );
        return;
      case 'recovery.done' when _status == ConnectionStatus.connected:
        notifyListeners();
        _wifiUp.add(null);
        return;
      case 'recovery.gaveUp':
        return _wifiGaveUp(
          wifiOnly: e.fields['wifiOnly'] == true,
          noBle: e.fields['noBle'] == true,
          cameraOff: e.fields['cameraOff'] == true,
          declined: e.fields['declined'] == true,
          vpnSuspected: e.fields['vpnSuspected'] == true,
          unavailable: WifiUnavailable.values
              .asNameMap()[e.fields['wifiUnavailable']],
        );
    }
    notifyListeners();
  }

  /// The session could not get the camera's Wi-Fi back, or left it because
  /// the camera turned off ([cameraOff]). Without Bluetooth either ([noBle])
  /// the camera is gone (out of range, or its battery pulled) and the
  /// session ends; otherwise the pages stay on Bluetooth and say why.
  ///
  /// A loss in the background is instead joined again on return, as the OS
  /// only joins camera networks for the app in front; not when the user
  /// declined, nor for a camera that is off, which joining would turn on, nor
  /// where joining again can't help ([unavailable]).
  void _wifiGaveUp({
    required bool wifiOnly,
    required bool noBle,
    required bool cameraOff,
    required bool declined,
    required bool vpnSuspected,
    required WifiUnavailable? unavailable,
  }) {
    final session = _session;
    if (session == null || _status != ConnectionStatus.connected) return;
    _wifiRun++;
    _step = null;
    _quietRejoin = false;
    if (wifiOnly) {
      unawaited(_endSession());
      final redial = !declined && unavailable == null && !_foreground;
      if (redial && _scheduleRedial()) return;
      _status = ConnectionStatus.failed;
      _failure = declined
          ? const ConnectFailure(
              ConnectFailureKind.wifiDeclined,
              step: ConnectStep.wifi,
            )
          : ConnectFailure(
              _wifiFailureKind(
                unavailable: unavailable,
                vpnSuspected: vpnSuspected,
              ),
              step: ConnectStep.wifi,
              loss: ConnectLoss.wifi,
            );
      notifyListeners();
      return;
    }
    if (noBle || _bleGaveUp) {
      _failure = const ConnectFailure(
        ConnectFailureKind.unreachable,
        step: ConnectStep.bluetooth,
        loss: ConnectLoss.camera,
      );
      unawaited(_relinkLater());
      return;
    }
    // Open pages keep a camera the app turned on on for Shoot, until
    // [closeCamera]; with none open it is turned off now. A rejoin waits for
    // this.
    _stoppingWifi = session.stopWifi(
      reason: WifiStopReason.recoveryGaveUp,
      powerOffIfWoken: _tab == null,
    );
    final rejoinOnReturn =
        !cameraOff && !declined && unavailable == null && !_foreground;
    if (rejoinOnReturn && _scheduleRedial()) return;
    _status = ConnectionStatus.bluetooth;
    _failure = cameraOff
        ? const ConnectFailure(
            ConnectFailureKind.cameraOff,
            step: ConnectStep.wifi,
          )
        : declined
        ? const ConnectFailure(
            ConnectFailureKind.wifiDeclined,
            step: ConnectStep.wifi,
          )
        : ConnectFailure(
            _wifiFailureKind(
              unavailable: unavailable,
              vpnSuspected: vpnSuspected,
            ),
            step: ConnectStep.wifi,
            loss: ConnectLoss.wifi,
          );
    notifyListeners();
  }

  ConnectFailure _failureFor(Object error, ConnectStep step) {
    final kind = switch (error) {
      GrSessionException(needsPairing: true) => ConnectFailureKind.needsPairing,
      GrSessionException(wifiDeclined: true) => ConnectFailureKind.wifiDeclined,
      _ when step == ConnectStep.bluetooth => ConnectFailureKind.unreachable,
      GrSessionException(:final wifiUnavailable, :final wifiVpnSuspected) =>
        _wifiFailureKind(
          unavailable: wifiUnavailable,
          vpnSuspected: wifiVpnSuspected,
        ),
      _ => ConnectFailureKind.wifi,
    };
    return ConnectFailure(kind, step: step, cause: error);
  }

  ConnectFailureKind _wifiFailureKind({
    required WifiUnavailable? unavailable,
    required bool vpnSuspected,
  }) => switch (unavailable) {
    WifiUnavailable.off => ConnectFailureKind.wifiOff,
    WifiUnavailable.missing => ConnectFailureKind.wifiMissing,
    WifiUnavailable.refused => ConnectFailureKind.wifiRefused,
    WifiUnavailable.movieMode => ConnectFailureKind.wifiMovieMode,
    null when environment.computerNetwork.value?.addressConflict ?? false =>
      ConnectFailureKind.wifiAddressConflict,
    null when vpnSuspected => ConnectFailureKind.wifiVpn,
    null => ConnectFailureKind.wifi,
  };

  /// Tries again quietly when the join failed because the app was in the
  /// background (or a quiet retry failed again); otherwise shows [failure]
  /// next to the Bluetooth link.
  void _wifiFailed(ConnectFailure failure) {
    final wifi = failure.kind.passingWifi;
    final transient = wifi || failure.kind == ConnectFailureKind.unreachable;
    final redial = transient && (_quietRejoin || (!_foreground && wifi));
    if (redial && _scheduleRedial()) return;
    _failure = failure;
    _step = null;
    _quietRejoin = false;
    _status = ConnectionStatus.bluetooth;
    notifyListeners();
    if (_bleGaveUp) unawaited(_relinkLater());
  }

  /// Bluetooth went for good while Wi-Fi was in use: end the session so the
  /// camera can be linked again.
  Future<void> _relinkLater() async {
    _generation++;
    _tab = null;
    _forgetOfflineAnswer();
    _status = ConnectionStatus.failed;
    _failure ??= const ConnectFailure(
      ConnectFailureKind.unreachable,
      step: ConnectStep.bluetooth,
      loss: ConnectLoss.bluetooth,
    );
    notifyListeners();
    await _endSession();
  }

  /// Shows a quiet rejoin as pending; false when the tries are used up.
  bool _scheduleRedial() {
    if (_foreground && _redials >= redialDelays.length) return false;
    final generation = _generation;
    _status = ConnectionStatus.connecting;
    _step = ConnectStep.wifi;
    _quietRejoin = true;
    _failure = null;
    notifyListeners();
    if (!_foreground) {
      _redialOnResume = true;
      return true;
    }
    final delay = redialDelays[_redials++];
    _redialTimer = Timer(delay, () {
      _redialTimer = null;
      if (generation != _generation) return;
      if (!_foreground) {
        _redialOnResume = true;
        return;
      }
      unawaited(
        isWifiOnly ? _connectWifiOnly(quiet: true) : _startWifi(quiet: true),
      );
    });
    return true;
  }

  void _cancelRedial() {
    _redialTimer?.cancel();
    _redialTimer = null;
    _redialOnResume = false;
  }

  void _fail(int generation, ConnectFailure failure) {
    if (generation != _generation) return;
    _tab = null;
    _wifiWanted = false;
    _forgetOfflineAnswer();
    _status = ConnectionStatus.failed;
    _failure = failure;
    _step = null;
    _quietRejoin = false;
    notifyListeners();
  }

  Future<void> _closeSession() async {
    final session = _session;
    _session = null;
    _bleGaveUp = false;
    await _events?.cancel();
    _events = null;
    session?.status.removeListener(notifyListeners);
    if (session != null) {
      try {
        // Leaving a camera the app turned on turns it back off, including
        // one whose wake is still in flight.
        await session.close(powerOffIfWoken: true);
      } on Object {
        // Closing a half-open session is best effort.
      }
    }
  }

  /// Adds the close to [_closing] rather than replacing it: a later close
  /// with no session left (a second [disconnect]) must not let the next
  /// attempt reuse a link the first is still releasing.
  Future<void> _endSession() =>
      _closing = Future.wait([_closing, _closeSession()]).then<void>((_) {});

  void _onCamerasChanged() {
    final serial = cameras.current?.serial;
    if (serial == _cameraSerial) return;
    _cameraSerial = serial;
    _failure = null;
    unawaited(disconnect());
  }

  @override
  void dispose() {
    _disposed = true;
    cameras.removeListener(_onCamerasChanged);
    _generation++;
    _cancelRedial();
    _declineConsent();
    unawaited(_closeSession());
    unawaited(_wifiUp.close());
    super.dispose();
  }
}
