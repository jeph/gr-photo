import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:grphoto/src/cameras/domain/camera_store.dart';
import 'package:grphoto/src/connection/domain/camera_tab.dart';
import 'package:grphoto/src/connection/domain/connection_controller.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';

enum DesktopPage {
  library,
  shoot,
  looks,

  /// One saved camera ([DesktopNavigation.cameraSerial]).
  camera,
  settings,
}

/// The page the desktop window shows. Only the user changes it: a camera
/// that goes away leaves it open, and only [ConnectionController.tab] is
/// cleared.
///
/// Showing a page tells the connection what the page needs of the camera
/// ([ConnectionController.require]). So does showing it again, which tries a
/// camera that went away once more. A page open while the camera is away
/// gets what it needs when the camera is linked again, whoever starts that.
final class DesktopNavigation extends ChangeNotifier {
  new({required this._connection, required this._cameras})
    : _status = _connection.status {
    _connection.addListener(_onConnection);
    _cameras.addListener(_onCameras);
  }

  final ConnectionController _connection;
  final CameraStore _cameras;

  DesktopPage _page = DesktopPage.library;
  String? _cameraSerial;
  bool _covered = false;
  ConnectionStatus _status;
  bool _disposed = false;
  final List<Future<bool> Function()> _questions = [];
  bool _asking = false;
  bool _cameraAsked = false;
  bool _aboutAsked = false;

  /// A link was started while the window was [covered].
  bool _linkedWhileCovered = false;

  DesktopPage get page => _page;

  /// The camera shown while [page] is [DesktopPage.camera].
  String? get cameraSerial => _cameraSerial;

  /// The user asked for the camera on [page] ([connect]) since it was shown,
  /// and did not let go of it since.
  bool get cameraAsked => _cameraAsked;

  /// Something lies over the page, such as pairing. A camera linked
  /// meanwhile is asked for what the page needs only once that is gone.
  bool get covered => _covered;
  set covered(bool value) {
    if (_covered == value) return;
    _covered = value;
    notifyListeners();
    if (value || !_linkedWhileCovered) return;
    _linkedWhileCovered = false;
    _askAgain();
  }

  /// Shows [page], unless the user is asked and stays ([askBeforeLeaving]).
  /// A camera's page is shown with [showCamera].
  void show(DesktopPage page) {
    assert(page != DesktopPage.camera, 'showCamera says which camera');
    unawaited(_leaveFor(page));
  }

  /// Shows [DesktopPage.settings] at About.
  Future<void> showAbout() async {
    if (!await _leaveFor(DesktopPage.settings) || _disposed) return;
    _aboutAsked = true;
    notifyListeners();
  }

  /// Whether [showAbout] was called since this was last asked, for the
  /// settings page to follow.
  bool takeAbout() {
    final asked = _aboutAsked;
    _aboutAsked = false;
    return asked;
  }

  /// Connects what the page shown needs, asked for with a button on it: the
  /// only way a page joins the camera's Wi-Fi.
  void connect() {
    _cameraAsked = true;
    notifyListeners();
    unawaited(_connection.require(_needed, byUser: true));
  }

  /// Lets go of the camera, which [page] then does without.
  void disconnect() => unawaited(_connection.disconnect());

  /// Shows the page of the saved camera [serial], without connecting to it.
  /// Returns false when the user is asked and stays ([askBeforeLeaving]).
  Future<bool> showCamera(String serial) =>
      _leaveFor(DesktopPage.camera, serial: serial);

  /// Has [question] asked before another page is shown and before the app
  /// quits or its window closes ([mayLeave]), until the callback returned is
  /// called. For what would be lost or cut short by leaving: [question] asks
  /// the user only when there is something to ask about, and answers whether
  /// to go on.
  VoidCallback askBeforeLeaving(Future<bool> Function() question) {
    _questions.add(question);
    return () => _questions.remove(question);
  }

  /// Asks every question of [askBeforeLeaving], the latest first. False once
  /// one is answered with staying, and while one is being asked already.
  Future<bool> mayLeave() async {
    if (_asking) return false;
    _asking = true;
    try {
      for (final question in _questions.reversed.toList()) {
        if (!await question()) return false;
      }
      return true;
    } finally {
      _asking = false;
    }
  }

  Future<bool> _leaveFor(DesktopPage page, {String? serial}) async {
    if (page != _page && _questions.isNotEmpty && !await mayLeave()) {
      return false;
    }
    if (!_disposed) _open(page, serial: serial);
    return true;
  }

  void _open(DesktopPage page, {String? serial}) {
    if (page != _page || serial != _cameraSerial) _cameraAsked = false;
    _page = page;
    _cameraSerial = serial;
    notifyListeners();
    unawaited(_connection.require(_needed));
  }

  /// Live view asks for the camera's Wi-Fi itself. The saved looks are there
  /// without a camera, so Looks needs one only that is on anyway, or once the
  /// user asks for it.
  CameraTab? get _needed => switch (_page) {
    DesktopPage.library => CameraTab.library,
    DesktopPage.shoot => CameraTab.shoot,
    DesktopPage.looks
        when _connection.tabs.contains(CameraTab.looks) &&
            (_cameraAsked || _connection.isAwake) =>
      CameraTab.looks,
    DesktopPage.looks || DesktopPage.camera || DesktopPage.settings => null,
  };

  void _onConnection() {
    final before = _status;
    final status = _status = _connection.status;
    if (status == before) return;
    if (status == ConnectionStatus.offline && _cameraAsked) {
      _cameraAsked = false;
      notifyListeners();
    }
    if (status != ConnectionStatus.connecting || _connection.tab != null) {
      return;
    }
    if (_covered) {
      _linkedWhileCovered = true;
      return;
    }
    // The controller is still starting the attempt this tells of.
    scheduleMicrotask(_askAgain);
  }

  /// Not [ConnectionController.require]: the page is the same, so a Wi-Fi
  /// join that waits for Bluetooth was asked for on it.
  void _askAgain() {
    final needed = _needed;
    if (_disposed || needed == null) return;
    final linked = switch (_connection.status) {
      ConnectionStatus.connecting ||
      ConnectionStatus.bluetooth ||
      ConnectionStatus.connected => true,
      ConnectionStatus.offline || ConnectionStatus.failed => false,
    };
    if (linked) unawaited(_connection.openCamera(needed));
  }

  /// The page of a camera that was forgotten gives way to that of the camera
  /// used last. Without any camera the window starts over at the Library.
  void _onCameras() {
    final current = _cameras.current;
    if (current == null) {
      _page = DesktopPage.library;
      _cameraSerial = null;
      notifyListeners();
      return;
    }
    final shown = _cameraSerial;
    if (shown == null || _cameras.cameras.any((c) => c.serial == shown)) return;
    _cameraSerial = current.serial;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _connection.removeListener(_onConnection);
    _cameras.removeListener(_onCameras);
    super.dispose();
  }
}
