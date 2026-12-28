import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/src/connection/domain/connection_controller.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';
import 'package:grphoto/src/connection/domain/wifi_consent_request.dart';
import 'package:grphoto/src/connection/presentation/wifi_consent_dialog.dart';
import 'package:grphoto/src/settings/domain/settings.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:material_ui/material_ui.dart';

/// What the app's root does for the connection, on a phone and in a desktop
/// window: it tells it whether the app is in front, says whether to connect
/// by itself ([autoConnect]) and asks before a Wi-Fi join that wants an
/// answer.
///
/// On Android the app can run with no screen: live geotagging keeps it
/// going after its window was closed. When the window goes
/// ([AppLifecycleState.detached]) the camera's pages close and its Wi-Fi is
/// left, as when the user disconnects the Wi-Fi. Downloads stop with it and
/// wait for the camera, as they do where closing the app ends it; Bluetooth
/// and geotagging carry on.
mixin ConnectionRoot<T extends StatefulWidget> on State<T> {
  late final ConnectionController connection = Provided.of(context);
  late final SettingsController settings = Provided.of(context);
  late final AppLifecycleListener _lifecycle;

  /// Quitting waits this long at most. Disconnecting takes a second or two;
  /// a camera out of range never answers. \[design\]
  static const _leaveLimit = Duration(seconds: 6);

  bool _attempted = false;
  WifiConsentRequest? _shownConsent;

  /// The route showing [_shownConsent], while it is open.
  DialogRoute<bool>? _consentRoute;

  /// Connect to the camera used last when it is seen nearby: only until the
  /// first connection attempt of this launch, whoever starts it, or since
  /// [autoConnectAgain].
  bool get autoConnect => !_attempted && settings.connectWhenNearby;

  /// As after a new launch.
  void autoConnectAgain() => _attempted = false;

  /// Whenever the connection changed, before a question about its Wi-Fi is
  /// shown or closed, and once after the first frame.
  void onConnectionChanged();

  /// Whether the user lets the app quit, asked before anything is done for
  /// quitting.
  Future<bool> mayQuit() => Future.syncValue(true);

  /// Quitting goes on or is called off right after this.
  void onQuitAnswered() {}

  @override
  void initState() {
    super.initState();
    connection.addListener(_onConnection);
    _lifecycle = AppLifecycleListener(
      onStateChange: _onLifecycle,
      onExitRequested: _onExitRequested,
    );
    // An app started off screen (by a camera being switched on, or by iOS
    // for a Bluetooth event) is not in front until it says so.
    final state = WidgetsBinding.instance.lifecycleState;
    if (state != null) _onLifecycle(state);
    WidgetsBinding.instance.addPostFrameCallback((_) => _onConnection());
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    connection.removeListener(_onConnection);
    super.dispose();
  }

  void _onLifecycle(AppLifecycleState state) {
    // `inactive` covers system sheets drawn over the app, including
    // Android's own Wi-Fi approval screen; only leaving the app counts.
    connection.foreground =
        state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive;
    // No window is left to show the camera's pages, approve a join or save
    // a download with: the photo library's channel goes with the window.
    if (state == AppLifecycleState.detached) {
      unawaited(connection.disconnectWifi());
    }
  }

  /// The one place that answers a request to quit: Flutter asks every listener
  /// even after one refused, so what quitting does to the connection can't
  /// have a listener of its own.
  Future<AppExitResponse> _onExitRequested() async {
    try {
      if (!await mayQuit()) return AppExitResponse.cancel;
      await disconnectToLeave('exit');
      return AppExitResponse.exit;
    } finally {
      onQuitAnswered();
    }
  }

  /// Turning the camera's Wi-Fi off over Bluetooth is what gives a Mac its
  /// own network back (research/macos-desktop.md §5). Leaving goes on whatever
  /// comes of it. The trace names [what] is left.
  Future<void> disconnectToLeave(String what) async {
    _trace('$what.disconnect');
    try {
      await connection.disconnect().timeout(_leaveLimit);
    } on Object catch (e) {
      _trace('$what.disconnectFailed', {'error': '$e'});
    }
  }

  void _trace(String kind, [Map<String, Object?> fields = const {}]) =>
      connection.environment.trace(
        TraceEvent(
          channel: TraceChannel.session,
          direction: TraceDirection.internal,
          kind: kind,
          fields: fields,
        ),
      );

  void _onConnection() {
    if (connection.status != ConnectionStatus.offline) _attempted = true;
    onConnectionChanged();
    final request = connection.wifiConsent;
    if (identical(request, _shownConsent)) return;
    // Withdrawn or replaced: close that question only, and only while it
    // is still showing (an answered one is already on its way out).
    final open = _consentRoute;
    _consentRoute = null;
    if (open != null && open.isActive) open.navigator!.removeRoute(open);
    _shownConsent = request;
    if (request != null) unawaited(_askWifi(request));
  }

  Future<void> _askWifi(WifiConsentRequest request) async {
    final navigator = Navigator.of(context, rootNavigator: true);
    final route = _consentRoute = DialogRoute<bool>(
      context: context,
      themes: InheritedTheme.capture(from: context, to: navigator.context),
      // A stray tap beside it must not count as Not now.
      barrierDismissible: false,
      builder: (_) => WifiConsentDialog(request: request),
    );
    final join = await navigator.push(route);
    if (identical(_consentRoute, route)) _consentRoute = null;
    if (identical(connection.wifiConsent, request)) {
      connection.answerWifiConsent(join: join ?? false);
    }
  }
}
