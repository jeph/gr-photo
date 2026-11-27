import 'dart:async';

import 'package:gr2_emulator/src/camera/card.dart';
import 'package:gr2_emulator/src/camera/change.dart';
import 'package:gr2_emulator/src/camera/options.dart';
import 'package:gr2_emulator/src/camera/property.dart';

/// A message the web API posts to the camera's control task
/// (`ControlCamera.c`; names from the message table `0xa012152c`).
///
/// The control task turns `0x35b`…`0x361` into the shooting commands
/// `0x4410`…`0x4416` in the same order (`JOBID_SHOOTING_COMMAND`,
/// `FUN_a00ead8c`).
enum IntMessage {
  /// `MSGID_INT_CAPTURE` (`0x35b`): focus, then release (`af=on`).
  capture,

  /// `MSGID_INT_CAPTURE_STOP` (`0x35c`): end a running capture: burst,
  /// interval, bulb, movie.
  captureStop,

  /// `MSGID_INT_FOCUS_LOCK` (`0x35d`): focus and lock, as a half-press.
  focusLock,

  /// `MSGID_INT_FOCUS_UNLOCK` (`0x35e`): drop the lock.
  focusUnlock,

  /// `MSGID_INT_RELEASE` (`0x35f`): release as the shutter button would
  /// (`af=camera`).
  release,

  /// `MSGID_INT_TOUCH_CAPTURE` (`0x360`): focus at a point, then
  /// release.
  touchCapture,

  /// `MSGID_INT_TOUCH_FOCUS` (`0x361`): focus at a point and lock.
  touchFocus,
}

/// What a `ControlCamera.c` check decided for a request: 200, or 412.
final class ActionOutcome {
  /// The request passes.
  const new accepted() : accepted = true;

  /// The request fails with 412.
  const new refused() : accepted = false;

  /// Whether the answer is 200.
  final bool accepted;
}

/// One capture on its way to the card: what the recorder needs to make
/// its files.
final class CaptureJob {
  /// A capture with the given facts.
  const new({
    required this.fileId,
    required this.dirSuffix,
    required this.prefix,
    required this.kinds,
    required this.time,
    required this.orientation,
    required this.width,
    required this.height,
    required this.av,
    required this.tv,
    required this.sv,
    required this.expComp,
    this.latitude,
    this.longitude,
    this.exposure,
  });

  /// The file id handed out, `directory << 16 | number`.
  final int fileId;

  /// The directory's five characters.
  final String dirSuffix;

  /// The file name's four characters.
  final String prefix;

  /// The files written: JPEG, DNG, both, or a movie.
  final List<DcfFileKind> kinds;

  /// Camera time when the frame's exposure starts or the movie starts
  /// recording: [CameraOptions.shutterLag] after the release for the first
  /// frame or a movie, and later for each further frame of a burst,
  /// interval run or bracket. The control port's `add-picture` takes it at
  /// once \[design\].
  final DateTime time;

  /// EXIF orientation number when the job is built: at the end of a still
  /// frame's exposure, at the stop of a bulb or time exposure, at the end
  /// of a movie, or at once for the control port's `add-picture`, as are
  /// [av], [tv], [sv], [expComp] and the position \[design\]; when the
  /// camera samples them is \[unknown\].
  final int orientation;

  /// Pixel width.
  final int width;

  /// Pixel height.
  final int height;

  /// Aperture in effect, in the unit of `PROPID_AV`: the setting, or
  /// the metered value when the mode leaves it to the camera.
  final int av;

  /// Shutter speed in effect, in the unit of `PROPID_TV`.
  final int tv;

  /// `PROPID_SV` when the job is built (see [orientation]).
  final int sv;

  /// `PROPID_EXP_COMP` when the job is built (see [orientation]).
  final int expComp;

  /// Latitude in degrees when the web API supplied a position
  /// (`PROPID_WEB_GPS_LATITUDE`, decoded by [WebGps.degreesOf]). Carrying
  /// it into EXIF GPS and `/info` `latlng` is \[design\]; what the
  /// firmware's capture does with it is \[unknown\]
  /// (research/protocol/gr2-http-api.md §7.2).
  final double? latitude;

  /// Longitude in degrees when the web API supplied a position.
  final double? longitude;

  /// How long the shutter was open or the movie ran, when the capture
  /// was ended by a stop. A movie that filled the medium has the length
  /// its last one-second claim covered instead \[design\].
  final Duration? exposure;
}

/// Makes the files of a capture. Another module implements it with
/// generated pictures; the camera only decides when and under which
/// name.
abstract interface class CaptureRecorder {
  /// What `/info` shows of the capture.
  DcfMetadata metadata(CaptureJob job);

  /// The bytes of the file of [kind].
  DcfByteSource file(CaptureJob job, DcfFileKind kind, DcfMetadata metadata);
}

enum _Sequence {
  none,
  still,
  continuous,
  interval,
  bracket,
  longExposure,
  movie,
}

/// One piece of work of the shooting task: what it runs, and whether
/// it ends in a release.
typedef _Job = ({void Function() run, bool release});

/// Work the precheck holds during a capture: a control task command,
/// with its `message`, or a posted mode change, with none.
typedef _Held = ({IntMessage? message, void Function() run});

/// The capture side of the camera: the checks of `ControlCamera.c` and
/// what the control, shooting and store tasks then do to the properties
/// the web API reads, as timers.
///
/// A single shot with `af=on` runs (addresses in the members' comments):
/// autofocus, `PROPID_AF_RESULT` then `PROPID_3A_STATUS` = 1 (a `camera`
/// change); `MSGID_EVT_CAPTURE_START`, capture status 1;
/// `MSGID_EVT_CAPTURE_COMPLETE`, `PROPID_3A_STATUS` = 0 (a `camera`
/// change) and capture status 0; then the store task registers the file
/// and posts the `storage` change. The order of the last three between
/// the shooting, control and store tasks is \[inferred\].
///
/// The shooting task's job queue is one first-in, first-out worker here
/// \[design\]: a focus, a lock or a release waits for the focus or the
/// sequence ahead of it, and each release takes its own picture, except
/// during a recording, while a movie waits to start and during an
/// interval composite run, where a release takes none. The
/// firmware's admission, thinning and merging rules for overlapping
/// requests are not modelled (`research/protocol/gr2-http-api.md` §8.2).
class CaptureEngine {
  /// An engine on [_properties] and [_storages], reading the camera time
  /// from [_clock], getting file contents from [_recorder], asking for
  /// the shooting screen through [_requestShootingScreen] and running the
  /// shooting screen's mode change job through [_runShootingModeChange].
  new({
    required this._properties,
    required this._storages,
    required this._clock,
    required this._elapsedClock,
    required this._recorder,
    required this._requestShootingScreen,
    required this._runShootingModeChange,
    this._options = const CameraOptions(),
  }) {
    _subscriptions
      ..add(_properties.messages.listen(_onPropertyMessage))
      ..add(_properties.changes.listen(_onPropertyChange));
  }

  final PropertyStore _properties;
  final Storages _storages;
  final DateTime Function() _clock;
  final Duration Function() _elapsedClock;
  final CameraOptions _options;
  final CaptureRecorder _recorder;
  final void Function() _requestShootingScreen;
  final void Function() _runShootingModeChange;
  final _subscriptions = <StreamSubscription<void>>[];
  final _events = StreamController<ChangeEvent>.broadcast(sync: true);
  final _timers = <Timer>{};
  final _reservations = <StorageReservation>{};
  StorageReservation? _reservation;
  late List<DcfFileKind> _kinds;
  late String _prefix;
  late String _suffix;
  late Duration _openedElapsed;

