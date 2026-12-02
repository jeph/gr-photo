import 'dart:async';
import 'dart:convert';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:gr_camera/src/camera_features.dart';
import 'package:gr_camera/src/environment.dart';
import 'package:gr_camera/src/library/camera_file.dart';
import 'package:gr_camera/src/library/camera_library.dart';
import 'package:gr_camera/src/shoot/setting_writes.dart';
import 'package:gr_protocol/gr_protocol.dart';

/// Focus at a point of the picture.
enum FocusState {
  /// The focus request is out; no `lens` change has answered yet.
  focusing,

  /// The camera reported the point in focus.
  focused,

  /// The camera could not focus there, or no result came in time.
  missed,
}

/// Where a focus was asked for and how it went, for drawing on the picture.
@immutable
final class FocusMark {
  /// A mark at [at] in [state].
  const new(this.at, this.state);

  /// 0..1 of the frame as the camera sends it (before any turn for
  /// [CameraLiveView.orientation]), origin top-left.
  final Offset at;

  /// How the focus at [at] went.
  final FocusState state;
}

/// Live view over the camera's Wi-Fi for one session (mock `b-shoot`,
/// remote-shooting.md): the MJPEG picture from `GET /v1/liveview`, tap to
/// focus (`POST /v1/lens/focus pos=X,Y`), the exposure settings from
/// `/v1/props` and their lists, changed with `PUT /v1/params/camera`, and
/// the pictures taken meanwhile, from the change WebSocket.
///
/// It runs between [start] and [stop]: the app starts it while live view
/// is wanted and the camera's Wi-Fi is up, and stops it otherwise. The
/// pictures it has ([shots]) are followed while stopped too.
final class CameraLiveView extends ChangeNotifier {
  new _(this._session, this._camera, this.settingsPoll, this._body) {
    _sessionEvents = _session.events.listen((e) {
      // Each Wi-Fi join opens a new socket; [start] takes it while live
      // view runs, and the [shots] of a stopped one need it here.
      if (e.kind == 'changes.open' && _shots.isNotEmpty) _watchChanges();
    });
  }

  final GrSession _session;
  final GrCameraEnvironment _camera;
  final CameraBody Function() _body;
  late final StreamSubscription<GrSessionEvent> _sessionEvents;

  /// The newest frame; changes many times a second, so it is separate from
  /// this notifier.
  ValueListenable<LiveViewFrame?> get frame => _frame;
  final _frame = ValueNotifier<LiveViewFrame?>(null);

  bool _started = false;
  bool _closed = false;
  GrChangesSocket? _socket;
  StreamSubscription<GrChangeEvent>? _changes;
  LiveViewStream? _stream;
  bool _opening = false;
  int _run = 0;
  Timer? _retry;

  /// The focus the camera is running: its point, and the `captureId` of
  /// its answer once that came. One at a time; see [focusAt].
  (Offset, String?)? _focusing;

  /// The newest tap made while [_focusing]; sent when that ends.
  Offset? _nextFocus;

  /// Ends [_focusing] if no `lens` change comes.
  Timer? _focusWait;

  /// `lens` changes that came while [_focusing] waited for its answer:
  /// they travel on the WebSocket, the answer on another connection, so
  /// either may come first. Matched by `captureId` once the answer is in.
  final _earlyLens = <(String?, bool)>[];

  /// Bumped by [stop] and each focus request, so an answer from an earlier
  /// request or before a stop is dropped.
  int _focusRun = 0;

  /// Counts focus lock/unlock/shoot mutations and WebSocket focus changes so
  /// an older `/v1/props` read does not overwrite newer GR II focus-lock state.
  int _focusChanges = 0;

  /// True while a GR II [focusAt] started from an already-locked state has not
  /// yet observed the camera drop the previous lock (`focusLocked: false`).
  bool _focusAwaitingUnlock = false;

  /// Completes when the active focus chain ([_focusing] and any queued
  /// [_nextFocus]) finishes, or when live view stops.
  Completer<void>? _focusDone;

  final _settings = SettingWrites();
  FocusMark? _focus;

  /// See [shots]; replaced when it changes, never changed in place.
  List<CameraFile> _shots = const [];
  String? _streamError;

