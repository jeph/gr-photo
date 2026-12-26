import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/src/cameras/domain/camera_store.dart';
import 'package:grphoto/src/cameras/domain/saved_camera.dart';
import 'package:grphoto/src/connection/domain/connection_controller.dart';
import 'package:grphoto/src/geotag/domain/download_geotagger.dart';
import 'package:grphoto/src/geotag/domain/geotag_need.dart';
import 'package:grphoto/src/geotag/domain/geotag_notice_text.dart';
import 'package:grphoto/src/geotag/domain/location_history.dart';
import 'package:grphoto/src/geotag/domain/photo_location.dart';
import 'package:grphoto/src/settings/domain/settings.dart';

/// Geotagging as the app runs it. Live geotagging carries on with the app
/// not on screen, so everything here is driven by listeners and streams
/// rather than widgets.
///
/// **Live geotagging**, per camera (`SavedCamera.liveGeotagging`): the
/// camera layer sends the phone's location to a camera that is on
/// ([CameraGeotagging]), from when GR Photo is opened and has linked the
/// camera. Nothing starts GR Photo for a camera that is switched on while
/// the app is not running \[design\]: that was tried and did not start it
/// (research/protocol/geotagging.md §6.3).
///
/// **Background geotagging**, per camera
/// (`SavedCamera.backgroundGeotagging`): while it is on for any paired
/// camera the phone records where it is by itself
/// ([PhoneLocation.setHistory]), and this controller moves those positions,
/// and the ones live geotagging takes, into the [history] that [geotagger]
/// matches downloaded photos against. A permission reduced later leaves the
/// setting on: [backgroundPausedBy] says what is missing, and recording
/// resumes by itself when it is back.
final class GeotagController extends ChangeNotifier {
  /// Follows its sources from now on; [start] then puts the phone in line
  /// with the cameras' settings.
  new({
    required this.connection,
    required this.cameras,
    required this.settings,
    required this.history,
    required this._photos,
    required this._location,
    required this._noticeText,
  }) {
    _listen();
  }

  /// How long a recorded position is kept: a photo downloaded later than
  /// this after it was taken gets no location from the history. \[design\]
  static const historyKept = Duration(days: 90);

  final ConnectionController connection;

  final CameraStore cameras;

  /// Followed for the app's language, for the phone's notice.
  final SettingsController settings;

  final LocationHistory history;

  final PhotoLocation _photos;
  final PhoneLocation _location;
  final GeotagNoticeText _noticeText;

  /// The download engine runs [DownloadGeotagger.tag] before it saves a
  /// shot. Positions the phone recorded meanwhile are taken over first.
  late final DownloadGeotagger geotagger = DownloadGeotagger(
    history: history,
    photos: _photos,
    enabled: (serial) => _camera(serial)?.backgroundGeotagging ?? false,
    beforeMatch: drainHistory,
    log: (line) => debugPrint(line),
  );

  final List<StreamSubscription<void>> _phone = [];
  LocationAccess _access = LocationAccess.none;

  /// The phone leaves GR Photo alone while it runs off screen, as it
  /// answered last ([PhoneLocation.backgroundUnrestricted]).
  bool _unrestricted = true;

  CameraSession? _session;
  CameraGeotagging? _geotagging;

  /// Serial number of [_session]'s camera.
  String? _sessionSerial;
  StreamSubscription<LocationFix>? _fixes;
  StreamSubscription<bool>? _written;

  /// What [_geotagging] was configured with last, so that it is told again
  /// only when something changed.
  Object? _configured;

  /// What the phone was last told about recording, and that call.
  bool? _recording;
  Future<void> _historySet = Future.value();

  /// Every history job so far; the next one runs after them.
  Future<void> _historyJobs = Future.value();

  bool _disposed = false;

  /// As the phone reported it last.
  LocationAccess get access => _access;

