import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/src/connection/domain/camera_error_code.dart';
import 'package:grphoto/src/connection/domain/connection_controller.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';
import 'package:grphoto/src/connection/domain/idle_disconnect.dart';
import 'package:grphoto/src/library/domain/shot.dart';

enum LiveViewPhase {
  off,

  /// Waiting for the camera's Wi-Fi (joining, or the join failed:
  /// [ConnectionController.failure]).
  joining,

  /// Wi-Fi is up; opening the stream, or opening it again after it ended.
  starting,

  streaming,
}

/// Why [LiveViewController.setSetting] did not change a setting.
sealed class SettingRefusal {
  const new();
}

final class SettingRefusalNotOnWifi extends SettingRefusal {
  const new();
}

final class SettingRefusalByCamera extends SettingRefusal {
  const new(this.code);

  /// The error's technical code ([cameraErrorCode]); null when it has none.
  final String? code;
}

/// Live view on the Shoot tab: wanting it joins the camera's Wi-Fi, and the
/// session's [CameraLiveView] runs while the Wi-Fi is up.
///
/// Not wanting it (another tab or mode, or the app no longer in front)
/// stops live view and leaves the Wi-Fi up for the next page that needs it
/// ([ConnectionController.leaveUnusedWifi] leaves it). \[design\] While it
/// streams it holds the Wi-Fi ([IdleDisconnect.hold]): watching is use.
///
/// The pictures taken ([taken]) are kept until live view is left
/// ([forgetShots], and when the camera's pages close): through the app
/// leaving the front and the Wi-Fi going and coming back. \[design\]
final class LiveViewController extends ChangeNotifier {
  new({required this.connection, required this._idle}) {
    connection.addListener(_sync);
    _wifiUp = connection.wifiUp.listen((_) => _sync());
  }

  final ConnectionController connection;
  final IdleDisconnect _idle;

  /// Ends the hold on the Wi-Fi; null while not streaming.
  VoidCallback? _release;

  /// The newest frame; changes many times a second, so it is separate from
  /// this notifier.
  final frame = ValueNotifier<LiveViewFrame?>(null);

  late final StreamSubscription<void> _wifiUp;
  CameraLiveView? _live;
  bool _wanted = false;
  bool _covered = false;
  bool _askedToJoin = false;
  bool _disposed = false;

  /// The files last grouped into [_taken].
  List<CameraFile>? _takenFiles;
  List<Shot> _taken = const [];

  /// The focus result [_focusClear] hides, and one it has hidden.
  FocusMark? _timedFocus;
  FocusMark? _hiddenFocus;
  Timer? _focusClear;

  LiveViewPhase get phase {
    if (!_wanted) return LiveViewPhase.off;
    if (connection.status != ConnectionStatus.connected) {
      return LiveViewPhase.joining;
    }
    return _live?.streaming ?? false
        ? LiveViewPhase.streaming
        : LiveViewPhase.starting;
  }

  /// Why the last stream ended; cleared by the next frame.
  String? get streamError => _live?.streamError;

  /// `/v1/props` with the exposure settings and their lists, and changes
  /// not answered yet.
  GrProps? get props => _live?.props;

  /// The setting [key] with its values, while the camera's current exposure
  /// mode lets it change; null otherwise.
  GrSetting? editableSetting(String key) =>
      _live?.isSettingEditable(key) ?? false ? props?.setting(key) : null;

  /// Whether an HTTP shutter release ([shoot]) can fire now (GR II).
  bool get canShoot => _live?.canShoot ?? false;

  /// Whether an HTTP shutter release is running (GR II).
  bool get capturing => _live?.capturing ?? false;

  /// Whether tap-to-focus is allowed in the camera's current mode.
  bool get canFocus => _live?.canFocus ?? false;

  /// Whether focus is locked on a GR II (`focusLocked`).
  bool get focusLocked => _live?.focusLocked ?? false;

  /// Releases the shutter over HTTP (GR II).
  Future<void> shoot() async {
    await _live?.shoot();
  }

  /// Releases a held focus lock on a GR II.
  Future<void> unlockFocus() async {
    await _live?.unlockFocus();
  }

  /// The focus mark to show: a result goes 2 s after it came, except while
  /// focus is locked on a GR II.
  FocusMark? get focus {
    final f = _live?.focus;
    return identical(f, _hiddenFocus) ? null : f;
  }

  /// The pictures taken since live view was opened, newest first, as the
  /// Library shows them: a RAW+JPEG pair is one. See [CameraLiveView.shots].
  List<Shot> get taken {
    final files = _live?.shots ?? const [];
    if (!identical(files, _takenFiles)) {
      _takenFiles = files;
      _taken = groupShots(files);
    }
    return _taken;
  }