  /// Whether [start] was called and [stop] not since.
  bool get started => _started;

  /// Frames are coming in.
  bool get streaming => _frame.value != null && _stream != null;

  /// Why the last stream ended; cleared by the next frame.
  String? get streamError => _streamError;

  /// `/v1/props` with the exposure settings and their lists, and changes
  /// not answered yet.
  GrProps? get props => _settings.props;

  /// The focus running or waiting ([FocusState.focusing], at the newest
  /// tap), else the result of the last one; null when the last one ended
  /// without a result, and after [stop].
  FocusMark? get focus => _focus;

  /// The files the camera reported as added while live view ran (pictures
  /// taken from the app or on the camera), oldest first, without those it
  /// reported deleted since, also after [stop]: a deleted file is not a
  /// picture to show on the next [start]. A RAW+JPEG picture is two of
  /// them. Each is named as the library lists it, so its image and info
  /// come from there. They stay through [stop] and the next [start];
  /// [forgetShots] empties them. Another list each time it changes.
  ///
  /// Deletes are known from the change WebSocket only, so a file deleted
  /// while the Wi-Fi was down stays.
  List<CameraFile> get shots => _shots;

  /// Empties [shots].
  void forgetShots() {
    if (_shots.isEmpty) return;
    _log('shots.forgotten', {'files': _shots.length});
    _shots = const [];
    if (!_closed) notifyListeners();
  }

  /// How the camera is held, from `/v1/props` and the `cameraDirect`
  /// change (remote-shooting.md §1.5); null until the settings are read,
  /// and when the camera does not say. [frame]s come as the sensor sees
  /// them; turned by [GrCameraOrientation.quarterTurns] they show upright.
  GrCameraOrientation? get orientation => _orientation;
  GrCameraOrientation? _orientation;

  /// Counts `cameraDirect` orientations, so that a settings read started
  /// before one does not put the older orientation back.
  int _orientationChanges = 0;

  /// Whether [setSetting] can send a change now: live view runs and has
  /// read the settings.
  bool get canChangeSettings => _http != null && _settings.props != null;

  /// Whether an HTTP shutter release ([shoot]) is currently running.
  bool get capturing => _capturing;
  bool _capturing = false;

  /// Whether focus is currently locked on a GR II (`focusLocked`).
  bool get focusLocked => _focusLocked;
  bool _focusLocked = false;

  /// Releases a held focus lock on a GR II (`POST /v1/lens/focus/unlock`).
  Future<void> unlockFocus() async {
    final http = _http;
    if (http == null ||
        !_focusLocked ||
        !_body().supports(CameraFeature.httpFocusLock)) {
      return;
    }
    _focusChanges++;
    try {
      await http.focusUnlockGr2();
      _focusAwaitingUnlock = false;
      _focusLocked = false;
      _focus = null;
      _log('focus.unlock', {});
      if (!_closed) notifyListeners();
    } on Object catch (e) {
      _log('focus.unlockFailed', {'error': '$e'});
    }
  }

  /// Whether [key] can be changed in the camera's current mode. Cameras with
  /// [CameraFeature.modeFilteredExposureLists] (GR III/IV) narrow each list
  /// to the editable choices; GR II firmware 3.00 always returns the full
  /// `avList`, `tvList` and `xvList` in still modes even when the mode fixes
  /// them (research/protocol/gr2-http-api.md §5.2, §5.4).
  bool isSettingEditable(String key) {
    if (!modeSettled && modeSettings.contains(key)) return false;
    final props = _settings.props;
    final options = props?.setting(key)?.options;
    if (options == null || options.length <= 1) return false;
    if (_body().supports(CameraFeature.modeFilteredExposureLists)) return true;
    final mode = props?.exposureMode;
    return switch (key) {
      'av' => mode == 'AV' || mode == 'TAV' || mode == 'M',
      'tv' => mode == 'TV' || mode == 'TAV' || mode == 'M',
      'xv' => mode != 'M',
      'sv' => mode != 'movie',
      _ => true,
    };
  }