  /// Whether the current camera can be sent a location at all.
  bool get supported => connection.body.supports(CameraFeature.geotagging);

  /// Whether [camera] can be sent a location at all: for the current
  /// camera by what its link read, for another by what was saved.
  bool supports(SavedCamera camera) =>
      _isCurrent(camera) ? supported : camera.supportsGeotagging;

  /// [statusOf] the current camera; [GeotagStatus.unsupported] without one.
  GeotagStatus get status {
    final camera = connection.camera;
    return camera == null ? GeotagStatus.unsupported : statusOf(camera);
  }

  /// What live geotagging is doing for [camera]: the session's own word
  /// where it has one, otherwise what the setting and the phone's access
  /// make of it.
  GeotagStatus statusOf(SavedCamera camera) {
    if (!supports(camera)) return GeotagStatus.unsupported;
    if (!camera.liveGeotagging) return GeotagStatus.off;
    final status = _isCurrent(camera) ? _geotagging?.status : null;
    // No session, or one that has not taken the setting in yet.
    if (status == null || status == GeotagStatus.off) {
      return switch (_liveNeed(_access)) {
        GeotagNeed.phoneLocation => GeotagStatus.locationOff,
        GeotagNeed.permission => GeotagStatus.permissionDenied,
        GeotagNeed.precise => GeotagStatus.preciseNeeded,
        _ => GeotagStatus.waitingForCamera,
      };
    }
    final needsCameraOn = switch (status) {
      GeotagStatus.offOnCamera ||
      GeotagStatus.waitingForLocation ||
      GeotagStatus.sending => true,
      _ => false,
    };
    // A session that let go of a camera that is off holds no link to send
    // over, whatever the camera still holds.
    return needsCameraOn && connection.parked
        ? GeotagStatus.waitingForCamera
        : status;
  }

  bool _isCurrent(SavedCamera camera) =>
      camera.serial == connection.camera?.serial;

  /// What the phone has to allow before [status] can move on; null for none.
  static GeotagNeed? needOf(GeotagStatus status) => switch (status) {
    GeotagStatus.permissionDenied => GeotagNeed.permission,
    GeotagStatus.preciseNeeded => GeotagNeed.precise,
    GeotagStatus.locationOff => GeotagNeed.phoneLocation,
    _ => null,
  };

  /// The phone may stop GR Photo while the screen is off, a camera with
  /// live geotagging on or not: a camera switched on then is linked only
  /// once the screen is on again (observed on an Android phone whose maker
  /// freezes apps, research/protocol/geotagging.md §6.5). Never true on iOS.
  bool get backgroundRestricted => !_unrestricted;

  /// Recording the location history takes this.
  bool get locationAlways => _access.permission == LocationPermission.always;

  /// What keeps background geotagging from recording while it is on for
  /// [camera]; null while it records, and while it is off.
  GeotagNeed? backgroundPausedBy(SavedCamera camera) =>
      camera.backgroundGeotagging ? _alwaysNeed(_access) : null;

  /// The phone is to record where it is.
  bool get _backgroundWanted =>
      cameras.cameras.any((camera) => camera.backgroundGeotagging);

  /// Turns live geotagging on for [serial]'s camera, asking for the phone's
  /// location first where the phone still asks. Returns null when it is
  /// on, else what the phone lacks. The camera's Store Location Info is
  /// turned on as soon as the camera is on and linked.
  ///
  /// A phone that may stop GR Photo with the screen off
  /// ([backgroundRestricted]) then asks whether it may leave it alone; live
  /// geotagging is on whatever the answer.
  Future<GeotagNeed?> turnLiveOn(String serial) async {
    final need = _liveNeed(await _ask(_location.requestWhileInUse));
    if (need != null) return need;
    await _saved(cameras.setLiveGeotagging(serial, on: true));
    await allowBackground();
    return null;
  }