  _Sequence _sequence = _Sequence.none;
  bool _capturing = false;

  /// Work the precheck held during a capture, in arrival order: control
  /// task commands and posted mode changes.
  final List<_Held> _held = [];

  /// Held work released at a capture's end whose turn has not come yet,
  /// in replay order.
  final List<_Held> _replaying = [];
  bool _stopRequested = false;

  /// A stop received while a release waited, with no burst, interval
  /// run, bulb/time exposure or movie running, applied when that release
  /// starts ([_startRelease] says what it ends) \[design\]
  /// (`research/protocol/gr2-http-api.md` §8.2).
  bool _stopPending = false;
  bool _frameInFlight = false;
  bool _exposing = false;
  bool _recording = false;
  late DateTime _openedAt;
  int _bracketLeft = 0;
  int _selfShotsLeft = 0;
  late int _fileId;
  late StorageMedium _medium;
  Timer? _sequenceTimer;
  Timer? _focusTimer;
  Timer? _selfTimer;

  /// The control task's word `+0x24c`: set when a countdown starts
  /// (`JOBID_SELF_TIMER_START`, `0xa00ea866`), cleared when the shutter
  /// lever comes up (`JOBID_RELEASE`, `0xa00eb170`), and on a system mode
  /// change set to whether the new mode is the shooting screen with the
  /// lever down (`JOBID_MODE_CHANGE`, `0xa00e982a`). While it is set a
  /// release shoots at once instead of counting down again
  /// (`research/protocol/gr2-http-api.md` §8.4).
  bool _selfTimerArmed = false;

  /// The shutter release lever as the control task last saw it
  /// (`+0x218`): 0 up, 1 half, 2 full.
  int _lever = 0;
  Timer? _holdTimer;
  Timer? _movieTick;
  int? _focusPos;
  void Function()? _afterFocus;

  /// The shooting task's work, oldest first ([_runJobs]).
  final _jobs = <_Job>[];
  bool _runningJobs = false;

  /// The `storage` changes and the `camera` changes of the capture task.
  Stream<ChangeEvent> get events => _events.stream;

  /// What the next autofocus writes to `PROPID_AF_RESULT`: 0 in focus,
  /// anything else a failure (`focused` false with `focusLocked` true).
  int nextAfResult = 0;

  /// Whether a touch focus is saved (capture flag `0x96`). A touch focus
  /// sets it as it starts (`FUN_a01644fe`). `FUN_a015e9a0` clears it: on
  /// unlock (command `0x4413` of `FUN_a015cec6`), on every shutter lever
  /// position (command `0x4401`, [_onShutterKey]), on a system mode
  /// change (command `0x4101`), after each still, bulb or time picture
  /// (event `0x10000109`), and at a plain lock's receipt
  /// (`FUN_a015e7f2`) only when the live `PROPID_AF_TOUCH_POS` is not -1
  /// ([_onFocusLock]). Dropping the lock through `FUN_a015e9ec(0)` keeps
  /// it, and RAM loses it on a power cycle ([clearTouch]). While it is
  /// set, a lever position other than full and a mode change drop the
  /// lock (`research/protocol/gr2-http-api.md` §8.6).
  bool _touchValid = false;

  /// `focusLocked` of the web API: `PROPID_3A_STATUS` == 1
  /// (`research/protocol/gr2-http-api.md` §5.3).
  bool get focusLocked => _get(Gr2Property.threeAStatus) == 1;

  /// `focused` of the web API: locked and `PROPID_AF_RESULT` == 0.
  bool get focused => focusLocked && _get(Gr2Property.afResult) == 0;

  /// `state` of the web API is `busy`: `PROPID_CAPTURE_STATUS` != 0.
  bool get busy => _get(Gr2Property.captureStatus) != 0;

  /// Whether a movie is being recorded.
  bool get recording => _recording;

  /// The single-frame condition (`FUN_a02bfcd8`): false in exposure
  /// mode `movie`, in `M` with the shutter speed at `B` or `T`, with
  /// the drive mode continuous or interval, and while an interval
  /// composite runs. The mode, drive and sequence compare only their
  /// low byte; `tv` compares the whole word (`0xa02bfce4`-`0xa02bfcfa`).
  bool get singleFrame {
    final mode = _lowByte(Gr2Property.shootingMode);
    final tv = _get(Gr2Property.tv);
    final cont = _lowByte(Gr2Property.contMode);
    return mode != ShootingMode.movie &&
        (mode != ShootingMode.m ||
            (tv != TvValue.bulb && tv != TvValue.time)) &&
        cont != ContMode.continuous &&
        cont != ContMode.interval &&
        _lowByte(Gr2Property.shootingSequence) !=
            ShootingSequence.intervalComposite;
  }

  /// Three frames per bracket release ([ContMode.isBracket]) is
  /// \[design\]: no frame count was found in the capture code. Frames
  /// keep the same exposure facts; offsets are not modelled, and a stop
  /// does not cut a bracket short; only a full medium does
  /// (`research/protocol/gr2-emulator.md` §5).
  static const _bracketFrames = 3;

  /// `POST /v1/camera/shoot` (`FUN_a02bf98e`, `FUN_a02bf9d2`): needs
  /// the single-frame condition; with [afOn] it is refused in system
  /// mode 9, and with a [pos] also in tracking AF. `af=camera` posts
  /// the release and ignores [pos].
  ActionOutcome shoot({bool afOn = true, int? pos}) {
    if (!singleFrame) return const ActionOutcome.refused();
    return _release(afOn: afOn, pos: pos, checkPlain: true);
  }

  /// `POST /v1/camera/shoot/start` (`FUN_a02bfa70`, `FUN_a02bfae4`):
  /// needs the single-frame condition to be false. Without [pos]
  /// nothing else is checked; with [pos] and [afOn] it is refused in
  /// system mode 9 and in tracking AF.
  ActionOutcome shootStart({bool afOn = true, int? pos}) {
    if (singleFrame) return const ActionOutcome.refused();
    return _release(afOn: afOn, pos: pos, checkPlain: false);
  }

  /// `POST /v1/camera/shoot/finish` (`FUN_a02bfc18`): needs the
  /// single-frame condition to be false; posts the stop.
  ActionOutcome shootFinish() {
    if (singleFrame) return const ActionOutcome.refused();
    post(IntMessage.captureStop);
    return const ActionOutcome.accepted();
  }

  /// `POST /v1/lens/focus/lock` (`FUN_a02bf922`, `FUN_a02bf954`):
  /// refused in system mode 9, and with a [pos] also in tracking AF,
  /// each compared on the low byte.
  ActionOutcome focusLock({int? pos}) {
    if (_lowByte(Gr2Property.systemMode) == SystemMode.movie) {
      return const ActionOutcome.refused();
    }
    if (pos == null) {
      post(IntMessage.focusLock);
      return const ActionOutcome.accepted();
    }
    if (_lowByte(Gr2Property.focus) == FocusSetting.tracking) {
      return const ActionOutcome.refused();
    }
    post(IntMessage.touchFocus, param: pos);
    return const ActionOutcome.accepted();
  }

  /// `POST /v1/lens/focus/unlock` (`FUN_a02bfc38`): needs
  /// `PROPID_3A_STATUS` == 1.
  ActionOutcome focusUnlock() {
    if (!focusLocked) return const ActionOutcome.refused();
    post(IntMessage.focusUnlock);
    return const ActionOutcome.accepted();
  }