  /// Whether [shoot] can release the shutter over HTTP now.
  bool get canShoot =>
      _http != null &&
      _body().supports(CameraFeature.httpShutter) &&
      !_capturing;

  /// Whether tap-to-focus is supported in the camera's current mode.
  /// GR II returns 412 for touch focus in MF, tracking AF, or movie mode
  /// (research/protocol/gr2-http-api.md §8.5).
  bool get canFocus {
    if (_http == null) return false;
    if (!_body().supports(CameraFeature.httpFocusLock)) return true;
    final p = _settings.props;
    if (p == null) return true;
    return p.focusMode != 'MF' &&
        p.afMode != 'tracking' &&
        p.exposureMode != 'movie';
  }

  /// Releases the shutter over HTTP on cameras with [CameraFeature.httpShutter]
  /// (GR II). In movie mode, toggles recording with `/v1/camera/shoot/start`
  /// and `/v1/camera/shoot/finish`. In still mode, calls `/v1/camera/shoot`
  /// with `af=camera` when focus is locked or `af=on` otherwise.
  Future<void> shoot() async {
    final http = _http;
    if (http == null ||
        !_body().supports(CameraFeature.httpShutter) ||
        _capturing) {
      return;
    }
    final isMovie = _settings.props?.exposureMode == 'movie';
    final movieBusy = isMovie && _settings.props?.state == 'busy';
    _capturing = true;
    notifyListeners();
    final watch = Stopwatch()..start();
    try {
      if (isMovie) {
        if (movieBusy) {
          await http.shootFinish();
          _log('httpShutter.movieFinish', {'ms': watch.elapsedMilliseconds});
        } else {
          await http.shootStart();
          _log('httpShutter.movieStart', {'ms': watch.elapsedMilliseconds});
        }
      } else {
        // Wait for any in-flight tap-to-focus lock to settle so the shutter
        // sends `af=camera` on the tapped point instead of `af=on`, which
        // would drop the touch focus and refocus elsewhere
        // (research/protocol/gr2-http-api.md §8.2).
        while (_focusDone != null) {
          await _focusDone!.future;
          if (_closed || _http == null) return;
        }
        final activeHttp = _http;
        if (activeHttp == null) return;
        _focusChanges++;
        final af = _focusLocked ? GrShootAf.camera : GrShootAf.on;
        final result = await activeHttp.shoot(af: af);
        _log('httpShutter.still', {
          'af': af.name,
          'ms': watch.elapsedMilliseconds,
          'captured': result.captured,
          'focused': result.focused,
          'focusLocked': result.fields.boolean('focusLocked'),
        });
        // Do not force `_focusLocked = false` here: `af=camera` releases with
        // the held lock (research/protocol/gr2-http-api.md §8.2) and the HTTP
        // reply reports pre-capture state. Subsequent WebSocket `camera`
        // changes and `/v1/props` reads keep `_focusLocked` aligned with the
        // camera.
        unawaited(_refreshProps(activeHttp, 'shoot'));
        return;
      }
      unawaited(_refreshProps(http, 'shoot'));
    } on Object catch (e) {
      _log('httpShutter.failed', {
        'ms': watch.elapsedMilliseconds,
        'error': '$e',
      });
      rethrow;
    } finally {
      _capturing = false;
      if (!_closed) notifyListeners();
    }
  }

  /// The camera's HTTP client while live view runs.
  GrHttpClient? get _http => _started && !_closed ? _session.http : null;

  /// Live view is wanted and the camera's Wi-Fi is up: opens the stream
  /// (and opens it again 2 s after it ends), reads the settings, polls them
  /// every [settingsPoll] and follows the change WebSocket. Call again
  /// after the Wi-Fi comes back; calls while running change nothing.
  void start() {
    if (_closed) return;
    if (!_started) _camera.event('shoot.liveview.start');
    _started = true;
    if (_stream == null && !_opening && _retry == null) unawaited(_open());
    // Each Wi-Fi join opens a new socket.
    if (_changes == null || !identical(_socket, _session.changes)) {
      _watchChanges();
    }
  }