  /// Asks the user to exempt GR Photo from [backgroundRestricted].
  Future<void> allowBackground() =>
      _readUnrestricted(_location.requestBackgroundUnrestricted);

  /// Once the camera is on and linked, its Store Location Info is turned
  /// off, which clears the location it holds.
  Future<void> turnLiveOff(String serial) =>
      _saved(cameras.setLiveGeotagging(serial, on: false));

  /// Background geotagging keeps the camera's clock on the phone's time
  /// whatever this says ([SavedCamera.keepsClock]).
  Future<void> setSyncClock(String serial, {required bool on}) =>
      _saved(cameras.setSyncClock(serial, on: on));

  /// Writes Store Location Info on, after the user turned it off in the
  /// camera's menu ([GeotagStatus.offOnCamera]).
  Future<void> turnOnStoreLocationInfo() async {
    final geotagging = _geotagging;
    if (geotagging == null) return;
    await _guard<void>(
      'turning on Store Location Info',
      geotagging.turnOnStoreLocationInfo,
      null,
    );
  }

  /// Turns background geotagging on for [serial]'s camera: asks for the
  /// phone's location while GR Photo is in use, which the phone wants
  /// granted first, then for location at all times. Without that it stays
  /// off, and the result says what the phone lacks.
  ///
  /// Where the phone opens its settings for that
  /// ([PhoneLocation.alwaysSettingsChoice]), [explainSettings] first tells
  /// the user why and which choice to make. When it answers false the
  /// settings stay closed and the result is null: the user knows what is
  /// missing.
  Future<GeotagNeed?> turnBackgroundOn(
    String serial, {
    required Future<bool> Function(String choice) explainSettings,
  }) async {
    final need = _liveNeed(await _ask(_location.requestWhileInUse));
    if (need != null) return need;
    if (!locationAlways) {
      final choice = await _guard(
        'reading the settings choice',
        _location.alwaysSettingsChoice,
        null,
      );
      if (choice != null && !await explainSettings(choice)) return null;
      await _ask(_location.requestAlways);
    }
    if (!locationAlways) return GeotagNeed.always;
    await _saved(cameras.setBackgroundGeotagging(serial, on: true));
    await _setHistory();
    return null;
  }

  /// The phone stops recording where it is once no camera has background
  /// geotagging on; what it recorded stays in the [history] until it runs
  /// out ([historyKept]) or is deleted ([deleteHistory]).
  Future<void> turnBackgroundOff(String serial) async {
    await _saved(cameras.setBackgroundGeotagging(serial, on: false));
    await _setHistory();
  }

  /// Deletes every recorded position: the [history], and what the phone
  /// recorded and has not handed over yet. False when some of it could
  /// not be deleted.
  Future<bool> deleteHistory() async {
    var deleted = false;
    await _historyJob(() async {
      await _location.takeHistory();
      await history.clear();
      deleted = true;
    });
    return deleted;
  }

  /// Moves the positions the phone recorded by itself into the [history].
  /// Never fails: a failure goes to the debug log.
  Future<void> drainHistory() => _historyJob(() async {
    final fixes = await _location.takeHistory();
    if (fixes.isEmpty) return;
    await history.add(fixes);
  });

  /// The position background geotagging gives a photo [serial]'s camera
  /// took at [taken], the camera's clock read as local time. Null while
  /// background geotagging is off for the camera, and when the [history]
  /// has none for that time ([LocationHistory.nearest]). Positions the phone
  /// recorded meanwhile are taken over first.
  Future<LocationFix?> backgroundPlace(String serial, DateTime taken) async {
    if (!(_camera(serial)?.backgroundGeotagging ?? false)) return null;
    await drainHistory();
    return await history.nearest(taken.toUtc());
  }

  /// Turns live geotagging off for the camera whose Stop was pressed on a
  /// notice that had outlived the app.
  Future<void> _applyRunStop() async {
    final serial = await _guard<String?>(
      'taking a Stop',
      _location.takeRunStop,
      null,
    );
    if (serial == null || !(_camera(serial)?.liveGeotagging ?? false)) return;
    await turnLiveOff(serial);
  }

