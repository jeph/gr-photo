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

  /// From now on the app answers requests to close the window
  /// ([DesktopWindow.closeRequests]) and to quit. One to quit is answered once
  /// ([quitAnswered]); another one before that changes nothing.
  guardLeaving,

  /// The app has decided whether to quit.
  quitAnswered,

  /// Brings the window in front of others, and back when it is minimised or
  /// closed.
  show,

  /// Asks the app to close the window, as its close button does.
  requestClose,

  /// Closes the window. The app goes on in the Dock, where a click opens the
  /// window again as it was left.
  close,
  toggleFullScreen,
  minimize,
  zoom,
  bringAllToFront,
}

/// The desktop window, whose title bar the app draws.
abstract interface class DesktopWindow {
  /// The window fills the screen, without the system's window buttons.
  ValueListenable<bool> get fullScreen;

  ValueListenable<bool> get closed;

  /// Tells its listeners that the user wants the window closed. It stays open
  /// until [WindowAction.close].
  Listenable get closeRequests;

  Future<void> perform(WindowAction action);
}

/// [DesktopWindow.closeRequests].
final class CloseRequests extends ChangeNotifier {
  void add() => notifyListeners();
}

/// The macOS runner's window (`WindowPlugin`).
final class PlatformDesktopWindow implements DesktopWindow {
  new({this._channel = const MethodChannel('io.jeph.grphoto/desktop-window')}) {
    _channel.setMethodCallHandler(_onCall);
  }

  final MethodChannel _channel;
  final ValueNotifier<bool> _fullScreen = ValueNotifier(false);
  final ValueNotifier<bool> _closed = ValueNotifier(false);
  final _closeRequests = CloseRequests();

  @override
  ValueListenable<bool> get fullScreen => _fullScreen;

  @override
  ValueListenable<bool> get closed => _closed;

  @override
  Listenable get closeRequests => _closeRequests;

  @override
  Future<void> perform(WindowAction action) =>
      _channel.invokeMethod<void>(action.name);

  Future<void> _onCall(MethodCall call) async {
    switch (call.method) {
      case 'fullScreen':
        _fullScreen.value = call.arguments == true;
      case 'closed':
        _closed.value = call.arguments == true;
      case 'closeRequested':
        _closeRequests.add();
      default:
        throw MissingPluginException();
    }
  }
}