  /// Stops the stream, the polls and every focus, and forgets the
  /// settings: they are read again on the next [start] (the mode dial or
  /// another session may change them meanwhile). The change WebSocket is
  /// still followed for deletes of [shots].
  void stop() {
    if (!_started) return;
    _camera.event('shoot.liveview.stop');
    _started = false;
    _stop();
    if (!_closed) notifyListeners();
  }

  /// Focuses on [at] (0..1 of the frame as sent, see [FocusMark.at]: Image
  /// Sync sends the point in the frame's own layout, remote-shooting.md
  /// §3.2), one focus at a time. The GR IV holds a focus sent while one
  /// runs until that one ends, and live view
  /// stalls through all of them (GR IV HDF, 2026-11-08: a 0.9-2 s gap per
  /// focus, 8.8 s after a quick series of taps). A tap meanwhile moves the
  /// mark and is sent when the running focus ends; only the newest one.
  Future<void> focusAt(Offset at) async {
    final http = _http;
    if (http == null || !canFocus) {
      if (_focusing == null) _completeFocusDone();
      if (_focus?.state == FocusState.focusing) {
        _focus = null;
        if (!_closed) notifyListeners();
      }
      return;
    }
    _focus = FocusMark(at, FocusState.focusing);
    notifyListeners();
    if (_focusing != null) {
      _log('focus.queued', {'x': at.dx, 'y': at.dy});
      _nextFocus = at;
      return;
    }
    _focusDone ??= Completer<void>();
    _focusing = (at, null);
    final run = ++_focusRun;
    final watch = Stopwatch()..start();
    final pos = GrFocusPoint.normalized(
      at.dx.clamp(0.0, 1.0),
      at.dy.clamp(0.0, 1.0),
    );
    final useLock = _body().supports(CameraFeature.httpFocusLock);
    final wasLocked = _focusLocked;
    if (useLock) {
      _focusChanges++;
      _focusAwaitingUnlock = wasLocked;
    }
    try {
      final r = useLock
          ? await http.focusLockGr2(pos)
          : await http.focus(pos: pos);
      _log('focus', {
        'pos': pos.wire,
        'ms': watch.elapsedMilliseconds,
        if (useLock) 'route': 'lock',
        'captureId': r.captureId,
        'focused': r.focused,
        'focusLocked': r.focusLocked,
        'running': r.focusRunning,
      });
      if (run != _focusRun || _closed || _focusing == null) return;
      if (useLock) {
        _focusChanges++;
        // GR II posts focus/lock to the capture task and answers immediately
        // without waiting for AF to finish (research/protocol/gr2-http-api.md
        // §8.1, §8.4), so `focusLocked: false` is the pre-lock state rather
        // than a miss. Only accept the HTTP reply as the result when it
        // transitioned from unlocked to locked; otherwise wait for the
        // WebSocket `camera` change or a subsequent `/v1/props` poll.
        if (!wasLocked && r.focusLocked == true && r.focused != null) {
          _focusAwaitingUnlock = false;
          _focusLocked = true;
          _focusEnded(r.focused! ? FocusState.focused : FocusState.missed);
          return;
        }
      } else if (r.focused case final focused? when r.focusRunning != true) {
        _focusEnded(focused ? FocusState.focused : FocusState.missed);
        return;
      }
      // GR II answers `POST /v1/lens/focus/lock` immediately and reports the
      // result over WebSocket `camera` (`focused`, `focusLocked`,
      // research/protocol/gr2-http-api.md §8.4, §10) and `/v1/props`.
      // GR IV answers `POST /v1/lens/focus` with a `captureId` only
      // (`ShootResponse`, remote-shooting.md §3.1); the result is a `lens`
      // change, which may already be here.
      final id = r.captureId;
      _focusing = (at, id);
      if (!useLock) {
        for (final (lensId, focused) in _earlyLens.reversed) {
          if (_sameFocus(id, lensId)) {
            _log('focus.earlyLens', {'captureId': lensId, 'focused': focused});
            _focusEnded(focused ? FocusState.focused : FocusState.missed);
            return;
          }
        }
      }
      _earlyLens.clear();
      _focusWait = Timer(_lensWait, () {
        _log('focus.noLens', {'captureId': id});
        _focusEnded(null);
      });
    } on Object catch (e) {
      _log('focus', {'ms': watch.elapsedMilliseconds, 'error': '$e'});
      if (run != _focusRun || _closed || _focusing == null) return;
      if (useLock) {
        _focusChanges++;
        _focusAwaitingUnlock = false;
        _focusLocked = wasLocked;
      }
      _focusEnded(FocusState.missed);
    }
  }