  Future<void> openSettings(GeotagNeed need) async {
    await _guard<void>(
      'opening the settings',
      () => _location.openSettings(need.settingsPage),
      null,
    );
  }

  void _listen() {
    connection.addListener(_onConnection);
    cameras.addListener(_onCameras);
    settings.addListener(_onSettings);
    _phone
      ..add(_location.accessChanges.listen(_onAccess))
      ..add(_location.historyPending.listen((_) => unawaited(drainHistory())))
      ..add(_location.runStopPending.listen((_) => unawaited(_applyRunStop())));
  }

  /// Reads where the phone stands and puts its recording in line with the
  /// cameras' settings. Called once, when the app's other models exist.
  Future<void> start() async {
    _access = await _guard('reading the access', _location.access, _access);
    await _readUnrestricted(_location.backgroundUnrestricted);
    // The cameras file decides, also after a restore that kept only one
    // of the two.
    await _setHistory(again: true);
    unawaited(drainHistory());
    // Before a session can hold a run for the camera that was stopped.
    await _applyRunStop();
    _onConnection();
  }

  void _onConnection() {
    if (_disposed) return;
    final session = connection.cameraSession;
    if (!identical(session, _session)) _attach(session);
    notifyListeners();
  }

  void _onCameras() {
    if (_disposed) return;
    _configure();
    unawaited(_setHistory());
    notifyListeners();
  }

  void _onSettings() {
    if (_disposed) return;
    // The notice follows the language.
    _configure();
    notifyListeners();
  }

  void _onAccess(LocationAccess access) {
    if (_disposed) return;
    final regained =
        access.permission == LocationPermission.always && !locationAlways;
    _access = access;
    notifyListeners();
    // Back from the phone's settings, where this is allowed too.
    unawaited(_readUnrestricted(_location.backgroundUnrestricted));
    if (!regained || !_backgroundWanted) return;
    unawaited(_setHistory(again: true));
    unawaited(drainHistory());
  }

  static const _liveHistoryEvery = Duration(seconds: 15);

  DateTime? _liveHistoryAt;

  void _attach(CameraSession? session) {
    _geotagging?.removeListener(_onGeotagging);
    unawaited(_fixes?.cancel());
    unawaited(_written?.cancel());
    _fixes = null;
    _written = null;
    _configured = null;
    _session = session;
    _sessionSerial = session == null ? null : connection.camera?.serial;
    final geotagging = _geotagging = session?.geotagging;
    if (geotagging == null) return;
    geotagging.addListener(_onGeotagging);
    _fixes = geotagging.fixes.listen(_onFix);
    _written = geotagging.storeLocationInfoWritten.listen(
      _onStoreLocationInfoWritten,
    );
    _configure();
  }

  void _onGeotagging() {
    if (!_disposed) notifyListeners();
  }

  void _configure() {
    final geotagging = _geotagging;
    final camera = _camera(_sessionSerial);
    if (geotagging == null || camera == null) return;
    final serial = camera.serial;
    final configured = (
      session: _session,
      live: camera.liveGeotagging,
      syncClock: camera.keepsClock,
      pending: camera.storeLocationInfoPending,
      name: camera.name,
      language: _noticeText.language,
    );
    if (configured == _configured) return;
    _configured = configured;
    geotagging.configure(
      GeotagSettings(
        live: camera.liveGeotagging,
        syncClock: camera.keepsClock,
        storeLocationInfoPending: camera.storeLocationInfoPending,
      ),
      notice: (status) => _noticeText.notice(
        serial: serial,
        cameraName: _camera(serial)?.name ?? camera.name,
        status: status,
      ),
      onStopped: () => turnLiveOff(serial),
    );
  }

