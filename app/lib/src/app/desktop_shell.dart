import 'dart:async';

import 'package:grphoto/src/app/connection_root.dart';
import 'package:grphoto/src/cameras/domain/camera_presence.dart';
import 'package:grphoto/src/cameras/domain/camera_store.dart';
import 'package:grphoto/src/cameras/domain/saved_camera.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';
import 'package:grphoto/src/connection/presentation/desktop_wifi_status.dart';
import 'package:grphoto/src/downloads/presentation/desktop_download_status.dart';
import 'package:grphoto/src/home/domain/cameras_scan.dart';
import 'package:grphoto/src/home/presentation/desktop_camera_page.dart';
import 'package:grphoto/src/home/presentation/desktop_welcome_page.dart';
import 'package:grphoto/src/library/presentation/desktop_library_page.dart';
import 'package:grphoto/src/library/presentation/library_context.dart';
import 'package:grphoto/src/looks/presentation/desktop_looks_page.dart';
import 'package:grphoto/src/navigation/domain/desktop_navigation.dart';
import 'package:grphoto/src/navigation/presentation/desktop_menu_bar.dart';
import 'package:grphoto/src/navigation/presentation/desktop_sidebar.dart';
import 'package:grphoto/src/pairing/presentation/pairing_flow.dart';
import 'package:grphoto/src/settings/presentation/desktop_settings_page.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shoot/presentation/desktop_shoot_page.dart';
import 'package:material_ui/material_ui.dart';

/// The root of a desktop window: the sidebar beside the page the user chose
/// ([DesktopNavigation]), or the welcome screen until a camera is paired.
/// Unlike a phone's (`RootScreen`), its pages stay open without a camera.
class DesktopShell extends StatefulWidget {
  const new({super.key});

  @override
  State<DesktopShell> createState() => _DesktopShellState();
}