  /// `POST /v1/liveview/zoom` (`FUN_a02b4f2e`, `FUN_a02bfa22`): needs
  /// a live view client, else 412. The firmware then posts
  /// `MSGID_INT_TOUCH_ZOOM` in the shooting screen outside tracking AF
  /// and answers OK either way. The emulator models no magnification:
  /// it answers and changes nothing \[design\].
  ActionOutcome zoom({required bool liveViewOpen}) => liveViewOpen
      ? const ActionOutcome.accepted()
      : const ActionOutcome.refused();

  /// Posts [message] to the control task (`FUN_a00361e0`;
  /// `research/protocol/gr2-http-api.md` §8.1): it is acted on in a
  /// later turn, after the caller has built its answer.
  void post(IntMessage message, {int param = 0}) {
    _after(Duration.zero, () => _handle(message, param));
  }

  /// The control port's `add-picture` \[design\]: one still picture of
  /// the current `PROPID_PICT_SIZE` (JPEG, DNG or both under one file
  /// number) stored at once on the medium in use, with the next DCF
  /// name and the `storage` change a capture's store posts. No shutter,
  /// focus, drive mode, self-timer, exposure or store time is involved.
  /// Works in the shooting, playback and movie screens. Returns null
  /// when the picture is stored, else why not: [StoreRefusal.cameraOff]
  /// when the camera is off, [StoreRefusal.capturing] while a started
  /// capture has not stored its files (its file number would then be
  /// registered after a higher one, which moves the list bound `U`
  /// back; a release still queued or focusing has no file number yet),
  /// otherwise the medium's [Storages.refusal].
  StoreRefusal? addPicture() {
    final mode = _get(Gr2Property.systemMode);
    if (mode != SystemMode.shooting &&
        mode != SystemMode.playback &&
        mode != SystemMode.movie) {
      return StoreRefusal.cameraOff;
    }
    if (_reservations.isNotEmpty) return StoreRefusal.capturing;
    final refusal = _storages.refusal;
    if (refusal != null) return refusal;
    final fileId = _storages.allocateFileId()!;
    final job = _jobAt(
      fileId: fileId,
      dirSuffix: _storages.database.directorySuffix,
      prefix: _storages.filePrefix,
      time: _clock(),
      kinds: _stillKinds,
      exposure: null,
    );
    final metadata = _recorder.metadata(job);
    for (final kind in job.kinds) {
      _storages.register(
        fileId,
        kind,
        _recorder.file(job, kind, metadata),
        create: () => _objectOf(job),
        countedBytes: _countedBytes(kind, 0),
      );
      if (_options.storageEventPerFile) _events.add(const StorageChange());
    }
    if (!_options.storageEventPerFile) _events.add(const StorageChange());
    return null;
  }

  /// The physical shutter button pressed half way: a lock, as
  /// [IntMessage.focusLock] asks for one \[design\]. Acted on in a later
  /// turn, as [post] is.
  void shutterHalfPressed() => _shutterKey(1);

  /// The physical shutter button pressed fully: a release, as
  /// [IntMessage.release] asks for one \[design\]. Acted on as
  /// [shutterHalfPressed] is.
  void shutterFullPressed() => _shutterKey(2);

  /// The physical shutter button coming up. It ends what runs only while
  /// the button is held, a continuous burst, interval shooting or a bulb
  /// or time exposure (as [IntMessage.captureStop] does), and drops the
  /// lock as [IntMessage.focusUnlock] does. A bracket runs to its last
  /// frame, as one press takes the whole bracket \[design\]. In exposure
  /// mode MOVIE it stops nothing, so a movie still waiting for its focus
  /// starts, and once it records a second full press ends it
  /// ([CameraOptions.releaseWhileRecordingStops]), while
  /// `POST /v1/camera/shoot/finish` stays a stop. Acted on as
  /// [shutterHalfPressed] is.
  void shutterReleased() => _shutterKey(0);

  void _shutterKey(int lever) {
    _after(Duration.zero, () => _onShutterKey(lever));
  }

  /// Command `0x4401`, the shutter release lever position (0 up, 1 half,
  /// 2 full) that the control task's `JOBID_RELEASE` job posts through
  /// `FUN_a00eb026`. `FUN_a015cec6` first forgets a saved touch focus:
  /// with flag `0x96` set it drops the lock for position 0 or 1 while
  /// `PROPID_3A_STATUS` is not 0 (`FUN_a015b6ca(1)`, as the unlock's
  /// `FUN_a015b6ca(0)` does, [_unlock]), then runs `FUN_a015e9a0` in
  /// every case ([_forgetTouch]). The key is then acted on at once; the
  /// firmware's deferral of keys behind a touch focus is not modelled
  /// \[design\] (`research/protocol/gr2-http-api.md` §8.6).
  void _onShutterKey(int lever) {
    _lever = lever;
    if (lever == 0) _selfTimerArmed = false;
    if (_touchValid && lever != 2 && focusLocked) _unlock();
    _forgetTouch();
    switch (lever) {
      case 1:
        _onFocusLock();
      case 2:
        _onRelease(afOn: false, pos: null);
      default:
        // Letting go in exposure mode MOVIE, or during a recording,
        // stops nothing; a second full press or `shoot/finish` ends the
        // recording \[design\].
        if (_sequence != _Sequence.movie &&
            _get(Gr2Property.shootingMode) != ShootingMode.movie) {
          _onStop();
        }
        _onUnlock();
    }
  }

  /// Forgets the saved touch focus, as a power cycle does: the flag is
  /// RAM state.
  void clearTouch() => _touchValid = false;

  /// The capture side of `JOBID_MODE_CHANGE` run again for the current
  /// system mode, as the control task does for a Wi-Fi station joining
  /// or leaving the idle camera and for a shooting setting change in the
  /// shooting screen (research/protocol/gr2-connection.md §2.2).
  void rerunModeChange() => _onSystemMode(_get(Gr2Property.systemMode));

  /// Holds [modeChange], a posted `0x10c`, while a picture is being
  /// captured, as the control task's gate `FUN_a00c7640` does until
  /// `JOBID_CAPTURE_COMPLETED` clears `+0x220`
  /// (research/protocol/gr2-connection.md §2.2). The emulator holds it
  /// while a frame is exposed and offers it again when that frame ends:
  /// with the held commands, in arrival order, when it is the last frame,
  /// and on its own between the frames of a burst, interval run or
  /// bracket, whose held commands wait for the run to end. How the
  /// firmware's lane orders them was not traced \[design\]. Returns
  /// whether it was held.
  bool holdModeChange(void Function() modeChange) {
    if (!_frameInFlight && !_exposing) return false;
    _held.add((message: null, run: modeChange));
    return true;
  }

  /// Stops every timer and closes [events].
  Future<void> dispose() async {
    abort();
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    await _events.close();
  }

  /// Ends whatever runs without storing it, as a power-off does.
  void abort() {
    for (final timer in _timers.toList()) {
      timer.cancel();
    }
    _timers.clear();
    _movieTick?.cancel();
    _reservations.forEach(_storages.release);
    _reservations.clear();
    _reservation = null;
    _stopPending = false;
    _sequence = _Sequence.none;
    _stopRequested = false;
    _frameInFlight = false;
    _exposing = false;
    _recording = false;
    _afterFocus = null;
    _jobs.clear();
    _focusTimer = null;
    _selfTimer = null;
    _selfShotsLeft = 0;
    _bracketLeft = 0;
    _capturing = false;
    _held.clear();
    _replaying.clear();
    _properties.set(Gr2Property.shootingSequence, ShootingSequence.normal);
    _updateCaptureStatus();
  }