  /// Without a `lens` change by then, the focus counts as ended with no
  /// result. Longer than the 2 s longest single-focus stall seen. \[design\]
  static const _lensWait = Duration(seconds: 3);

  /// Whether a `lens` change with [lensId] is the focus answered with
  /// [answerId]; either may lack one.
  static bool _sameFocus(String? answerId, String? lensId) =>
      answerId == null || lensId == null || answerId == lensId;

  void _completeFocusDone() {
    final done = _focusDone;
    _focusDone = null;
    if (done != null && !done.isCompleted) done.complete();
  }

  /// The running focus ended with [result] (null: unknown). Sends the
  /// tap that waited, if any.
  void _focusEnded(FocusState? result) {
    final at = _focusing?.$1;
    _focusWait?.cancel();
    _focusWait = null;
    _focusing = null;
    _focusAwaitingUnlock = false;
    _earlyLens.clear();
    final next = _nextFocus;
    _nextFocus = null;
    if (_closed) {
      _completeFocusDone();
      return;
    }
    if (next != null) {
      unawaited(focusAt(next));
      return;
    }
    _completeFocusDone();
    if (result == null || at == null) {
      _focus = null;
    } else {
      _focus = FocusMark(at, result);
    }
    notifyListeners();
  }

  /// Sets an exposure setting to one of the values its list offers. [props]
  /// show [value] at once and go back if the camera refuses it; this throws
  /// then. Does nothing unless [canChangeSettings].
  Future<void> setSetting(String key, String value) async {
    final http = _http;
    if (http == null || _settings.props == null) return;
    final change = _settings.begin(key, value);
    notifyListeners();
    final watch = Stopwatch()..start();
    try {
      // The answer is props-shaped (remote-shooting.md §4.2).
      var answer = await http.setCameraParams({key: value});
      _log('setting', {
        'key': key,
        'value': value,
        'ms': watch.elapsedMilliseconds,
        'current': answer.raw[key],
        'listLength': switch (answer.raw['${key}List']) {
          final List<Object?> l => l.length,
          _ => null,
        },
      });
      if (answer.setting(key) == null) {
        answer = await http.props();
        _session.recordProps(answer);
      }
      if (_closed) return;
      _settings.succeeded(change, key, answer);
      notifyListeners();
    } on Object catch (e) {
      _log('setting', {
        'key': key,
        'value': value,
        'ms': watch.elapsedMilliseconds,
        'error': '$e',
      });
      if (_closed) rethrow;
      _settings.failed(change, key);
      notifyListeners();
      // A refusal can mean the lists are out of date (the mode dial moved).
      unawaited(_refreshProps(http, 'refused'));
      rethrow;
    }
  }

  void _log(String kind, Map<String, Object?> fields) =>
      _camera.event('shoot.$kind', fields);

