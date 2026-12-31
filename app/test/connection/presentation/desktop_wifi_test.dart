import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:gr_fake_camera/gr_fake_camera.dart';
import 'package:gr_protocol/gr_protocol.dart'
    show WifiNetworkControl, WifiSecurity;
import 'package:grphoto/src/connection/domain/connection_status.dart';
import 'package:grphoto/src/connection/presentation/desktop_not_connected.dart';
import 'package:grphoto/src/library/presentation/desktop_shot_grid.dart';
import 'package:grphoto/src/navigation/domain/desktop_navigation.dart';
import 'package:grphoto/src/settings/domain/settings.dart';
import 'package:grphoto/src/shared/widgets/desktop_card.dart';
import 'package:grphoto/src/shared/widgets/desktop_pressable.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/test_app.dart';

const _offline = 'This Mac is offline until you disconnect';
const _online = 'Still online over another connection';

/// A Mac with the camera's photos to show, without another connection unless
/// [staysOnline].
Future<TestApp> _open(
  WidgetTester tester, {
  bool staysOnline = false,
  bool poweredOn = true,
  bool connectWhenNearby = true,
  int? downloadBytesPerSecond,
  Duration connectDelay = const Duration(milliseconds: 100),
  Size size = const Size(1280, 800),
  ShootMode shootMode = ShootMode.remote,
  DesktopPage page = DesktopPage.library,
  WifiNetworkControl Function(WifiNetworkControl camera)? wifi,
}) async {
  final app = (await tester.runAsync(
    () => createTestApp(
      config: FakeCameraConfig(
        bonded: true,
        poweredOn: poweredOn,
        downloadBytesPerSecond: downloadBytesPerSecond,
        joinDelay: const Duration(milliseconds: 50),
        connectDelay: connectDelay,
      ),
      saveCamera: true,
      computerStaysOnline: staysOnline,
      wifi: wifi,
      sessionOptions: const GrSessionOptions(
        joinTimeout: Duration(seconds: 2),
        wifiRecoveryDelays: [Duration(milliseconds: 50)],
        maxWifiRecoveryAttempts: 2,
      ),
    ),
  ))!;
  app.models.settings
    ..shootMode = shootMode
    ..connectWhenNearby = connectWhenNearby;
  app.models.desktopNavigation.show(page);
  await app.pumpDesktop(tester, size: size);
  return app;
}

/// The Wi-Fi of a Mac whose joins fail with [error] while there is one.
final class _FailingWifi implements WifiNetworkControl {
  new(this._camera, this.error);

  final WifiNetworkControl _camera;
  Exception? error;
  int joins = 0;

  @override
  Future<void> join({
    required String ssid,
    required String passphrase,
    required WifiSecurity security,
    required Duration timeout,
    bool approved = false,
  }) async {
    joins++;
    if (error case final error?) throw error;
    await _camera.join(
      ssid: ssid,
      passphrase: passphrase,
      security: security,
      timeout: timeout,
      approved: approved,
    );
  }

  @override
  Future<void> leave() => _camera.leave();

  @override
  Future<String?> currentSsid() => _camera.currentSsid();

  @override
  Stream<void> get lost => _camera.lost;
}

Finder _key(String key) => find.byKey(Key(key));

final Finder _pageConnect = _key('page-connect').hitTestable();

Future<void> _click(WidgetTester tester, String key) =>
    tapWhenReady(tester, _key(key).hitTestable());

Future<void> _until(
  WidgetTester tester,
  TestApp app,
  ConnectionStatus status,
) => pumpUntil(
  tester,
  () => app.models.connection.status == status,
  reason: '$status',
  timeout: const Duration(seconds: 60),
);

/// Long enough for a join to start by itself.
Future<void> _expectNoJoin(WidgetTester tester, TestApp app) async {
  await pumpRounds(tester, 30);
  expect(app.models.connection.status, ConnectionStatus.bluetooth);
  expect(app.camera.wlanOn, isFalse);
}