  int _get(Gr2Property property) => _properties.get(property);

  /// The handlers of `shoot`, `shoot/start` and `focus/lock` compare
  /// these settings on their low byte (`lsls #0x18; lsrs #0x18`).
  int _lowByte(Gr2Property property) => _get(property) & 0xff;

  ActionOutcome _release({
    required bool afOn,
    required int? pos,
    required bool checkPlain,
  }) {
    if (!afOn) {
      post(IntMessage.release);
      return const ActionOutcome.accepted();
    }
    final movieMode = _lowByte(Gr2Property.systemMode) == SystemMode.movie;
    if (pos == null) {
      if (checkPlain && movieMode) return const ActionOutcome.refused();
      post(IntMessage.capture);
      return const ActionOutcome.accepted();
    }
    if (movieMode || _lowByte(Gr2Property.focus) == FocusSetting.tracking) {
      return const ActionOutcome.refused();
    }
    post(IntMessage.touchCapture, param: pos);
    return const ActionOutcome.accepted();
  }

  Timer _after(Duration delay, void Function() action) {
    late final Timer timer;
    timer = Timer(delay, () {
      _timers.remove(timer);
      action();
    });
    _timers.add(timer);
    return timer;
  }

  void _cancel(Timer? timer) {
    if (timer == null) return;
    timer.cancel();
    _timers.remove(timer);
  }

  /// The fake's `camera` post on `PROPID_3A_STATUS` changes \[inferred\].
  /// Its firmware descriptor carries `0x20e`; the ordinary setter posts
  /// or accumulates it only on a changed value. The backend maps `0x20e`
  /// to `FUN_a02979da` case 0x53 and posts `0x25004006`, but the complete
  /// routing/subscription/locked-flush path from these writes to that
  /// backend remains untraced (`research/protocol/gr2-http-api.md` §10).
  /// The web job samples the focus state when it writes the line; worker
  /// order does not guarantee a separate delivered line per transition.
  void _onPropertyMessage(PropertyMessage message) {
    if (message.id != Gr2Property.threeAStatus.changeMessage) return;
    _events.add(const CameraChange());
  }

  void _onPropertyChange(PropertyChange change) {
    if (change.id == Gr2Property.dcfReady.id && change.newValue == 0) {
      // A card leaving ends the capture, which lets the gate pass a held
      // mode change; only held commands are dropped \[design\].
      final modeChanges = [
        for (final held in _held)
          if (held.message == null) held,
      ];
      abort();
      _replay(modeChanges);
      if (!_options.movieScreenIsMovieMode &&
          _get(Gr2Property.systemMode) == SystemMode.movie) {
        _properties.set(Gr2Property.systemMode, SystemMode.shooting);
      }
      return;
    }
    if (change.id == Gr2Property.systemMode.id) {
      _onSystemMode(change.newValue);
      _updateCaptureStatus();
    }
  }

  /// `FUN_a00e4a8e`, which the control task runs after every event: in
  /// the shooting screen the capture flag (set by
  /// `JOBID_CAPTURE_STARTED`, cleared by `JOBID_CAPTURE_COMPLETED`); 1
  /// throughout system mode 9; else 0. Its rule for shooting contexts 1
  /// and 2 is not modelled, as the context is always 0 here \[design\].
  void _updateCaptureStatus() {
    final mode = _get(Gr2Property.systemMode);
    final status = switch (mode) {
      SystemMode.shooting => _capturing ? 1 : 0,
      SystemMode.movie => 1,
      _ => 0,
    };
    _properties.set(Gr2Property.captureStatus, status);
  }

  void _setCapturing({required bool capturing}) {
    _capturing = capturing;
    _updateCaptureStatus();
    if (capturing || _held.isEmpty) return;
    _replay(_held.toList());
    _held.clear();
  }

  /// Offers [work] again on the lane's next scan, after the capture's
  /// completion has been handled; a release counts as waiting
  /// ([_capturePending]) until its turn comes.
  void _replay(List<_Held> work) {
    for (final held in work) {
      _replaying.add(held);
      _after(Duration.zero, () {
        _replaying.removeAt(0);
        held.run();
      });
    }
  }

  /// Offers the mode changes held during a frame again when the run goes
  /// on to its next frame.
  void _replayModeChanges() {
    final modeChanges = [
      for (final held in _held)
        if (held.message == null) held,
    ];
    if (modeChanges.isEmpty) return;
    _held.removeWhere((held) => held.message == null);
    _replay(modeChanges);
  }

  /// The control task's gate before the per-message cases
  /// (`FUN_a00c7640`, `FUN_a00c4dc0`;
  /// `research/protocol/gr2-http-api.md` §8.1): outside the shooting and
  /// movie screens an unlock is dropped, and a command other than a stop
  /// requests the shooting screen (`0x10c` with mode 6) and is carried
  /// out there. `PROPID_LENS_LOCK`, which would refuse the switch, is
  /// never set here: the paths that set it are not emulated. The
  /// firmware drops a stop there too; the emulator still applies it,
  /// which matters only for a capture that its control port let run into
  /// playback, a switch the firmware defers \[design\]. While a picture
  /// is being captured (control word `+0x220`) every command but the stop
  /// is held and carried out after the capture has ended. The emulator
  /// holds from a still sequence's first exposure until the whole burst,
  /// interval run or bracket has ended, where the firmware holds each
  /// picture; it does not hold during a movie recording and models none
  /// of the precheck's other holds \[design\].
  void _handle(IntMessage message, int param) {
    if (_capturing && !_recording && message != IntMessage.captureStop) {
      _held.add((message: message, run: () => _handle(message, param)));
      return;
    }
    if (_get(Gr2Property.systemMode) == SystemMode.playback) {
      if (message == IntMessage.focusUnlock) return;
      if (message != IntMessage.captureStop) _requestShootingScreen();
    }
    switch (message) {
      case IntMessage.capture:
        _onRelease(afOn: true, pos: null);
      case IntMessage.release:
        _onRelease(afOn: false, pos: null);
      case IntMessage.touchCapture:
        _onRelease(afOn: true, pos: param);
      case IntMessage.captureStop:
        _onStop();
      case IntMessage.focusLock:
        _onFocusLock();
      case IntMessage.touchFocus:
        _onTouchFocus(param);
      case IntMessage.focusUnlock:
        _onUnlock();
    }
  }

  /// The control task's handling of the three release messages
  /// (`FUN_a00c4dc0`, label at `0xa00c525e`). A release sent during a
  /// capture has been held by [_handle] and takes its own picture
  /// (`research/protocol/gr2-http-api.md` §8.1, §8.2). With the self-timer
  /// set and not armed it starts a countdown. During a countdown it stops
  /// the countdown and then goes on as a release in sequence 0, focusing
  /// as [_directCapture] and [_touchCapture] do, after the picture that
  /// was exposing when it was sent. During an
  /// interval composite run it takes no picture: the firmware queues
  /// `JOBID_INTVL_RESET` instead, whose effect was not traced, so the
  /// emulator does nothing \[design\]. In playback [_handle] has already
  /// switched to the shooting screen. A release while a movie waits to
  /// start recording is ignored \[design\].
  void _onRelease({required bool afOn, required int? pos}) {
    if (_recording) {
      if (_options.releaseWhileRecordingStops) _stopMovie();
      return;
    }
    if (_sequence == _Sequence.movie) return;
    final mode = _get(Gr2Property.systemMode);
    if (mode != SystemMode.shooting && mode != SystemMode.movie) return;
    final sequence = _get(Gr2Property.shootingSequence);
    if (sequence == ShootingSequence.selfTimer) {
      // `JOBID_SELF_TIMER_STOP` (`FUN_a00ea9ea`) sets the sequence back to
      // 0, and the command goes on. A web release gets here only after a
      // capture ([_handle] holds it); the control port's shutter is not
      // held.
      _stopSelfTimer();
    }
    if (sequence == ShootingSequence.intervalComposite) return;
    if (sequence == ShootingSequence.normal &&
        _get(Gr2Property.selfTimer) != 0 &&
        _sequence == _Sequence.none &&
        !_selfTimerArmed) {
      _startSelfTimer(pos);
      return;
    }
    if (pos == null) {
      _queue(() => _directCapture(afOn: afOn), release: true);
    } else {
      _queue(() => _touchCapture(pos), release: true);
    }
  }

