import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/gestures.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/app/connection_root.dart';
import 'package:grphoto/src/cameras/domain/camera_presence.dart';
import 'package:grphoto/src/cameras/domain/camera_store.dart';
import 'package:grphoto/src/cameras/domain/saved_camera.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';
import 'package:grphoto/src/connection/presentation/desktop_wifi_status.dart';
import 'package:grphoto/src/connection/presentation/leave_wifi_only.dart';
import 'package:grphoto/src/downloads/domain/download_engine.dart';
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
import 'package:grphoto/src/pairing/presentation/desktop_leftover_setting.dart';
import 'package:grphoto/src/pairing/presentation/desktop_pairing_sheet.dart';
import 'package:grphoto/src/settings/domain/settings.dart';
import 'package:grphoto/src/settings/presentation/desktop_settings_page.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/widgets/desktop_scaffold.dart';
import 'package:grphoto/src/shared/widgets/desktop_sidebar_mode.dart';
import 'package:grphoto/src/shared/widgets/gr_dialog.dart';
import 'package:grphoto/src/shared/widgets/window_drag_area.dart';
import 'package:grphoto/src/shared/window/desktop_window.dart';
import 'package:grphoto/src/shoot/presentation/desktop_shoot_page.dart';
import 'package:grphoto/src/updates/domain/app_updates.dart';
import 'package:material_ui/material_ui.dart';

