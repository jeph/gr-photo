import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/src/connection/domain/camera_error_code.dart';
import 'package:grphoto/src/connection/domain/connection_controller.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';
import 'package:grphoto/src/connection/domain/idle_disconnect.dart';
import 'package:grphoto/src/settings/domain/settings.dart';
import 'package:grphoto/src/shoot/domain/live_view_controller.dart';
import 'package:grphoto/src/shoot/domain/shoot_drive.dart';

enum ShootPower {
  /// Not linked yet, or not asked to turn on yet.
  idle,

  /// Turning on, or switching to shooting (Operation Mode capture).
  waking,

  /// On and in shooting mode.
  ready,

  /// Switched off after it was on; turning it on again is the user's call.
  off,

  /// Turning it on failed; [ShootModel.powerFailure] says why.
  failed,
}

enum ShootPowerFailure {
  bluetoothOff,

  /// The camera refused this phone's bond; only pairing again helps.
  needsPairing,

  linkLost,

  /// The camera did not turn on, or did not answer in time.
  noAnswer;

  /// Classifies the error [CameraRemote.wake] threw.
  static ShootPowerFailure of(Object error) {
    if (error is GrSessionException && error.needsPairing) return needsPairing;
    final cause = error is GrSessionException ? error.cause : error;
    if (cause is! BleException) return noAnswer;
    return switch (cause.code) {
      BleErrorCode.poweredOff => bluetoothOff,
      BleErrorCode.bondRejected || BleErrorCode.unauthorized => needsPairing,
      BleErrorCode.notConnected => linkLost,
      BleErrorCode.timeout ||
      BleErrorCode.notFound ||
      BleErrorCode.gatt ||
      BleErrorCode.transport => noAnswer,
    };
  }
}

/// What the app asked the camera to do from the Shoot tab.
enum ShootRequest {
  /// Release the shutter, or cancel a running self-timer.
  shutter,

  /// Change the drive mode or the self-timer.
  driveMode,
}

/// A [request] the camera did not carry out, for a toast.
final class ShootRefusal {
  const new(this.request, this.code);

  final ShootRequest request;

  /// The error's technical code ([cameraErrorCode]); null when it has none.
  final String? code;
}

/// The Shoot tab's state for one visit to the camera's pages.
///
/// Like GR WORLD's Remote button, showing Shoot turns an off camera on in
/// capture mode, or switches a camera that is on to capture
/// ([CameraRemote.wake]), once per visit.
final class ShootModel extends ChangeNotifier {
  new({
    required this.connection,
    required this.settings,
    required IdleDisconnect idle,
  }) : liveView = LiveViewController(connection: connection, idle: idle) {
    connection.addListener(_sync);
    _sync();
  }

  final ConnectionController connection;
  final SettingsController settings;
  final LiveViewController liveView;

  final _refusals = StreamController<ShootRefusal>.broadcast();

  CameraSession? _session;
  CameraRemote? _remote;
  bool _visible = false;
  bool _disposed = false;
  int _wakeRun = 0;

  /// [joinWifi] waits for the camera to be linked and on.
  bool _joinAsked = false;

  ShootPower _power = ShootPower.idle;
  ShootPowerFailure? _powerFailure;

  Stream<ShootRefusal> get refusals => _refusals.stream;

  ShootPower get power => _power;

  /// Null unless [power] is [ShootPower.failed].
  ShootPowerFailure? get powerFailure => _powerFailure;

  /// Mode dial position, from Shooting Mode.
  BleShootingMode? get exposure => _remote?.exposure;

  /// Battery percent.
  int? get battery => connection.cameraStatus?.battery;

  /// The camera's storages, each with the pictures that fit on it.
  List<CameraStorage> get storages =>
      connection.cameraStatus?.storages ?? const [];

  BleEnumValue<BleDriveMode>? get drive => _remote?.drive;