  /// `JOBID_SELF_TIMER_START` (`FUN_a00ea7c6`): one picture after 10 s
  /// for value 1 and 2 s for 2; for 3, `PROPID_SELF_NUM_PICS` pictures
  /// with a countdown of `PROPID_SELF_INTVL` seconds before each. The
  /// control task first sends a focus lock, `MSGID_INT_TOUCH_FOCUS` with
  /// the point or `MSGID_INT_FOCUS_LOCK` without one, whenever
  /// `PROPID_3A_STATUS` is not 1. The countdown pictures are taken
  /// without focusing again \[design\].
  void _startSelfTimer(int? pos) {
    if (!focusLocked) {
      if (pos == null) {
        _onFocusLock();
      } else {
        _onTouchFocus(pos);
      }
    }
    _selfTimerArmed = true;
    // The count, like the delay, follows the low byte (`0xa00ea824`). The
    // firmware calls its assertion routines for a low byte other than 1,
    // 2 or 3 (`0xa00ea7e6`); the emulator takes one picture after
    // `SELF_INTVL` seconds then \[design\].
    _selfShotsLeft = _get(Gr2Property.selfTimer) & 0xff == 3
        ? _get(Gr2Property.selfNumPics)
        : 1;
    _properties.set(Gr2Property.shootingSequence, ShootingSequence.selfTimer);
    _armSelfTimer();
  }

  void _armSelfTimer() {
    // The countdown start reads only the low byte (`0xa00ea7ce`).
    final delay = switch (_get(Gr2Property.selfTimer) & 0xff) {
      1 => const Duration(seconds: 10),
      2 => const Duration(seconds: 2),
      _ => Duration(seconds: _get(Gr2Property.selfIntvl)),
    };
    _selfTimer = _after(delay, () {
      // `JOBID_SELF_TIMER` (`FUN_a00ea86a`): one picture less to go.
      _selfTimer = null;
      _selfShotsLeft--;
      _queue(_startRelease, release: true);
    });
  }

  /// `JOBID_SELF_TIMER_STOP` (`FUN_a00ea9ea`).
  void _stopSelfTimer() {
    _cancel(_selfTimer);
    _selfTimer = null;
    _selfShotsLeft = 0;
    if (!_capturing) {
      _properties.set(Gr2Property.shootingSequence, ShootingSequence.normal);
    }
  }

  /// `JobDirectCapture` (`FUN_a0163bf8` → `FUN_a01638a8`): `af=on` drops
  /// a held lock and focuses again, `af=camera` releases with a held
  /// lock and otherwise focuses only with
  /// [CameraOptions.releaseCommandFocuses]. A movie is started without a
  /// focus \[design\].
  void _directCapture({required bool afOn}) {
    final movie = _get(Gr2Property.shootingMode) == ShootingMode.movie;
    final skipFocus = !afOn && !_options.releaseCommandFocuses;
    if (movie || skipFocus || (!afOn && focusLocked)) {
      _startRelease();
      return;
    }
    if (focusLocked) _dropLock();
    _afterFocus = _startRelease;
    _beginFocus(null);
  }

  /// `JobTouchCapture` (`FUN_a0163bb0`) focuses at the new point, and
  /// `FUN_a01644fe` first drops a held lock through `FUN_a015e9ec(0)`.
  /// Its release `FUN_a01638a8` then shoots
  /// (`research/protocol/gr2-http-api.md` §8.2).
  void _touchCapture(int pos) {
    if (focusLocked) _dropLock();
    _afterFocus = _startRelease;
    _beginFocus(pos);
  }

  /// The still sequence (`FUN_a0161d9a` → `FUN_a01615cc`), or the
  /// movie's start. The medium is checked against the claim of what is
  /// shot: a movie's initial claim, not the room of one still. The drive
  /// mode decides how many pictures one release makes and when: one, a
  /// burst every [CameraOptions.continuousInterval] until the stop, one
  /// every `PROPID_INTVL_SH_SEC` seconds until the stop (either at most
  /// one frame per [CameraOptions.exposureDuration]), or
  /// [_bracketFrames]; `B` or `T` in `M` exposes until the stop. A burst,
  /// interval run or bracket also ends when the medium has no room for its
  /// next frame ([_endForNoRoom]). A stop that came while this release
  /// waited ([_stopPending]) ends a burst, interval run or bulb or time
  /// exposure at its first frame, and a movie before it records, as a stop
  /// in its shutter lag does \[design\].
  void _startRelease() {
    final stopPending = _stopPending;
    _stopPending = false;
    final movie = _get(Gr2Property.shootingMode) == ShootingMode.movie;
    _kinds = movie ? const [DcfFileKind.movie] : _stillKinds;
    if (_storages.refusalFor(_claimBytes) != null || !_reserveFrame()) {
      _afterSequence();
      return;
    }
    _stopRequested = stopPending;
    if (movie) {
      _sequence = _Sequence.movie;
      _sequenceTimer = _after(_options.shutterLag, _beginMovie);
      if (stopPending) _stopMovie();
      return;
    }
    final tv = _get(Gr2Property.tv);
    final cont = _get(Gr2Property.contMode);
    if (_get(Gr2Property.shootingMode) == ShootingMode.m &&
        (tv == TvValue.bulb || tv == TvValue.time)) {
      _sequence = _Sequence.longExposure;
    } else if (cont == ContMode.continuous) {
      _sequence = _Sequence.continuous;
    } else if (cont == ContMode.interval) {
      _sequence = _Sequence.interval;
    } else if (ContMode.isBracket(cont)) {
      _sequence = _Sequence.bracket;
      _bracketLeft = _bracketFrames;
    } else {
      _sequence = _Sequence.still;
    }
    if (focusLocked && !focused && !_options.releaseOnFocusFailure) {
      _finishSequence();
      return;
    }
    _sequenceTimer = _after(_options.shutterLag, _beginExposure);
  }

  /// `MSGID_EVT_CAPTURE_START` (posted in the still sequence
  /// `FUN_a01615cc`) → `JOBID_CAPTURE_STARTED` (`FUN_a00eae44`) sets
  /// the capture flag. The file number is taken here
  /// (`FUN_a02a41fe`), which already moves `latest`.
  void _beginExposure() {
    if (!_allocateFrame()) {
      _finishSequence();
      return;
    }
    if (_sequence == _Sequence.interval &&
        _get(Gr2Property.shootingSequence) == ShootingSequence.normal) {
      _properties.set(
        Gr2Property.shootingSequence,
        ShootingSequence.intervalShot,
      );
    }
    _setCapturing(capturing: true);
    if (_sequence == _Sequence.longExposure) {
      _exposing = true;
      if (_stopRequested) _onStop();
      return;
    }
    _frameInFlight = true;
    _sequenceTimer = _after(_options.exposureDuration, _endFrame);
  }