void main() {
  for (final staysOnline in [false, true]) {
    testWidgets('the Library joins only with Connect, on a Mac that '
        '${staysOnline ? 'stays online' : 'goes offline'}: not when it opens, '
        'is chosen again, or the camera comes back', (tester) async {
      final app = await _open(
        tester,
        staysOnline: staysOnline,
        poweredOn: false,
      );
      await _until(tester, app, ConnectionStatus.bluetooth);
      await _expectNoJoin(tester, app);
      expect(app.camera.poweredOn, isFalse);
      expect(find.text("Not connected to the camera's Wi-Fi"), findsOneWidget);
      await _click(tester, 'sidebar-shoot');
      await _click(tester, 'sidebar-library');
      await _expectNoJoin(tester, app);

      await _click(tester, 'page-connect');
      await _until(tester, app, ConnectionStatus.connected);
      await pumpUntilFound(tester, find.byType(DesktopShotCell));

      // Switched off at the camera and on again.
      app.camera.poweredOn = false;
      await _until(tester, app, ConnectionStatus.bluetooth);
      app.camera.poweredOn = true;
      await pumpUntil(
        tester,
        () => app.models.connection.isAwake,
        reason: 'the camera on again',
      );
      await _expectNoJoin(tester, app);
      expect(find.byType(DesktopShotCell), findsWidgets);

      await _click(tester, 'banner-connect');
      await _until(tester, app, ConnectionStatus.connected);
      expect(_key('banner-connect'), findsNothing);

      await _click(tester, 'sidebar-disconnect-wifi');
      await _until(tester, app, ConnectionStatus.bluetooth);
      await _click(tester, 'sidebar-library');
      await _expectNoJoin(tester, app);
      expect(_key('banner-connect'), findsOneWidget);
      await app.dispose();
    }, variant: onMac);
  }

  testWidgets('Connect pressed while Bluetooth is still being linked joins '
      'once it is', (tester) async {
    final app = await _open(tester, connectDelay: const Duration(seconds: 3));
    final connection = app.models.connection;
    await pumpUntil(
      tester,
      () => connection.status == ConnectionStatus.connecting,
      reason: 'the link started',
    );
    await pumpUntilFound(tester, _pageConnect);
    expect(connection.step, ConnectStep.bluetooth);
    await tester.tap(_pageConnect);
    await tester.pump();
    expect(connection.step, ConnectStep.bluetooth);
    expect(_pageConnect, findsNothing);
    expect(_key('library-joining'), findsOneWidget);
    await _until(tester, app, ConnectionStatus.connected);
    await app.dispose();
  }, variant: onMac);

  testWidgets('a Wi-Fi lost for good while the window is hidden is not joined '
      'when it is shown again', (tester) async {
    late final _FailingWifi wifi;
    final app = await _open(
      tester,
      wifi: (camera) => wifi = _FailingWifi(camera, null),
    );
    await _click(tester, 'page-connect');
    await _until(tester, app, ConnectionStatus.connected);
    goOffScreen(tester);
    wifi.error = Exception('no network');
    app.camera.dropWifi();
    await _until(tester, app, ConnectionStatus.bluetooth);
    wifi.error = null;
    comeBackOnScreen(tester);
    await _expectNoJoin(tester, app);
    await app.dispose();
  }, variant: onMac);

  testWidgets('the sidebar says whether the Mac is online, as the cable comes '
      'and goes', (tester) async {
    final app = await _open(tester, staysOnline: true);
    await _click(tester, 'page-connect');
    await _until(tester, app, ConnectionStatus.connected);
    await pumpRounds(tester, 2);
    expect(find.text(_online), findsOneWidget);

    app.camera.computerNetwork = const ComputerNetwork(staysOnline: false);
    await pumpUntilFound(tester, find.text(_offline));
    expect(find.text(_online), findsNothing);
    await app.dispose();
  }, variant: onMac);

  testWidgets('live view joins only with Connect, which says what that does to '
      'the internet, as the cable comes and goes', (tester) async {
    final app = await _open(
      tester,
      shootMode: ShootMode.liveView,
      page: DesktopPage.shoot,
    );
    await _until(tester, app, ConnectionStatus.bluetooth);
    await _expectNoJoin(tester, app);
    expect(find.textContaining('no internet until you'), findsOneWidget);
    app.camera.computerNetwork = const ComputerNetwork(staysOnline: true);
    await pumpUntilFound(tester, find.textContaining('stays online'));
    expect(find.textContaining('no internet until you'), findsNothing);

    await tapWhenReady(tester, find.byKey(const ValueKey(ShootMode.remote)));
    await pumpRounds(tester, 5);
    expect(_pageConnect, findsNothing);
    await tapWhenReady(tester, find.byKey(const ValueKey(ShootMode.liveView)));
    await _expectNoJoin(tester, app);

    await tapWhenReady(tester, _pageConnect);
    await pumpUntilFound(tester, _key('live-picture'));
    await app.dispose();
  }, variant: onMac);

  testWidgets(
    'Connect in live view joins also when the camera has to be linked '
    'and turned on first, unless Remote is chosen meanwhile',
    (tester) async {
      final app = await _open(
        tester,
        connectWhenNearby: false,
        poweredOn: false,
        shootMode: ShootMode.liveView,
        page: DesktopPage.settings,
      );
      final connection = app.models.connection;
      Future<void> disconnected() async {
        unawaited(connection.disconnect());
        await _until(tester, app, ConnectionStatus.offline);
        await pumpUntil(
          tester,
          () => !app.camera.poweredOn,
          reason: 'the camera off',
        );
      }

      await _click(tester, 'sidebar-shoot');
      await disconnected();
      await tapWhenReady(tester, _pageConnect);
      await _until(tester, app, ConnectionStatus.connecting);
      for (final mode in [ShootMode.remote, ShootMode.liveView]) {
        await tapWhenReady(tester, find.byKey(ValueKey(mode)));
      }
      await pumpUntil(
        tester,
        () =>
            app.camera.poweredOn &&
            connection.status == ConnectionStatus.bluetooth,
        reason: 'the camera on',
      );
      await _expectNoJoin(tester, app);

      await disconnected();
      await tapWhenReady(tester, _pageConnect);
      await pumpUntilFound(tester, _key('live-picture'));
      await app.dispose();
    },
    variant: onMac,
  );

  testWidgets("Connect on the camera's page joins, beside what the Mac is on", (
    tester,
  ) async {
    final app = await _open(tester, page: DesktopPage.settings);
    await _click(tester, 'sidebar-camera-1234567');
    await pumpUntilFound(tester, _key('camera-wifi'));
    String? state() => tester.widget<DesktopRow>(_key('camera-wifi')).subtitle;
    expect(state(), 'Not connected, this Mac is on your network');
    app.camera.computerNetwork = const ComputerNetwork(staysOnline: true);
    await pumpUntil(
      tester,
      () => state() == 'Not connected',
      reason: 'the cable',
    );
    app.camera.computerNetwork = const ComputerNetwork(staysOnline: false);
    await tester.pump();

    await _click(tester, 'camera-wifi-connect');
    await _until(tester, app, ConnectionStatus.connected);
    await _click(tester, 'sidebar-library');
    await pumpUntilFound(tester, find.byType(DesktopShotCell));
    await app.dispose();
  }, variant: onMac);

  testWidgets('disconnecting the Wi-Fi on a page that needs only Bluetooth '
      'leaves the camera on for it, also during a download', (tester) async {
    final app = await _open(
      tester,
      staysOnline: true,
      poweredOn: false,
      downloadBytesPerSecond: 40000,
    );
    await _click(tester, 'page-connect');
    final model = app.models.library.model;
    await pumpUntil(tester, () => model.shots != null, reason: 'listing');
    app.models.downloads.enqueue(model.serial!, model.shots!.take(1)).ignore();
    await pumpUntil(
      tester,
      () => app.models.connection.wifiBusy,
      reason: 'a download',
    );
    await _click(tester, 'sidebar-shoot');
    await _click(tester, 'sidebar-disconnect-wifi');
    await _until(tester, app, ConnectionStatus.bluetooth);
    await pumpUntil(tester, () => !app.camera.wlanOn, reason: 'Wi-Fi off');
    await pumpRounds(tester, 20);
    expect(app.camera.poweredOn, isTrue);
    expect(find.byType(DesktopNotConnected).hitTestable(), findsNothing);
    await app.dispose();
  }, variant: onMac);

  testWidgets('live view opened on a Wi-Fi that is up does not join it again '
      'after the user left it', (tester) async {
    final app = await _open(
      tester,
      staysOnline: true,
      shootMode: ShootMode.liveView,
    );
    await _click(tester, 'page-connect');
    await _until(tester, app, ConnectionStatus.connected);
    await _click(tester, 'sidebar-shoot');
    await pumpUntilFound(tester, _key('live-picture'));
    await _click(tester, 'sidebar-disconnect-wifi');
    await _until(tester, app, ConnectionStatus.bluetooth);
    await _expectNoJoin(tester, app);
    await _click(tester, 'page-connect');
    await _until(tester, app, ConnectionStatus.connected);
    await app.dispose();
  }, variant: onMac);

  testWidgets('after live view was disconnected, neither the window shown '
      'again nor Shoot or Live view chosen again joins', (tester) async {
    final app = await _open(
      tester,
      staysOnline: true,
      shootMode: ShootMode.liveView,
      page: DesktopPage.shoot,
    );
    await _click(tester, 'page-connect');
    await pumpUntilFound(tester, _key('live-picture'));
    await _click(tester, 'sidebar-disconnect-wifi');
    await _until(tester, app, ConnectionStatus.bluetooth);

    goOffScreen(tester);
    comeBackOnScreen(tester);
    await _expectNoJoin(tester, app);
    await _click(tester, 'sidebar-shoot');
    await _expectNoJoin(tester, app);
    for (final mode in [ShootMode.remote, ShootMode.liveView]) {
      await tapWhenReady(tester, find.byKey(ValueKey(mode)));
      await _expectNoJoin(tester, app);
    }
    expect(find.byType(DesktopNotConnected).hitTestable(), findsOneWidget);
    await app.dispose();
  }, variant: onMac);

  testWidgets("a Mac left on the camera's Wi-Fi is told what to do, and not "
      'warned about a network it is not on', (tester) async {
    final app = await _open(tester, page: DesktopPage.settings);
    app.camera.computerNetwork = const ComputerNetwork(
      staysOnline: false,
      stillOnCamera: true,
    );
    await pumpUntilFound(tester, find.text("Still on a camera's Wi-Fi"));
    expect(_key('sidebar-disconnect-wifi'), findsNothing);

    await _click(tester, 'sidebar-library');
    await pumpUntilFound(tester, _pageConnect);
    expect(find.textContaining('no internet until you'), findsNothing);
    await _click(tester, 'page-connect');
    await _until(tester, app, ConnectionStatus.connected);
    await pumpRounds(tester, 2);
    expect(find.text("Still on a camera's Wi-Fi"), findsNothing);
    await app.dispose();
  }, variant: onMac);

  testWidgets("a Mac whose Wi-Fi is off is not said to be on the user's "
      'network', (tester) async {
    late final _FailingWifi wifi;
    final app = (await tester.runAsync(
      () => createTestApp(
        config: const FakeCameraConfig(bonded: true),
        saveCamera: true,
        computerStaysOnline: false,
        wifi: (camera) => wifi = _FailingWifi(camera, WifiUnavailable.off),
      ),
    ))!;
    await app.pumpDesktop(tester);
    await _click(tester, 'sidebar-camera-1234567');
    await _click(tester, 'camera-wifi-connect');
    await pumpUntilFound(tester, find.text('Wi-Fi is off'));
    expect(wifi.joins, 1);
    expect(
      tester.widget<DesktopRow>(_key('camera-wifi')).subtitle,
      'Not connected',
    );
    await app.dispose();
  }, variant: onMac);

  testWidgets('a join that fails while another connection has the '
      "camera's addresses says so", (tester) async {
    final app = await _open(
      tester,
      staysOnline: true,
      page: DesktopPage.settings,
      wifi: (camera) => _FailingWifi(camera, Exception('no network')),
    );
    app.camera.computerNetwork = const ComputerNetwork(
      staysOnline: true,
      addressConflict: true,
    );
    await _click(tester, 'sidebar-library');
    await _click(tester, 'page-connect');
    await pumpUntilFound(
      tester,
      find.textContaining('192.168.0.x'),
      timeout: const Duration(seconds: 60),
    );
    await app.dispose();
  }, variant: onMac);

  testWidgets('Connect is pressed with the keyboard, and a rail says whether '
      'the Mac is online', (tester) async {
    final app = await _open(tester, size: const Size(960, 640));
    await pumpUntilFound(tester, _pageConnect);
    bool focused() => Focus.of(
      tester.element(
        find.descendant(of: _pageConnect, matching: find.byType(Text)).first,
      ),
    ).hasPrimaryFocus;
    for (var i = 0; i < 40 && !focused(); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(focused(), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await _until(tester, app, ConnectionStatus.connected);
    await pumpRounds(tester, 2);
    expect(
      tester
          .widgetList<DesktopPressable>(find.byType(DesktopPressable))
          .where((w) => w.tooltip?.endsWith(_offline) ?? false),
      hasLength(1),
    );
    await app.dispose();
  }, variant: onMac);
}