  /// [drive] split into drive and self-timer; null when unknown or outside
  /// the GR III/IV table.
  (ShootDrive, ShootTimer)? get driveAndTimer => ShootDrive.split(drive?.known);

  /// Whether this camera supports Bluetooth Remote shooting (GR III / GR IV).
  /// Wi-Fi-only cameras (GR II) shoot directly in live view over Wi-Fi.
  bool get supportsRemote => connection.body.supports(CameraFeature.bluetooth);

  /// The camera is taking a picture (Capture Status byte 0 over BLE, or an
  /// HTTP shutter release on GR II).
  bool get capturing =>
      supportsRemote ? (_remote?.capturing ?? false) : liveView.capturing;

  /// When a running self-timer fires, and its full length; null when no
  /// countdown runs (Capture Status byte 1).
  DateTime? get countdownEnds => _remote?.countdownEnds;
  Duration? get countdown => _remote?.countdown;

  /// The shutter can be pressed: on BLE cameras the camera is on in shooting
  /// mode with Bluetooth up; on Wi-Fi-only cameras (GR II) live view is up
  /// and ready to release the HTTP shutter.
  bool get canShoot => supportsRemote
      ? (_power == ShootPower.ready && linked)
      : liveView.canShoot;

  /// Whether [setTimer] can change the self-timer now: the current drive has
  /// one ([ShootDrive.hasTimer]) as far as it is known.
  bool get canSetTimer => canShoot && (driveAndTimer?.$1.hasTimer ?? true);

  bool get linked => connection.bleLinked;

  ShootMode get mode =>
      supportsRemote ? settings.shootMode : ShootMode.liveView;
  set mode(ShootMode value) {
    if (!supportsRemote) return;
    if (settings.shootMode == value) return;
    settings.shootMode = value;
    // Live view was left: the pictures taken in it are those of that
    // visit only.
    if (value != ShootMode.liveView) liveView.forgetShots();
    _updateLiveView();
    // Back to Remote stops a join still under way; Wi-Fi that is up stays up
    // for the next page that needs it.
    if (value == ShootMode.remote && _visible) {
      unawaited(connection.cancelWifiJoin());
    }
    notifyListeners();
  }

  /// Whether the Shoot tab is showing. Showing it turns the camera on (once
  /// per visit) and watches its readouts; hiding it stops watching them and
  /// stops live view.
  bool get visible => _visible;
  set visible(bool value) {
    if (_visible == value) return;
    _visible = value;
    _updateRemote();
    _updateLiveView();
    _sync();
  }

  /// Turns the camera on again after it was switched off, or after a
  /// failed attempt.
  void turnOn() {
    if (_power != ShootPower.off && _power != ShootPower.failed) return;
    _power = ShootPower.idle;
    _powerFailure = null;
    _sync();
  }

  /// Joins the camera's Wi-Fi for live view because the user asks for it: once
  /// the camera is linked and on, unless that fails or live view is left first.
  void joinWifi() {
    _joinAsked = mode == ShootMode.liveView;
    _updateLiveView();
  }

  /// Releases the shutter, or cancels a running self-timer. On Wi-Fi-only
  /// cameras (GR II), sends the HTTP shutter command through [liveView].
  Future<void> shutter() async {
    if (!supportsRemote) {
      if (!liveView.canShoot) return;
      try {
        await liveView.shoot();
      } on Object catch (e) {
        _refuse(ShootRequest.shutter, e);
      }
      return;
    }
    final remote = _remote;
    if (!canShoot || remote == null) return;
    try {
      await remote.shutter();
    } on Object catch (e) {
      _refuse(ShootRequest.shutter, e);
    }
  }

  /// Fires the shutter for a key that stands for it, if it can be pressed now.
  /// False when the key is not Shoot's: another tab shows, or the viewer of
  /// live view's pictures, where a movie plays, lies over live view.
  bool shutterKeyPressed() {
    if (!_visible || liveView.covered) return false;
    if (canShoot) unawaited(shutter());
    return true;
  }

