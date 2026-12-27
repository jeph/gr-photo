import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// What the app asks of its desktop window and of the system around it.
enum WindowAction {
  /// Moves the window with the pointer that is down.
  drag,

  /// What the system does when a title bar is double-clicked, as the user
  /// chose it in the system settings.
  titleBarDoubleClick,

  about,
  hide,
  hideOthers,
  showAll,
  quit,

  /// From now on a request to quit is answered once ([quitAnswered]); another
  /// one before that changes nothing. Closing the window is such a request.
  guardQuit,

  /// The app has decided whether to quit.
  quitAnswered,

  /// Brings the window in front of others, and back when it is minimised.
  show,
  toggleFullScreen,
  minimize,
  zoom,
  bringAllToFront,
}

/// The desktop window, whose title bar the app draws.
abstract interface class DesktopWindow {
  /// The window fills the screen, without the system's window buttons.
  ValueListenable<bool> get fullScreen;

  Future<void> perform(WindowAction action);
}

/// The macOS runner's window (`WindowPlugin`).
final class PlatformDesktopWindow implements DesktopWindow {
  new({this._channel = const MethodChannel('io.jeph.grphoto/desktop-window')}) {
    _channel.setMethodCallHandler(_onCall);
  }

  final MethodChannel _channel;
  final ValueNotifier<bool> _fullScreen = ValueNotifier(false);

  @override
  ValueListenable<bool> get fullScreen => _fullScreen;

  @override
  Future<void> perform(WindowAction action) =>
      _channel.invokeMethod<void>(action.name);

  Future<void> _onCall(MethodCall call) async {
    if (call.method != 'fullScreen') throw MissingPluginException();
    _fullScreen.value = call.arguments == true;
  }
}