  /// Each frame's post-processing (`FUN_a01bc060`, "ShPost") posts event
  /// `0x10000109`, on which `FUN_a015cec6` runs `FUN_a015e9a0` and
  /// forgets the saved touch focus.
  void _endFrame() {
    _frameInFlight = false;
    _forgetTouch();
    _scheduleStore(_job(_kinds, null));
    if (_sequence == _Sequence.bracket) _bracketLeft--;
    if (_sequence == _Sequence.still ||
        (_sequence == _Sequence.bracket && _bracketLeft <= 0) ||
        (_sequence != _Sequence.bracket && _stopRequested)) {
      _finishSequence();
      return;
    }
    _replayModeChanges();
    final period = switch (_sequence) {
      _Sequence.continuous || _Sequence.bracket => _options.continuousInterval,
      _ => Duration(seconds: _get(Gr2Property.intvlShSec)),
    };
    final wait = period - _options.exposureDuration;
    _sequenceTimer = _after(wait.isNegative ? Duration.zero : wait, () {
      if (_storages.refusal != null) {
        _endForNoRoom();
        return;
      }
      _kinds = _stillKinds;
      if (_reserveFrame()) {
        _beginExposure();
      } else {
        _endForNoRoom();
      }
    });
  }

  /// A sequence that has no room for its next frame ends. For an
  /// interval run this is `JOBID_INTVL_TIMER` (`0xa00eaae4`) posting
  /// `0x118`, on which `FUN_a00c4dc0` (`0xa00c5196`) stops the run and,
  /// in the shooting screen, queues `JOBID_MODE_CHANGE`, which applies a
  /// station change held during the run. The run ends at the next
  /// interval \[design\] (research/protocol/gr2-connection.md §2.2).
  void _endForNoRoom() {
    final interval = _sequence == _Sequence.interval;
    _finishSequence();
    if (interval) _runShootingModeChange();
  }

  /// The shooting task's stop command (`FUN_a015b582`): in the
  /// shooting screen it ends the running burst, interval run, bulb or
  /// time exposure, in system mode 9 the movie. The frame being exposed
  /// is stored and no further frame starts. A single still and a bracket
  /// run to their end, so a stop that arrives during one, during a
  /// focus, or with nothing running is kept for the sequence a waiting
  /// release starts ([_stopPending]); with nothing waiting it is dropped
  /// \[design\] (`research/protocol/gr2-http-api.md` §8.2).
  void _onStop() {
    switch (_sequence) {
      case _Sequence.movie:
        _stopMovie();
      case _Sequence.none || _Sequence.still || _Sequence.bracket:
        if (_capturePending) _stopPending = true;
      case _Sequence.longExposure:
        if (_exposing) {
          // A bulb or time picture is post-processed as every still
          // frame is ([_endFrame]).
          _exposing = false;
          _forgetTouch();
          _scheduleStore(_job(_kinds, _exposure));
          _finishSequence();
        } else {
          _stopRequested = true;
          _stopIfWaiting();
        }
      case _Sequence.continuous || _Sequence.interval:
        _stopRequested = true;
        if (!_frameInFlight) _stopIfWaiting();
    }
  }

  /// Ends a sequence that sits between frames or before its first.
  void _stopIfWaiting() {
    final timer = _sequenceTimer;
    if (timer != null && timer.isActive) {
      _cancel(timer);
      _finishSequence();
    }
  }

  /// End of the still sequence: the shooting task drops the lock
  /// (`FUN_a015e9ec(0)` at the end of `FUN_a01615cc`),
  /// `JOBID_CAPTURE_COMPLETED` (`FUN_a00eaf52`) clears the capture flag
  /// and ends or continues the sequence property. The worker then takes
  /// the next job unless a system mode change ends the sequence, which
  /// runs them itself ([_onSystemMode]).
  void _finishSequence({bool next = true}) {
    final wasInterval = _sequence == _Sequence.interval;
    _releaseFrame();
    _sequence = _Sequence.none;
    _bracketLeft = 0;
    _stopRequested = false;
    _frameInFlight = false;
    _exposing = false;
    _sequenceTimer = null;
    if (focusLocked) _dropLock();
    if (wasInterval &&
        _get(Gr2Property.shootingSequence) != ShootingSequence.selfTimer) {
      _properties.set(Gr2Property.shootingSequence, ShootingSequence.normal);
    }
    _setCapturing(capturing: false);
    _afterSequence();
    if (next) _runJobs();
  }

  /// The self-timer part of `JOBID_CAPTURE_COMPLETED`: another
  /// countdown while pictures remain, else the sequence ends.
  void _afterSequence() {
    if (_get(Gr2Property.shootingSequence) != ShootingSequence.selfTimer) {
      return;
    }
    if (_selfTimer != null) return;
    if (_selfShotsLeft > 0) {
      _armSelfTimer();
    } else {
      _properties.set(Gr2Property.shootingSequence, ShootingSequence.normal);
    }
  }

  void _beginMovie() {
    if (!_allocateFrame()) {
      _finishSequence();
      return;
    }
    // Mark recording before publishing the movie screen: its own mode
    // change must not cancel the start as an unstarted capture.
    _recording = true;
    _properties.set(Gr2Property.systemMode, SystemMode.movie);
    _setCapturing(capturing: true);
    // A recording that fills the medium stops at its last claim and is
    // kept: the firmware stops while room remains (`FUN_a029dcc6`, which
    // posts `0x2302`; its caller, case 0x35 of `FUN_a02979da`, then posts
    // `0x2000400b`, as the other recording stop, case 0x34, does when its
    // parameter is 1); that it keeps the movie is \[inferred\]. The
    // emulator keeps the length that claim covered \[design\].
    var claimed = const Duration(seconds: 1);
    _movieTick = Timer.periodic(const Duration(seconds: 1), (_) {
      final reservation = _reservation!;
      final length = _exposure;
      if (_storages.resizeReservation(reservation, _cost(length))) {
        claimed = length;
      } else {
        _stopMovie(length: claimed);
      }
    });
  }

  /// Stops a recording and stores it at [length], by default its whole
  /// duration, or drops a start that has not begun recording.
  void _stopMovie({Duration? length}) {
    if (!_recording) {
      _cancel(_sequenceTimer);
      _sequence = _Sequence.none;
      _releaseFrame();
      _runJobs();
      return;
    }
    _recording = false;
    _movieTick?.cancel();
    _movieTick = null;
    _scheduleStore(_job(const [DcfFileKind.movie], length ?? _exposure));
    _sequence = _Sequence.none;
    if (!_options.movieScreenIsMovieMode) {
      _properties.set(Gr2Property.systemMode, SystemMode.shooting);
    }
    _setCapturing(capturing: false);
    _runJobs();
  }

  /// Whether a release waits: held through a capture ([_handle]), queued,
  /// or a touch or `af=on` capture's focus runs. A stop is kept for a
  /// held release too; the firmware lets that stop through first, and
  /// what its shooting task does with it was not traced \[design\].
  bool get _capturePending =>
      _afterFocus != null ||
      _jobs.any((job) => job.release) ||
      _held
          .followedBy(_replaying)
          .any((held) => _releases.contains(held.message));

  static const Set<IntMessage> _releases = {
    IntMessage.capture,
    IntMessage.release,
    IntMessage.touchCapture,
  };