class _DesktopShellState extends State<DesktopShell>
    with RouteAware, ConnectionRoot<DesktopShell> {
  late final DesktopNavigation _navigation = Provided.of(context);
  late final CameraStore _cameras = Provided.of(context);
  late final RouteObserver<ModalRoute<void>> _routes = Provided.of(context);

  /// Made when first asked for: [ConnectionRoot] can tell of a change before
  /// this state has finished starting.
  late final CamerasScan _scan = CamerasScan(
    environment: Provided.of(context),
    cameras: _cameras,
    connection: connection,
    visible: _isVisible(WidgetsBinding.instance.lifecycleState),
    shown: _scanTells,
    autoConnect: autoConnect,
  );
  late final AppLifecycleListener _visibility;
  ModalRoute<void>? _route;

  /// `inactive` is a window behind another one, still seen.
  static bool _isVisible(AppLifecycleState? state) =>
      state == null ||
      state == AppLifecycleState.resumed ||
      state == AppLifecycleState.inactive;

  @override
  void initState() {
    super.initState();
    _visibility = AppLifecycleListener(
      onStateChange: (state) => _scan.visible = _isVisible(state),
    );
    connection.wifiBusyChanges.addListener(_onWifiBusy);
    settings.addListener(_updateScan);
    _cameras.addListener(_updateScan);
    WidgetsBinding.instance.addPostFrameCallback((_) => _scan.update());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route == _route || route is! ModalRoute<void>) return;
    if (_route != null) _routes.unsubscribe(this);
    _route = route;
    _routes.subscribe(this, route);
  }

  @override
  void dispose() {
    connection.wifiBusyChanges.removeListener(_onWifiBusy);
    settings.removeListener(_updateScan);
    _cameras.removeListener(_updateScan);
    _routes.unsubscribe(this);
    _visibility.dispose();
    _scan.dispose();
    super.dispose();
  }

  @override
  void didPushNext() => _navigation.covered = _scan.covered = true;

  @override
  void didPopNext() => _navigation.covered = _scan.covered = false;

  @override
  void onConnectionChanged() => _updateScan();

  /// The work can start or end while a page is built, when the sidebar can't
  /// be told that the scan stopped.
  void _onWifiBusy() => scheduleMicrotask(() {
    if (mounted) _updateScan();
  });

  void _updateScan() => _scan
    ..autoConnect = autoConnect
    ..shown = _scanTells;

  /// A scan can say something the connection does not: the sidebar shows a
  /// camera that has no link. Not while live view or a download uses the
  /// radio the scan shares with the camera's Wi-Fi.
  bool get _scanTells {
    if (connection.wifiBusy) return false;
    final linked = switch (connection.status) {
      ConnectionStatus.offline || ConnectionStatus.failed => null,
      ConnectionStatus.connecting ||
      ConnectionStatus.bluetooth ||
      ConnectionStatus.connected => connection.camera?.serial,
    };
    return _cameras.cameras.any((c) => !c.isWifiOnly && c.serial != linked);
  }

  /// The camera used last only shows its page; choosing another one is
  /// switching to it.
  void _selectCamera(SavedCamera camera) {
    final other = camera.serial != _cameras.current?.serial;
    _navigation.showCamera(camera.serial);
    if (other) _connect(camera.serial);
  }

  void _connect(String serial) => unawaited(_scan.connect(serial));

  void _showCurrentCamera() {
    final current = _cameras.current;
    if (current != null) _navigation.showCamera(current.serial);
  }

  void _disconnectWifi() {
    // First, as the Library would show the Wi-Fi it needs as lost.
    _showCurrentCamera();
    unawaited(connection.disconnectWifi());
  }

  /// Without the camera, that is connecting to it, which reads the listing.
  void _refreshLibrary() {
    final model = Provided.of<LibraryContext>(context).model;
    if (model.connected) {
      unawaited(model.refresh());
    } else {
      _navigation.show(DesktopPage.library);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _cameras,
    builder: (context, _) {
      final paired = _cameras.cameras.isNotEmpty;
      return DesktopMenuBar(
        navigation: _navigation,
        pagesShown: paired,
        onRefreshLibrary: _refreshLibrary,
        child: paired ? _window(context) : const DesktopWelcomePage(),
      );
    },
  );

  Widget _window(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      // Tab goes through one before the other, and not across by height.
      FocusTraversalGroup(
        child: DesktopSidebar(
          presence: _scan.presence,
          onSelectCamera: _selectCamera,
          onAddCamera: () => unawaited(PairingFlow.push(context)),
          foot: [
            const DesktopDownloadStatus(),
            DesktopWifiStatus(
              onShowCamera: _showCurrentCamera,
              onDisconnect: _disconnectWifi,
            ),
          ],
        ),
      ),
      Expanded(
        child: FocusTraversalGroup(
          child: _Pages(
            navigation: _navigation,
            presence: _scan.presence,
            onConnect: _connect,
          ),
        ),
      ),
    ],
  );
}

/// Each page is built the first time it is shown and then kept, so it is as
/// it was left when it is shown again.
class _Pages extends StatefulWidget {
  const new({
    required this.navigation,
    required this.presence,
    required this.onConnect,
  });

  final DesktopNavigation navigation;
  final CameraPresence presence;
  final ValueChanged<String> onConnect;

  @override
  State<_Pages> createState() => _PagesState();
}

class _PagesState extends State<_Pages> {
  final Set<DesktopPage> _built = {};

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.navigation,
    builder: (context, _) {
      final shown = widget.navigation.page;
      _built.add(shown);
      return IndexedStack(
        index: shown.index,
        sizing: StackFit.expand,
        children: [
          for (final page in DesktopPage.values)
            TickerMode(
              enabled: page == shown,
              child: ExcludeFocus(
                excluding: page != shown,
                child: _built.contains(page)
                    ? _page(page)
                    : const SizedBox.shrink(),
              ),
            ),
        ],
      );
    },
  );

  Widget _page(DesktopPage page) => switch (page) {
    DesktopPage.library => const DesktopLibraryPage(),
    DesktopPage.shoot => const DesktopShootPage(),
    DesktopPage.looks => const DesktopLooksPage(),
    DesktopPage.camera => switch (widget.navigation.cameraSerial) {
      null => const SizedBox.shrink(),
      final serial => DesktopCameraPage(
        key: ValueKey(serial),
        serial: serial,
        presence: widget.presence,
        onConnect: () => widget.onConnect(serial),
      ),
    },
    DesktopPage.settings => const DesktopSettingsPage(),
  };
}