  void _onStoreLocationInfoWritten(bool written) {
    final serial = _sessionSerial;
    if (serial == null) return;
    unawaited(
      _saved(cameras.storeLocationInfoWritten(serial, written: written)),
    );
  }

  /// Keeps a position live geotagging took, for the photos the camera does
  /// not tag. The phone takes about one a second while the camera is on;
  /// one every [_liveHistoryEvery] matches a photo well enough and keeps the
  /// history small.
  void _onFix(LocationFix fix) {
    if (!_backgroundWanted) return;
    final last = _liveHistoryAt;
    if (last != null && fix.time.difference(last).abs() < _liveHistoryEvery) {
      return;
    }
    _liveHistoryAt = fix.time;
    unawaited(_historyJob(() => history.add([fix])));
  }

  /// Puts the phone's own recording in line with the cameras' settings,
  /// telling it only when that changed, or [again]. Without location at all
  /// times it records nothing, and is asked again when that comes back
  /// ([_onAccess]).
  Future<void> _setHistory({bool again = false}) {
    final enabled = _backgroundWanted;
    if (!again && enabled == _recording) return _historySet;
    _recording = enabled;
    return _historySet = _guard<void>(
      'switching the location history',
      () => _location.setHistory(enabled: enabled),
      null,
    );
  }

  /// Runs [job] after every history job before it, so the phone's
  /// positions are taken over in order and a deletion misses none. The
  /// returned future never fails.
  Future<void> _historyJob(Future<void> Function() job) =>
      _historyJobs = _historyJobs.then((_) => job()).catchError((Object e) {
        debugPrint('Geotagging: location history: $e');
      });

  Future<LocationAccess> _ask(Future<LocationAccess> Function() request) async {
    final access = await _guard('asking for location', request, _access);
    if (_disposed || access == _access) return access;
    _access = access;
    notifyListeners();
    return access;
  }

  Future<void> _readUnrestricted(Future<bool> Function() read) async {
    final unrestricted = await _guard(
      'reading the background restriction',
      read,
      _unrestricted,
    );
    if (_disposed || unrestricted == _unrestricted) return;
    _unrestricted = unrestricted;
    notifyListeners();
  }

  /// [call]'s result, or [fallback] when the platform fails it (also a
  /// platform without the channel).
  Future<T> _guard<T>(
    String what,
    Future<T> Function() call,
    T fallback,
  ) async {
    try {
      return await call();
    } on Object catch (e) {
      debugPrint('Geotagging: $what failed: $e');
      return fallback;
    }
  }

  /// Waits for a change of the paired cameras to be on disk. A failed
  /// write is reported by the store and made up for by its next one.
  Future<void> _saved(Future<void> write) async {
    try {
      await write;
    } on Exception {
      return;
    }
  }

  SavedCamera? _camera(String? serial) => serial == null
      ? null
      : cameras.cameras.where((c) => c.serial == serial).firstOrNull;

  static GeotagNeed? _liveNeed(LocationAccess access) {
    // iOS reports no permission at all while location is off for the
    // phone, so that comes first.
    if (!access.serviceOn) return GeotagNeed.phoneLocation;
    if (access.permission == LocationPermission.denied) {
      return GeotagNeed.permission;
    }
    return access.precise ? null : GeotagNeed.precise;
  }

  static GeotagNeed? _alwaysNeed(LocationAccess access) =>
      _liveNeed(access) ??
      (access.permission == LocationPermission.always
          ? null
          : GeotagNeed.always);

  @override
  void dispose() {
    _disposed = true;
    connection.removeListener(_onConnection);
    cameras.removeListener(_onCameras);
    settings.removeListener(_onSettings);
    _geotagging?.removeListener(_onGeotagging);
    unawaited(_fixes?.cancel());
    unawaited(_written?.cancel());
    for (final subscription in _phone) {
      unawaited(subscription.cancel());
    }
    super.dispose();
  }
}