  Future<void> _open() async {
    final http = _http;
    if (http == null) return;
    final run = ++_run;
    _opening = true;
    try {
      // Settings first: the readouts and chips need them, and a camera
      // that answers props is up for the stream too.
      if (_settings.props == null) {
        final since = _settings.startRead();
        final changes = _orientationChanges;
        final focusChanges = _focusChanges;
        final props = await http.props();
        _session.recordProps(props);
        if (changes == _orientationChanges && props.cameraOrientation != null) {
          _setOrientation(props.cameraOrientation, 'props');
        }
        if (focusChanges == _focusChanges) {
          _syncFocusFromProps(props, reason: 'props');
        }
        // Image Sync honours a tap only in AF and inside
        // `focusEffectiveArea` (remote-shooting.md §3.1-3.2).
        _log('props.focus', {
          for (final MapEntry(:key, :value) in props.raw.entries)
            if (key.toLowerCase().contains('focus')) key: value,
        });
        _settings.read(props, since: since);
      }
      if (!_current(run)) return;
      notifyListeners();
      final stream = await http.openLiveView();
      if (!_current(run)) {
        unawaited(stream.close());
        return;
      }
      _stream = stream;
      unawaited(_pollSettings(run));
      var last = DateTime.now();
      stream.frames.listen(
        (f) {
          if (!_current(run)) return;
          final now = DateTime.now();
          final gap = now.difference(last).inMilliseconds;
          last = now;
          // Pauses show up on hardware only (focus, settings).
          if (gap > 300) _log('liveview.gap', {'ms': gap});
          _streamError = null;
          final first = _frame.value == null;
          _frame.value = f;
          if (first) notifyListeners();
        },
        onError: (Object e) {
          if (_current(run)) _streamError = '$e';
        },
        onDone: () => _ended(run),
      );
    } on Object catch (e) {
      if (!_current(run)) return;
      _streamError = '$e';
      _ended(run);
    } finally {
      if (run == _run) _opening = false;
    }
  }

  bool _current(int run) => !_closed && _started && run == _run;

  /// How often the settings are read while the stream runs \[design\]. A
  /// GR IV HDF pushed no `camera` change for mode dial moves (2026-11-08),
  /// so the values the camera picks itself (shutter speed in Av, auto
  /// ISO) and lists it reported mid-switch are only seen by reading again.
  final Duration settingsPoll;

  Future<void> _pollSettings(int run) async {
    while (true) {
      await Future<void>.delayed(settingsPoll);
      final http = _http;
      if (!_current(run) || http == null) return;
      await _refreshProps(http, 'poll');
    }
  }

  /// The stream ended (the camera stopped it, or Wi-Fi went): open it
  /// again after a pause while live view still runs. \[design\]
  void _ended(int run) {
    if (!_current(run)) return;
    _log('liveview.ended', {'error': _streamError});
    _stream = null;
    _frame.value = null;
    notifyListeners();
    _retry ??= Timer(const Duration(seconds: 2), () {
      _retry = null;
      if (!_closed && _started) start();
    });
  }

  void _stop() {
    _run++;
    _retry?.cancel();
    _retry = null;
    _opening = false;
    final stream = _stream;
    _stream = null;
    if (stream != null) unawaited(stream.close());
    _frame.value = null;
    // Read again on the next start: the settings may change meanwhile
    // (mode dial, or another session).
    _settings.clear();
    _focus = null;
    _focusLocked = false;
    _focusAwaitingUnlock = false;
    _orientation = null;
    _focusRun++;
    _focusChanges++;
    _focusWait?.cancel();
    _focusWait = null;
    _focusing = null;
    _earlyLens.clear();
    _nextFocus = null;
    _completeFocusDone();
  }

  void _watchChanges() {
    unawaited(_changes?.cancel());
    _changes = null;
    final socket = _session.changes;
    _socket = socket;
    if (socket == null || _closed) return;
    _changes = socket.events.listen(_onChange);
  }