/// The root of a desktop window: the sidebar beside the page the user chose,
/// under that page's toolbar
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
  late final SettingsController _settings = Provided.of(context);
  late final RouteObserver<ModalRoute<void>> _routes = Provided.of(context);

  /// Made when first asked for: [ConnectionRoot] can tell of a change before
  /// this state has finished starting.
  late final CamerasScan _scan = CamerasScan(
    environment: Provided.of(context),
    cameras: _cameras,
    connection: connection,
    visible: _isVisible,
    shown: _scanTells,
    autoConnect: autoConnect,
  );
  late final DesktopWindow _window = Provided.of(context);
  late final AppUpdates? _updates = Provided.of(context);
  late final AppLifecycleListener _visibility;

  /// Whether the app may quit or its window close is being found out.
  bool _leaving = false;
  ModalRoute<void>? _route;

  /// `inactive` is a window behind another one, still seen.
  bool get _isVisible =>
      !_window.closed.value &&
      switch (WidgetsBinding.instance.lifecycleState) {
        null || AppLifecycleState.resumed || AppLifecycleState.inactive => true,
        AppLifecycleState.hidden ||
        AppLifecycleState.paused ||
        AppLifecycleState.detached => false,
      };

  @override
  void initState() {
    super.initState();
    _visibility = AppLifecycleListener(
      onStateChange: (_) => _scan.visible = _isVisible,
      onResume: _resumeUpdates,
    );
    _updates?.attach();
    _window
      ..closeRequests.addListener(_onCloseRequest)
      ..closed.addListener(_onClosed);
    unawaited(_window.perform(WindowAction.guardLeaving));
    connection.wifiBusyChanges.addListener(_onWifiBusy);
    settings.addListener(_updateScan);
    _cameras.addListener(_updateScan);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scan.update();
      _resumeUpdates();
      unawaited(offerLeftoverSetting(context));
    });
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
    _window
      ..closeRequests.removeListener(_onCloseRequest)
      ..closed.removeListener(_onClosed);
    _visibility.dispose();
    _updates?.detach();
    _scan.dispose();
    super.dispose();
  }

  @override
  void didPushNext() {
    _navigation.covered = _scan.covered = true;
    // A question about quitting, which can be asked while the window is
    // minimised or behind others.
    if (_leaving) unawaited(_window.perform(WindowAction.show));
  }

  @override
  void didPopNext() => _navigation.covered = _scan.covered = false;

  @override
  void onConnectionChanged() => _updateScan();

  @override
  Future<bool> mayQuit() => _mayLeave(quit: true);

  /// The app goes on in the Dock without the camera, which is free for a
  /// phone then, and the Mac is back on its own network.
  Future<void> _onCloseRequest() async {
    if (!await _mayLeave(quit: false)) return;
    await _window.perform(WindowAction.close);
    await disconnectToLeave('windowClose');
  }

  /// Opened again, the window connects as a new launch does.
  void _onClosed() {
    if (!_window.closed.value) autoConnectAgain();
    _updateScan();
    _scan.visible = _isVisible;
  }

  Future<bool> _mayLeave({required bool quit}) async {
    if (_leaving) return false;
    _leaving = true;
    try {
      return await _navigation.mayLeave() &&
          await _mayStopDownload(quit: quit) &&
          await _mayLeaveCamera();
    } finally {
      _leaving = false;
    }
  }

  Future<bool> _mayLeaveCamera() async =>
      !mounted || await mayLeaveWifiOnlyCamera(context, connection);

  /// Both leave the camera's Wi-Fi. The queue is kept and goes on once the
  /// camera is connected again.
  Future<bool> _mayStopDownload({required bool quit}) async {
    final downloads = Provided.of<DownloadEngine>(context);
    if (!mounted || downloads.current == null) return true;
    final l10n = context.l10n;
    final leave = await showDialog<bool>(
      context: context,
      builder: (context) => GrDialog(
        key: const Key('download-quit'),
        title: quit
            ? l10n.downloadDesktopQuitTitle
            : l10n.downloadDesktopCloseTitle,
        message: l10n.downloadDesktopQuitBody,
        actions: [
          GrDialogAction(
            key: const Key('download-quit-confirm'),
            label: quit ? l10n.downloadDesktopQuit : l10n.downloadDesktopClose,
            onPressed: () => Navigator.pop(context, true),
          ),
          GrDialogAction.answer(
            key: const Key('download-quit-stay'),
            label: l10n.downloadDesktopQuitStay,
            onPressed: () => Navigator.pop(context, false),
          ),
        ],
      ),
    );
    return leave ?? false;
  }

  @override
  void onQuitAnswered() =>
      unawaited(_window.perform(WindowAction.quitAnswered));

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

  DateTime? _switchedAt;

  /// The camera used last only shows its page; choosing another one is
  /// switching to it.
  Future<void> _selectCamera(SavedCamera camera) async {
    final other = camera.serial != _cameras.current?.serial;
    // The camera chosen moves up, and the one before it to under the pointer,
    // where a double click would choose that again.
    final now = clock.now();
    final last = _switchedAt;
    if (last != null && now.difference(last) < kDoubleTapTimeout) return;
    if (other) _switchedAt = now;
    final shown = await _navigation.showCamera(camera.serial);
    if (!shown || !other || !await _mayLeaveCamera()) return;
    unawaited(_scan.connect(camera.serial));
  }

  Future<void> _select(String serial) async {
    if (serial != _cameras.current?.serial && !await _mayLeaveCamera()) return;
    await _scan.select(serial);
  }

  /// A new camera ends the session to the current one.
  Future<void> _addCamera() async {
    if (!await _mayLeaveCamera() || !mounted) return;
    await DesktopPairingSheet.show(context);
  }

  Future<void> _disconnectWifi() async {
    if (await _mayLeaveCamera()) await connection.leaveWifi();
  }

  Future<bool> _showCurrentCamera() async => switch (_cameras.current) {
    null => true,
    final current => await _navigation.showCamera(current.serial),
  };

  void _resumeUpdates() {
    final l10n = context.l10n;
    _updates?.resume(
      title: l10n.updateTitle,
      message: l10n.updateAvailable('{version}'),
    );
  }

  void _checkForUpdates(AppUpdates updates) {
    unawaited(_window.perform(WindowAction.show));
    updates.check();
    unawaited(_navigation.showAbout());
  }

  /// Without the camera, that is connecting to it, which reads the listing.
  void _refreshLibrary() {
    unawaited(_window.perform(WindowAction.show));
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
        onCheckForUpdates: switch (_updates) {
          null => null,
          final updates => () => _checkForUpdates(updates),
        },
        child: paired ? _pages(context) : const DesktopWelcomePage(),
      );
    },
  );

  Widget _pages(BuildContext context) => ListenableBuilder(
    listenable: _settings,
    builder: (context, child) {
      final narrow = isNarrowDesktop(context);
      return DesktopSidebarMode(
        rail: narrow || _settings.sidebarCollapsed,
        onToggle: narrow
            ? null
            : () => _settings.sidebarCollapsed = !_settings.sidebarCollapsed,
        child: child!,
      );
    },
    child: _sidebarAndPage(),
  );

  /// The page's toolbar runs over both. Tab goes through the sidebar and then
  /// the page, not across by height.
  Widget _sidebarAndPage() => FocusTraversalGroup(
    policy: OrderedTraversalPolicy(),
    child: Stack(
      fit: StackFit.expand,
      children: [
        FocusTraversalOrder(
          order: const NumericFocusOrder(2),
          child: FocusTraversalGroup(
            child: _Pages(
              navigation: _navigation,
              presence: _scan.presence,
              onSelect: _select,
            ),
          ),
        ),
        PositionedDirectional(
          top: WindowDragArea.titleBarHeight,
          start: 0,
          bottom: 0,
          child: FocusTraversalOrder(
            order: const NumericFocusOrder(1),
            child: FocusTraversalGroup(child: _sidebar()),
          ),
        ),
      ],
    ),
  );

  Widget _sidebar() => DesktopSidebar(
    presence: _scan.presence,
    onSelectCamera: (camera) => unawaited(_selectCamera(camera)),
    onAddCamera: () => unawaited(_addCamera()),
    foot: [
      const DesktopDownloadStatus(),
      DesktopWifiStatus(
        onShowCamera: () => unawaited(_showCurrentCamera()),
        onDisconnect: () => unawaited(_disconnectWifi()),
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
    required this.onSelect,
  });

  final DesktopNavigation navigation;
  final CameraPresence presence;
  final Future<void> Function(String serial) onSelect;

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
        onSelect: () => widget.onSelect(serial),
      ),
    },
    DesktopPage.settings => const DesktopSettingsPage(),
  };
}