  /// `MSGID_INT_FOCUS_LOCK`, command case 6 (`FUN_a015e7f2`): after the
  /// work already queued, a held lock is dropped and autofocus runs
  /// again (`research/protocol/gr2-http-api.md` §8, §10). Ignored while
  /// a sequence runs \[design\]. At receipt it forgets a saved touch
  /// focus when the live `PROPID_AF_TOUCH_POS` is not -1, so a plain
  /// lock after a held touch lock forgets the touch focus.
  void _onFocusLock() {
    if (_get(Gr2Property.systemMode) != SystemMode.shooting) return;
    if (_sequence != _Sequence.none) return;
    if (_get(Gr2Property.afTouchPos) != -1) _forgetTouch();
    _queue(() {
      if (focusLocked) _dropLock();
      _beginFocus(null);
    });
  }

  /// `MSGID_INT_TOUCH_FOCUS`, command case 10 of `FUN_a015b750`: in
  /// exposure mode movie it is a plain lock (`FUN_a015e7f2`), otherwise
  /// a focus at the point after the work already queued, which first
  /// drops a held lock. The firmware also makes it a plain lock while
  /// the AF target is being moved, which never happens here \[design\].
  void _onTouchFocus(int pos) {
    if (_get(Gr2Property.shootingMode) == ShootingMode.movie) {
      _onFocusLock();
      return;
    }
    if (_get(Gr2Property.systemMode) != SystemMode.shooting) return;
    _queue(() {
      if (focusLocked) _dropLock();
      _beginFocus(pos);
    });
  }

  /// `MSGID_INT_FOCUS_UNLOCK`: command `0x4413` reaches `FUN_a015e9a0`
  /// in `FUN_a015cec6`, then case 7 of `FUN_a015b750` runs
  /// `FUN_a015b6ca(0)`.
  void _onUnlock() {
    _forgetTouch();
    _unlock();
  }

  /// `FUN_a015b6ca(0)`: drops the lock, ending a plain focus that runs.
  /// While a capture runs or a release waits the lock stays \[design\].
  void _unlock() {
    if (_sequence != _Sequence.none || _capturePending) return;
    _cancel(_focusTimer);
    _focusTimer = null;
    if (focusLocked) _dropLock();
    _runJobs();
  }

  /// Command `0x4101`, which the control task sends to the capture task
  /// on every system mode change (`FUN_a00e87dc`, `FUN_a00e92bc`).
  ///
  /// It ends a running autofocus without its completion writes
  /// (`FUN_a0166fc8` returns `0xb`, so `FUN_a01683aa` skips
  /// `FUN_a0167680`). Here a capture that has not begun exposing or
  /// recording ends with no file, its reservation released and its lock
  /// dropped; queued work is removed, and a kept stop with it unless a
  /// release the precheck holds is still to come \[design\]; a self-timer
  /// stops as `JOBID_SELF_TIMER_STOP` stops it, so a picture already
  /// exposing is its last \[design\] (`research/protocol/gr2-http-api.md`
  /// §8.2). With flag `0x96` set, `FUN_a015cec6` drops a held lock as the
  /// unlock does, also while a capture exposes \[inferred\], and in every
  /// case forgets the touch focus (`research/protocol/gr2-http-api.md`
  /// §8.6). A power-off ends all work first, as [abort] does.
  void _onSystemMode(int mode) {
    if (mode == SystemMode.powerOff) abort();
    _selfTimerArmed = mode == SystemMode.shooting && _lever > 0;
    _cancel(_focusTimer);
    _focusTimer = null;
    _afterFocus = null;
    _jobs.clear();
    _stopPending = _stopPending && _capturePending;
    if (!_recording &&
        _get(Gr2Property.shootingSequence) == ShootingSequence.selfTimer) {
      _stopSelfTimer();
    }
    if (_sequence != _Sequence.none && !_capturing && !_recording) {
      _cancel(_sequenceTimer);
      _finishSequence(next: false);
    }
    if (_touchValid && focusLocked) _dropLock();
    _forgetTouch();
  }

  /// Appends [run] to the work and runs what the worker can.
  void _queue(void Function() run, {bool release = false}) {
    _jobs.add((run: run, release: release));
    _runJobs();
  }

  /// The worker: while no focus and no sequence holds it, it takes the
  /// oldest piece of work and runs it.
  void _runJobs() {
    if (_runningJobs) return;
    _runningJobs = true;
    try {
      while (_focusTimer == null &&
          _sequence == _Sequence.none &&
          _jobs.isNotEmpty) {
        _jobs.removeAt(0).run();
      }
    } finally {
      _runningJobs = false;
    }
  }

  /// `FUN_a015e9a0`: forgets the saved touch focus (flags `0x96` to
  /// `0x98`) and writes the touch point -1 when it is not already.
  void _forgetTouch() {
    _touchValid = false;
    if (_get(Gr2Property.afTouchPos) != -1) {
      _properties.set(Gr2Property.afTouchPos, -1);
    }
  }

  /// A touch focus saves its point and sets capture flag `0x96` as it
  /// starts (`FUN_a01644fe`).
  void _beginFocus(int? pos) {
    if (pos != null) _touchValid = true;
    _focusPos = pos;
    _focusTimer = _after(_options.focusDuration, _completeFocus);
  }

  /// End of autofocus: the touch point, the result, then
  /// `PROPID_3A_STATUS` = 1. The firmware writes the result with the
  /// forced setter (`FUN_a00e0ce6`); its message has no receiver in the
  /// emulator, so a plain write gives the same answers \[design\]. The
  /// descriptor of `PROPID_3A_STATUS` carries `0x20e`, posted or
  /// accumulated by the ordinary setter only on a changed value. The
  /// backend maps it to the `camera` post, but the complete routing from
  /// these writes remains untraced.
  /// The emulator triggers `camera` here \[inferred\]; the web job
  /// samples then-current evaluated focus state, not an immutable
  /// completion result (`research/protocol/gr2-http-api.md` §8, §10).
  void _completeFocus() {
    _focusTimer = null;
    final pos = _focusPos;
    if (pos != null) _properties.set(Gr2Property.afTouchPos, pos);
    _meter();
    _properties
      ..set(Gr2Property.afResult, nextAfResult)
      ..set(Gr2Property.threeAStatus, 1);
    final then = _afterFocus;
    _afterFocus = null;
    if (then != null) {
      then();
    } else if (!_capturePending) {
      final hold = _options.focusLockHold;
      if (hold != null) {
        _holdTimer = _after(hold, () {
          _holdTimer = null;
          if (_sequence == _Sequence.none && focusLocked) _dropLock();
        });
      }
    }
    _runJobs();
  }

  /// The exposure the meter settles on at the lock; `av` and `tv` of
  /// the web API show these while locked
  /// (`research/protocol/gr2-http-api.md` §5.4).
  void _meter() {
    final mode = _get(Gr2Property.shootingMode);
    final fixedAv =
        mode == ShootingMode.av ||
        mode == ShootingMode.tav ||
        mode == ShootingMode.m;
    final fixedTv =
        mode == ShootingMode.tv ||
        mode == ShootingMode.tav ||
        mode == ShootingMode.m;
    _properties
      ..set(
        Gr2Property.avEval,
        fixedAv ? _get(Gr2Property.av) : _options.meteredAv,
      )
      ..set(
        Gr2Property.tvEval,
        fixedTv ? _get(Gr2Property.tv) : _options.meteredTv,
      );
  }

  /// `FUN_a015e9ec(0)`: the touch point back to −1, then
  /// `PROPID_3A_STATUS` = 0.
  void _dropLock() {
    _cancel(_holdTimer);
    _holdTimer = null;
    if (_get(Gr2Property.afTouchPos) != -1) {
      _properties.set(Gr2Property.afTouchPos, -1);
    }
    _properties.set(Gr2Property.threeAStatus, 0);
  }