  void _onChange(GrChangeEvent e) {
    // The one change a stopped live view follows: [shots] outlive a stop.
    if (e case GrStorageChange(:final path?, action: 'delete')) {
      _shotDeleted(_listed(path, e.storage));
      return;
    }
    final http = _http;
    if (http == null) return;
    switch (e) {
      case GrCameraChange():
        _log('change', {
          'changed': 'camera',
          if (e.focused != null) 'focused': e.focused,
          if (e.focusLocked != null) 'focusLocked': e.focusLocked,
        });
        if (_body().supports(CameraFeature.httpFocusLock) &&
            (e.focused != null || e.focusLocked != null)) {
          _focusChanges++;
          final locked = e.focusLocked ?? false;
          final wasLocked = _focusLocked;
          if (_focusing != null) {
            if (!locked) {
              _focusAwaitingUnlock = false;
              _focusLocked = false;
              notifyListeners();
            } else if (!_focusAwaitingUnlock) {
              _focusLocked = true;
              if (e.focused != null) {
                _focusEnded(
                  e.focused! ? FocusState.focused : FocusState.missed,
                );
              } else {
                notifyListeners();
              }
            }
          } else {
            _focusLocked = locked;
            if (wasLocked && !locked) {
              _focus = null;
            }
            notifyListeners();
          }
        }
        unawaited(_refreshProps(http, 'cameraChange'));
      case GrCameraDirectChange(:final cameraOrientation?):
        _orientationChanges++;
        if (_setOrientation(cameraOrientation, 'cameraDirect')) {
          notifyListeners();
        }
      case GrOrientationChange(:final cameraOrientation?):
        _orientationChanges++;
        if (_setOrientation(cameraOrientation, 'orientation')) {
          notifyListeners();
        }
      case GrLensChange(:final focused?, :final captureId):
        _log('lens', {'captureId': captureId, 'focused': focused});
        // `"0"` is not a client's focus (Image Sync ignores it,
        // remote-shooting.md §2.3).
        final running = _focusing;
        if (running == null || captureId == '0') return;
        if (_focusWait == null) {
          _earlyLens.add((captureId, focused));
          return;
        }
        if (!_sameFocus(running.$2, captureId)) return;
        _focusEnded(focused ? FocusState.focused : FocusState.missed);
      case GrStorageChange(:final path?):
        _shotAdded(_listed(path, e.storage));
      case GrStorageChange() when _body().supports(CameraFeature.httpShutter):
        // GR II's `storage` change names no file
        // (research/protocol/gr2-http-api.md §10); read the newest shot from
        // `GET /v1/photos/latest/info`.
        unawaited(_fetchLatestShot(http));
      default:
    }
  }

  Future<void> _fetchLatestShot(GrHttpClient http) async {
    try {
      final info = await http.latestPhotoInfo();
      if (_closed) return;
      final dir = info.dir;
      final file = info.file;
      if (dir == null || file == null) return;
      final path = GrPhotoPath.tryParseCamera('$dir/$file');
      if (path != null) _shotAdded(_listed(path, null));
    } on Object catch (e) {
      _log('latestShot.failed', {'error': '$e'});
    }
  }

  /// Exposure settings whose lists the mode dial decides: they cannot be
  /// changed from when the dial moves until the camera has reported them
  /// for the new mode.
  static const modeSettings = {'av', 'tv', 'sv', 'xv'};

  /// Whether [modeSettings] are as the camera reported them for the
  /// current mode dial position.
  bool get modeSettled => _settings.modeSettled;

  bool _settling = false;

  /// The last settings read, as logged.
  String? _lastProps;

  /// The mode dial moved (BLE Shooting Mode): locks [modeSettings] at once
  /// and reads the settings until a read started after the move is in.
  /// Does nothing until live view has read them once.
  void _modeChanged() {
    if (!_started || _closed || _settings.props == null) return;
    _log('modeDial.lock', {'keys': modeSettings.toList()});
    _settings.modeChanged();
    notifyListeners();
    unawaited(_settleMode());
  }

  Future<void> _settleMode() async {
    if (_settling) return;
    _settling = true;
    try {
      // A read can be dropped (a change was answered meanwhile) or fail;
      // either way the lock stays until one for this mode is used.
      while (!_closed && _started && !_settings.modeSettled) {
        final http = _http;
        if (http == null) return;
        if (!await _refreshProps(http, 'modeDial')) {
          await Future<void>.delayed(const Duration(seconds: 1));
        }
      }
      if (_started && _settings.modeSettled) _log('modeDial.settled', {});
    } finally {
      _settling = false;
    }
  }

  /// Reads the settings; false when the camera did not answer.
  Future<bool> _refreshProps(GrHttpClient http, String reason) async {
    final since = _settings.startRead();
    final changes = _orientationChanges;
    final focusChanges = _focusChanges;
    try {
      final props = await http.props();
      if (_closed) return true;
      _session.recordProps(props);
      if (changes == _orientationChanges && props.cameraOrientation != null) {
        _setOrientation(props.cameraOrientation, reason);
      }
      if (focusChanges == _focusChanges) {
        _syncFocusFromProps(props, reason: reason);
      }
      final summary = {
        'exposureMode': props.exposureMode,
        for (final key in const ['av', 'tv', 'sv', 'xv']) ...{
          key: props.setting(key)?.current,
          '${key}List': props.setting(key)?.options?.length,
        },
      };
      // Polls are logged only when something changed.
      final text = jsonEncode(summary);
      if (reason != 'poll' || text != _lastProps) {
        _log('props', {'reason': reason, ...summary});
      }
      _lastProps = text;
      _settings.read(props, since: since);
      notifyListeners();
      return true;
    } on Object catch (e) {
      _log('props.failed', {'reason': reason, 'error': '$e'});
      // The next change or setting tries again.
      return false;
    }
  }