  Future<void> setTimer(ShootTimer timer) {
    final drive = driveAndTimer?.$1 ?? ShootDrive.single;
    return _setDrive(drive.withTimer(timer));
  }

  /// Sets the drive, keeping the self-timer where the drive has one.
  Future<void> setDrive(ShootDrive drive) {
    final timer = driveAndTimer?.$2 ?? ShootTimer.off;
    return _setDrive(drive.withTimer(timer));
  }

  Future<void> _setDrive(BleDriveMode mode) async {
    final remote = _remote;
    if (remote == null) return;
    try {
      await remote.setDriveMode(mode);
    } on Object catch (e) {
      _refuse(ShootRequest.driveMode, e);
    }
  }

  void _refuse(ShootRequest request, Object error) {
    if (_disposed) return;
    _refusals.add(ShootRefusal(request, cameraErrorCode(error)));
  }

  void _sync() {
    if (_disposed) return;
    final session = connection.cameraSession;
    if (!identical(session, _session)) _attach(session);
    final remote = _remote;
    if (!supportsRemote) {
      _updateLiveView();
      notifyListeners();
      return;
    }
    if (_power == ShootPower.ready && connection.cameraOff) {
      // Switched off with its power button, or by the session after a
      // failed Wi-Fi recovery.
      _power = ShootPower.off;
      _updateRemote();
      remote?.cameraSwitchedOff();
    }
    if (_visible &&
        remote != null &&
        connection.canWake &&
        _power == ShootPower.idle) {
      unawaited(_wake(remote));
    }
    _updateLiveView();
    notifyListeners();
  }

  /// A new session (or none): everything learned about the camera is gone.
  void _attach(CameraSession? session) {
    _session = session;
    _wakeRun++;
    _remote
      ?..removeListener(_onRemote)
      ..watching = false;
    _remote = supportsRemote ? session?.remote : null;
    _remote?.addListener(_onRemote);
    _power = ShootPower.idle;
    _powerFailure = null;
  }

  void _onRemote() {
    if (!_disposed) notifyListeners();
  }

  Future<void> _wake(CameraRemote remote) async {
    final run = ++_wakeRun;
    _power = ShootPower.waking;
    _powerFailure = null;
    notifyListeners();
    try {
      await remote.wake();
    } on Object catch (e) {
      if (_disposed || run != _wakeRun) return;
      _power = ShootPower.failed;
      _powerFailure = ShootPowerFailure.of(e);
      _joinAsked = false;
      notifyListeners();
      return;
    }
    if (_disposed || run != _wakeRun) return;
    _power = ShootPower.ready;
    _updateRemote();
    _updateLiveView();
    notifyListeners();
  }

  void _updateRemote() {
    _remote?.watching = _visible && _power == ShootPower.ready;
  }

  /// Live view waits for the camera to be on in shooting mode: the wake and a
  /// Wi-Fi join must not overlap. It stops while the app is not in front
  /// ([ConnectionController.foreground]) and starts again on return
  /// \[design\]: the tab still counts as showing then, and the camera would go
  /// on sending a picture nobody sees for as long as the app's process runs.
  void _updateLiveView() {
    final showing =
        _visible && connection.foreground && mode == ShootMode.liveView;
    liveView.wanted =
        showing && (!supportsRemote || _power == ShootPower.ready);
    final gone = switch (connection.status) {
      ConnectionStatus.offline || ConnectionStatus.failed => true,
      ConnectionStatus.connecting ||
      ConnectionStatus.bluetooth ||
      ConnectionStatus.connected => false,
    };
    if (!showing || gone) _joinAsked = false;
    if (!_joinAsked || !liveView.wanted) return;
    _joinAsked = false;
    liveView.retryJoin();
  }

  @override
  void dispose() {
    _disposed = true;
    connection.removeListener(_sync);
    _remote
      ?..removeListener(_onRemote)
      ..watching = false;
    liveView.dispose();
    unawaited(_refusals.close());
    super.dispose();
  }
}