  List<DcfFileKind> get _stillKinds => switch (_get(Gr2Property.pictSize)) {
    PictSize.raw => const [DcfFileKind.dng],
    PictSize.rawJpeg => const [DcfFileKind.jpeg, DcfFileKind.dng],
    _ => const [DcfFileKind.jpeg],
  };

  Duration get _exposure {
    final elapsed = _elapsedClock() - _openedElapsed;
    return elapsed.isNegative ? Duration.zero : elapsed;
  }

  int _cost(Duration length) =>
      length.inMicroseconds *
      _options.movieBytesPerSecond ~/
      Duration.microsecondsPerSecond;

  /// What one capture of [_kinds] claims at its start: a movie's first
  /// second, else the counted still format.
  int get _claimBytes => _kinds.contains(DcfFileKind.movie)
      ? _options.movieBytesPerSecond
      : _storages.frameBytes;

  bool _reserveFrame() {
    final reservation = _storages.reserve(_claimBytes);
    if (reservation == null) return false;
    _reservation = reservation;
    _reservations.add(reservation);
    _medium = _storages.active;
    return true;
  }

  bool _allocateFrame() {
    if (!identical(_medium, _storages.active) || !_storages.databaseReady) {
      return false;
    }
    _openedAt = _clock();
    final id = _storages.allocateFileId();
    if (id == null) return false;
    _fileId = id;
    _prefix = _storages.filePrefix;
    _suffix = _storages.database.directorySuffix;
    _openedElapsed = _elapsedClock();
    return true;
  }

  void _releaseFrame() {
    final reservation = _reservation;
    if (reservation == null) return;
    _releaseReservation(reservation);
    _reservation = null;
  }

  void _releaseReservation(StorageReservation reservation) {
    _storages.release(reservation);
    _reservations.remove(reservation);
  }

  CaptureJob _job(List<DcfFileKind> kinds, Duration? exposure) => _jobAt(
    fileId: _fileId,
    dirSuffix: _suffix,
    prefix: _prefix,
    time: _openedAt,
    kinds: kinds,
    exposure: exposure,
  );

  CaptureJob _jobAt({
    required int fileId,
    required String dirSuffix,
    required String prefix,
    required DateTime time,
    required List<DcfFileKind> kinds,
    required Duration? exposure,
  }) {
    final movie = kinds.contains(DcfFileKind.movie);
    final (width, height) = movie
        ? (
            _get(Gr2Property.movieSize) & 0xffff,
            _get(Gr2Property.movieSize) >> 16,
          )
        : _frameOf(_get(Gr2Property.pictSize), _get(Gr2Property.pictAspect));
    final mode = _get(Gr2Property.shootingMode);
    final fixedAv =
        mode == ShootingMode.av ||
        mode == ShootingMode.tav ||
        mode == ShootingMode.m;
    final fixedTv =
        mode == ShootingMode.tv ||
        mode == ShootingMode.tav ||
        mode == ShootingMode.m;
    final positioned = _get(Gr2Property.webGps) & WebGps.position != 0;
    return CaptureJob(
      fileId: fileId,
      dirSuffix: dirSuffix,
      prefix: prefix,
      kinds: kinds,
      time: time,
      orientation: Orientation.exifOf(_get(Gr2Property.orientation)),
      width: width,
      height: height,
      av: fixedAv ? _get(Gr2Property.av) : _options.meteredAv,
      tv: fixedTv ? _get(Gr2Property.tv) : _options.meteredTv,
      sv: _get(Gr2Property.sv),
      expComp: _get(Gr2Property.expComp),
      latitude: positioned
          ? WebGps.degreesOf(_get(Gr2Property.webGpsLatitude))
          : null,
      longitude: positioned
          ? WebGps.degreesOf(_get(Gr2Property.webGpsLongitude))
          : null,
      exposure: exposure,
    );
  }

  DcfObject _objectOf(CaptureJob job) => DcfObject(
    fileId: job.fileId,
    dirSuffix: job.dirSuffix,
    prefix: job.prefix,
  );

  int _countedBytes(DcfFileKind kind, int movieBytes) => switch (kind) {
    DcfFileKind.jpeg => _options.jpegFrameBytes,
    DcfFileKind.dng => _options.dngFrameBytes,
    DcfFileKind.movie => movieBytes,
  };

  /// The store task: finalization (`FUN_a029e2d6`) and a `storage`
  /// post. A completed still write posts on failure too (`FUN_a02b2088`
  /// → `FUN_a02a8146` → `FUN_a02979da` case 0x19), not only when a row
  /// was registered (`research/protocol/gr2-http-api.md` §10).
  void _scheduleStore(CaptureJob job) {
    final reservation = _reservation!;
    _reservation = null;
    final movieBytes = job.kinds.contains(DcfFileKind.movie)
        ? _cost(job.exposure!)
        : 0;
    if (job.kinds.contains(DcfFileKind.movie) &&
        !_storages.resizeReservation(reservation, movieBytes)) {
      _releaseReservation(reservation);
      return;
    }
    final DcfMetadata metadata;
    try {
      metadata = _recorder.metadata(job);
    } on Exception {
      _releaseReservation(reservation);
      return;
    }
    if (_options.storageEventPerFile) {
      for (var index = 0; index < job.kinds.length; index++) {
        final last = index == job.kinds.length - 1;
        _after(
          _options.storeDuration * (index + 1),
          () => _store(
            reservation,
            job,
            [job.kinds[index]],
            metadata,
            movieBytes: movieBytes,
            last: last,
          ),
        );
      }
    } else {
      _after(
        _options.storeDuration,
        () => _store(
          reservation,
          job,
          job.kinds,
          metadata,
          movieBytes: movieBytes,
          last: true,
        ),
      );
    }
  }

  void _store(
    StorageReservation reservation,
    CaptureJob job,
    List<DcfFileKind> kinds,
    DcfMetadata metadata, {
    required bool last,
    required int movieBytes,
  }) {
    if (!_reservations.contains(reservation)) return;
    DcfObject? object;
    var failed = false;
    try {
      for (final kind in kinds) {
        object = _storages.register(
          job.fileId,
          kind,
          _recorder.file(job, kind, metadata),
          reservation: reservation,
          create: () => _objectOf(job),
          countedBytes: _countedBytes(kind, movieBytes),
        );
      }
    } on Exception {
      failed = true;
    }
    if (last || failed) _releaseReservation(reservation);
    // Only completed still-write failures are established by the trace.
    // Preserve the existing movie policy until its failure path is traced.
    if (object != null || !job.kinds.contains(DcfFileKind.movie)) {
      _events.add(const StorageChange());
    }
  }

  /// Pixel size by `PROPID_PICT_SIZE` and `PROPID_PICT_ASPECT` (sizes
  /// from the table at `0xa02aac04`, `research/protocol/gr2-http-api.md`
  /// §6.1). RAW formats have the L size \[inferred\].
  static (int, int) _frameOf(int size, int aspect) {
    final column = switch (aspect) {
      PictAspect.fourThree => 1,
      PictAspect.square => 2,
      _ => 0,
    };
    final row = switch (size) {
      PictSize.medium => 1,
      PictSize.small => 2,
      PictSize.extraSmall => 3,
      _ => 0,
    };
    return _frames[row][column];
  }

  static const _frames = [
    [(4928, 3264), (4352, 3264), (3264, 3264)],
    [(3936, 2608), (3488, 2608), (2608, 2608)],
    [(2912, 1936), (2592, 1936), (1936, 1936)],
    [(1280, 864), (1152, 864), (864, 864)],
  ];
}