  /// Reconciles GR II focus-lock state from `/v1/props` (`focused`,
  /// `focusLocked`) when a WebSocket `camera` notification was missed,
  /// unavailable, or not sent after a release.
  void _syncFocusFromProps(GrProps props, {required String reason}) {
    final locked = props.focusLocked;
    if (locked == null || !_body().supports(CameraFeature.httpFocusLock)) {
      return;
    }
    final wasLocked = _focusLocked;
    if (_focusing != null) {
      if (!locked) {
        _focusAwaitingUnlock = false;
        _focusLocked = false;
        return;
      }
      if (!_focusAwaitingUnlock || (reason == 'poll' && _focusWait != null)) {
        _focusAwaitingUnlock = false;
        _focusLocked = true;
        _log('focus.propsSync', {
          'from': wasLocked,
          'to': true,
          'focused': props.focused,
          'reason': reason,
        });
        _focusEnded(
          props.focused == true ? FocusState.focused : FocusState.missed,
        );
      }
      return;
    }
    if (wasLocked != locked) {
      _log('focus.propsSync', {
        'from': wasLocked,
        'to': locked,
        'focused': props.focused,
        'reason': reason,
      });
    }
    _focusLocked = locked;
    if (wasLocked && !locked) {
      _focus = null;
    }
  }

  /// Takes [value] as how the camera is held; true when that changed it.
  bool _setOrientation(GrCameraOrientation? value, String reason) {
    if (value == _orientation) return false;
    _log('orientation', {
      'from': _orientation?.wire,
      'to': value?.wire,
      'reason': reason,
    });
    _orientation = value;
    return true;
  }

  /// [path] on [storage], as a `storage` change names them, as the library
  /// lists it: a camera listed without `storage=` ([listedStorages]) has
  /// its files without one.
  CameraFile _listed(GrPhotoPath path, String? storage) => CameraFile(
    listedStorages(
          _session.props,
          singleStorage: _body().supports(
            CameraFeature.singleActiveStorageListing,
          ),
        ).contains(null)
        ? null
        : storage,
    path,
  );

  void _shotAdded(CameraFile file) {
    if (_shots.contains(file)) return;
    _shots = List.unmodifiable([..._shots, file]);
    _log('shot.added', {'file': '$file', 'shots': _shots.length});
    notifyListeners();
  }

  /// The camera deleted [file] (on the body, or by another app).
  void _shotDeleted(CameraFile file) {
    if (!_shots.contains(file)) return;
    _shots = List.unmodifiable([
      for (final shot in _shots)
        if (shot != file) shot,
    ]);
    _log('shot.deleted', {'file': '$file', 'shots': _shots.length});
    notifyListeners();
  }

  void _close() {
    _started = false;
    _stop();
    unawaited(_sessionEvents.cancel());
    unawaited(_changes?.cancel());
    _changes = null;
    _socket = null;
    _closed = true;
  }
}

/// Creates the live view of [session], judging what the camera supports by
/// [body]. Used by `CameraSession` only.
CameraLiveView createCameraLiveView(
  GrSession session,
  GrCameraEnvironment camera, {
  required CameraBody Function() body,
  Duration settingsPoll = const Duration(seconds: 1),
}) => CameraLiveView._(session, camera, settingsPoll, body);

/// What `CameraSession` does to its live view. Not exported.
extension CameraLiveViewInternals on CameraLiveView {
  /// The mode dial moved (BLE Shooting Mode).
  void modeChanged() => _modeChanged();

  /// The session ended: stops everything and notifies no more.
  void close() => _close();
}
