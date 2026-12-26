import 'dart:async';

import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/app/app_models.dart';
import 'package:grphoto/src/app/app_scope.dart';
import 'package:grphoto/src/app/camera_pages.dart';
import 'package:grphoto/src/app/home_pages.dart';
import 'package:grphoto/src/cameras/domain/camera_store.dart';
import 'package:grphoto/src/connection/domain/connection_controller.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';
import 'package:grphoto/src/connection/domain/wifi_consent_request.dart';
import 'package:grphoto/src/connection/presentation/idle_input.dart';
import 'package:grphoto/src/connection/presentation/wifi_consent_dialog.dart';
import 'package:grphoto/src/downloads/presentation/download_background.dart';
import 'package:grphoto/src/settings/domain/settings.dart';
import 'package:grphoto/src/settings/presentation/settings_l10n.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/toast.dart';
import 'package:grphoto/src/shared/widgets/window_layout.dart';
import 'package:grphoto/src/updates/presentation/update_host.dart';
import 'package:grphoto/src/updates/presentation/update_screen.dart';
import 'package:material_ui/material_ui.dart';

class GrPhotoApp extends StatelessWidget {
  const new({required this.models, super.key});

  final AppModels models;

  @override
  Widget build(BuildContext context) => AppScope(
    models: models,
    child: ListenableBuilder(
      listenable: models.settings,
      builder: (context, _) {
        final chosen = models.settings.theme.colors;
        return MaterialApp(
          onGenerateTitle: (context) => context.l10n.appTitle,
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          // The language chosen in Settings, or else the phone's.
          locale: models.settings.language,
          localeListResolutionCallback: resolveAppLocale,
          debugShowCheckedModeBanner: false,
          // Without a dark theme, the app keeps the chosen one when the
          // phone is in dark mode.
          theme: grTheme(chosen ?? GrColors.light),
          darkTheme: chosen == null ? grTheme(GrColors.dark) : null,
          navigatorObservers: [models.routes, models.idleObserver],
          builder: (context, child) => WindowPoseScope(
            pose: models.services.windowPose,
            child: IdleInput(
              idle: models.idle,
              child: DownloadBackground(child: ToastHost(child: child!)),
            ),
          ),
          home: offersUpdates && models.updates != null
              ? UpdateHost(updates: models.updates!, child: const RootScreen())
              : const RootScreen(),
        );
      },
    ),
  );
}

/// The home pages (the Cameras screen and the saved looks), with the
/// camera's pages (Library, Shoot and Looks) pushed over them while
/// [ConnectionController.tab] is set and the camera is linked. Going back
/// from them closes them ([ConnectionController.closeCamera]); the session
/// ending pops back to the home pages, closing whatever was open over
/// them. Also tells the connection whether the app is in front, and asks
/// before the first join of a camera's Wi-Fi when the platform needs it.
///
/// On Android the app can run with no screen: live geotagging keeps it
/// going after its window was closed. When the window goes
/// ([AppLifecycleState.detached]) the camera's pages close and its Wi-Fi is
/// left, as when the user disconnects the Wi-Fi, unless a download still
/// uses it; Bluetooth and everything else carry on.
class RootScreen extends StatefulWidget {
  const new({super.key});

  @override
  State<RootScreen> createState() => _RootScreenState();
}

class _RootScreenState extends State<RootScreen> {
  late final ConnectionController _connection = Provided.of(context);
  late final CameraStore _cameras;
  late final SettingsController _settings = Provided.of(context);
  late final AppLifecycleListener _lifecycle;

  /// The Cameras screen connects to the camera used last when it sees it
  /// nearby (unless Settings says not to,
  /// `SettingsController.connectWhenNearby`), only until the first
  /// connection attempt of this launch, whoever starts it (that screen,
  /// pairing, or the user).
  bool _autoConnect = true;
  WifiConsentRequest? _shownConsent;

  /// The route showing [_shownConsent], while it is open.
  DialogRoute<bool>? _consentRoute;

  /// The camera's pages, while they are pushed.
  Route<void>? _cameraRoute;

  @override
  void initState() {
    super.initState();
    _cameras = Provided.of(context);
    _connection.addListener(_onConnection);
    _lifecycle = AppLifecycleListener(onStateChange: _onLifecycle);
    // An app started off screen (by a camera being switched on, or by iOS
    // for a Bluetooth event) is not in front until it says so.
    final state = WidgetsBinding.instance.lifecycleState;
    if (state != null) _onLifecycle(state);
    WidgetsBinding.instance.addPostFrameCallback((_) => _onConnection());
  }

  void _onLifecycle(AppLifecycleState state) {
    // `inactive` covers system sheets drawn over the app, including
    // Android's own Wi-Fi approval screen; only leaving the app counts.
    final connection = _connection
      ..foreground =
          state == AppLifecycleState.resumed ||
          state == AppLifecycleState.inactive;
    // No window is left to show the camera's pages or approve a join in.
    // Work still running over the Wi-Fi (a download) keeps it; it is left
    // once the app has gone unused for long enough (`IdleDisconnect`).
    if (state == AppLifecycleState.detached) {
      unawaited(
        connection.wifiBusy
            ? connection.closeCamera()
            : connection.disconnectWifi(),
      );
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _connection.removeListener(_onConnection);
    super.dispose();
  }

  void _onConnection() {
    final connection = _connection;
    if (connection.status != ConnectionStatus.offline) {
      _autoConnect = false;
    }
    final pages =
        connection.tab != null &&
        _cameras.current != null &&
        switch (connection.status) {
          ConnectionStatus.connecting ||
          ConnectionStatus.bluetooth ||
          ConnectionStatus.connected => true,
          ConnectionStatus.offline || ConnectionStatus.failed => false,
        };
    if (pages && _cameraRoute == null) {
      _openCamera();
    } else if (!pages && _cameraRoute != null) {
      _cameraRoute = null;
      Navigator.of(context).popUntil((route) => route.isFirst);
    }
    final request = _connection.wifiConsent;
    if (identical(request, _shownConsent)) return;
    // Withdrawn or replaced: close that question only, and only while it
    // is still showing (an answered one is already on its way out).
    final open = _consentRoute;
    _consentRoute = null;
    if (open != null && open.isActive) open.navigator!.removeRoute(open);
    _shownConsent = request;
    if (request != null) unawaited(_askWifi(request));
  }

  void _openCamera() {
    final route = _cameraRoute = MaterialPageRoute<void>(
      builder: (_) => const CameraPages(),
    );
    unawaited(
      Navigator.of(context).push(route).then((_) {
        if (!identical(_cameraRoute, route)) return;
        // Popped by the user (back), not by the session ending.
        _cameraRoute = null;
        unawaited(_connection.closeCamera());
      }),
    );
  }

  Future<void> _askWifi(WifiConsentRequest request) async {
    final connection = _connection;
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

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_connection, _settings]),
    builder: (context, _) =>
        HomePages(autoConnect: _autoConnect && _settings.connectWhenNearby),
  );
}