  void forgetShots() => _live?.forgetShots();

  /// See [CameraLiveView.orientation].
  GrCameraOrientation? get orientation => _live?.orientation;

  /// Whether [CameraLiveView.modeSettings] are as the camera reported them
  /// for the current mode dial position.
  bool get modeSettled => _live?.modeSettled ?? false;

  bool get wanted => _wanted;

  set wanted(bool value) {
    if (_wanted == value) return;
    _wanted = value;
    connection.liveViewWanted = value;
    _askedToJoin = false;
    if (!value) _live?.stop();
    _sync();
  }

  /// Whether a page lies over live view (the viewer of [taken]). Live
  /// view stops under it and starts again when it goes \[design\]: nobody
  /// sees the picture then, and the camera's Wi-Fi is left to the page's
  /// own requests. It is still [wanted], which keeps the Wi-Fi.
  bool get covered => _covered;

  set covered(bool value) {
    if (_disposed || _covered == value) return;
    _covered = value;
    _sync();
  }

  void retryJoin() {
    if (!_wanted) return;
    unawaited(connection.joinWifi());
  }

  /// Null without a session.
  CameraLiveView? get cameraLiveView => _live;

  /// Sets an exposure setting to one of the values its list offers. The
  /// readouts show [value] at once and go back if the camera refuses it;
  /// returns why then.
  Future<SettingRefusal?> setSetting(String key, String value) async {
    final live = _live;
    if (live == null || !live.canChangeSettings) {
      return const SettingRefusalNotOnWifi();
    }
    try {
      await live.setSetting(key, value);
      return null;
    } on Object catch (e) {
      if (_disposed) return null;
      return SettingRefusalByCamera(cameraErrorCode(e));
    }
  }

  void _sync() {
    if (_disposed) return;
    _attach(connection.cameraSession?.liveView);
    final live = _live;
    if (!_wanted) {
      _changed();
      return;
    }
    switch (connection.status) {
      case ConnectionStatus.bluetooth when connection.tab == null:
        // The user left the Wi-Fi under a page that stayed open: only
        // choosing the page again joins.
        _askedToJoin = false;
        live?.stop();
      case ConnectionStatus.bluetooth when !_askedToJoin:
        // A failed join is not repeated by itself; [retryJoin] does.
        _askedToJoin = true;
        if (connection.failure == null) {
          unawaited(connection.joinWifi(byUser: false));
        }
      case ConnectionStatus.offline when connection.isWifiOnly && !_askedToJoin:
        _askedToJoin = true;
        if (connection.failure == null) {
          unawaited(connection.joinWifi(byUser: false));
        }
      case ConnectionStatus.connected:
        // Wi-Fi the user leaves from here is not joined again by itself.
        _askedToJoin = true;
        _covered ? live?.stop() : live?.start();
      case ConnectionStatus.offline ||
          ConnectionStatus.connecting ||
          ConnectionStatus.bluetooth ||
          ConnectionStatus.failed:
        live?.stop();
    }
    _changed();
  }

  void _changed() {
    _holdWhileStreaming();
    notifyListeners();
  }

  void _holdWhileStreaming() {
    if (phase == LiveViewPhase.streaming) {
      _release ??= _idle.hold();
      return;
    }
    _release?.call();
    _release = null;
  }

  void _attach(CameraLiveView? live) {
    final old = _live;
    if (identical(old, live)) return;
    if (old != null) {
      old
        ..removeListener(_onLive)
        ..stop();
      old.frame.removeListener(_onFrame);
    }
    _live = live;
    live?.addListener(_onLive);
    live?.frame.addListener(_onFrame);
    _onFrame();
    _onLive();
  }

  void _onFrame() => frame.value = _live?.frame.value;

  void _onLive() {
    if (_disposed) return;
    final f = _live?.focus;
    final locked = _live?.focusLocked ?? false;
    if (!identical(f, _timedFocus) || locked) {
      _focusClear?.cancel();
      _focusClear = null;
      _timedFocus = null;
      if (f != null && f.state != FocusState.focusing && !locked) {
        _timedFocus = f;
        _focusClear = Timer(const Duration(seconds: 2), () {
          _hiddenFocus = f;
          notifyListeners();
        });
      }
    }
    _changed();
  }

  @override
  void dispose() {
    _disposed = true;
    _release?.call();
    if (_wanted) connection.liveViewWanted = false;
    connection.removeListener(_sync);
    _focusClear?.cancel();
    final live = _live;
    if (live != null) {
      live
        ..removeListener(_onLive)
        ..stop()
        ..forgetShots();
      live.frame.removeListener(_onFrame);
    }
    unawaited(_wifiUp.cancel());
    frame.dispose();
    super.dispose();
  }
}
