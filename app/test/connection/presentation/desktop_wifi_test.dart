import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:gr_fake_camera/gr_fake_camera.dart';
import 'package:gr_protocol/gr_protocol.dart'
    show WifiNetworkControl, WifiSecurity;
import 'package:grphoto/src/connection/domain/connection_status.dart';
import 'package:grphoto/src/connection/presentation/desktop_not_connected.dart';
import 'package:grphoto/src/connection/presentation/desktop_wifi_question.dart';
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
  int? downloadBytesPerSecond,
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
      ),
      saveCamera: true,
      computerStaysOnline: staysOnline,
      wifi: wifi,
      sessionOptions: const GrSessionOptions(joinTimeout: Duration(seconds: 2)),
    ),
  ))!;
  app.models.settings.shootMode = shootMode;
  app.models.desktopNavigation.show(page);
  await app.pumpDesktop(tester, size: size);
  return app;
}

/// The Wi-Fi of a Mac whose every join fails with [_error].
final class _FailingWifi implements WifiNetworkControl {
  new(this._camera, this._error);

  final WifiNetworkControl _camera;
  final Exception _error;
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
    throw _error;
  }

  @override
  Future<void> leave() => _camera.leave();

  @override
  Future<String?> currentSsid() => _camera.currentSsid();

  @override
  Stream<void> get lost => _camera.lost;
}

Finder _key(String key) => find.byKey(Key(key));

final Finder _question = find.byType(DesktopWifiQuestion).hitTestable();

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
  testWidgets('the Library asks before it takes the Mac offline, leaving the '
      'camera off meanwhile; once joined it does not ask after a loss, but '
      'after the Wi-Fi was disconnected', (tester) async {
    final app = await _open(tester, poweredOn: false);
    await pumpUntilFound(tester, _question);
    expect(find.text("Join GR IV's Wi-Fi?"), findsOneWidget);
    expect(find.textContaining('no internet until you'), findsOneWidget);
    // Readable over the photos: on a card, not on them.
    expect(
      find.descendant(of: _question, matching: find.byType(DesktopCard)),
      findsOneWidget,
    );
    await _expectNoJoin(tester, app);
    expect(app.camera.poweredOn, isFalse);

    await _click(tester, 'wifi-question-join');
    await _until(tester, app, ConnectionStatus.connected);
    await pumpUntilFound(tester, find.byType(DesktopShotCell));
    expect(_question, findsNothing);

    // Switched off at the camera and on again.
    app.camera.poweredOn = false;
    await _until(tester, app, ConnectionStatus.bluetooth);
    app.camera.poweredOn = true;
    await _until(tester, app, ConnectionStatus.connected);

    await _click(tester, 'sidebar-disconnect-wifi');
    await _until(tester, app, ConnectionStatus.bluetooth);
    await _expectNoJoin(tester, app);
    expect(app.models.desktopNavigation.page, DesktopPage.library);
    expect(find.byType(DesktopShotCell), findsWidgets);
    expect(_key('library-connect'), findsOneWidget);

    await _click(tester, 'sidebar-library');
    await pumpUntilFound(tester, _question);
    await app.dispose();
  }, variant: onMac);

  testWidgets('after Not now the Library shows its photos and does not ask '
      'until the user acts; Connect there joins', (tester) async {
    final app = await _open(tester, staysOnline: true);
    await pumpUntilFound(tester, find.byType(DesktopShotCell));
    await _click(tester, 'sidebar-disconnect-wifi');
    await _until(tester, app, ConnectionStatus.bluetooth);
    app.camera.computerNetwork = const ComputerNetwork(staysOnline: false);
    await pumpRounds(tester, 1);
    await _click(tester, 'sidebar-library');

    await _click(tester, 'wifi-question-dont-ask');
    await _click(tester, 'wifi-question-not-now');
    await _expectNoJoin(tester, app);
    expect(_question, findsNothing);
    expect(find.byType(DesktopShotCell), findsWidgets);
    expect(app.models.settings.askBeforeOffline, isTrue);

    await _click(tester, 'library-connect');
    await _until(tester, app, ConnectionStatus.connected);
    expect(_key('library-connect'), findsNothing);
    await app.dispose();
  }, variant: onMac);

  testWidgets('a Mac that stays online is not asked, and the sidebar follows '
      'the cable', (tester) async {
    final app = await _open(tester, staysOnline: true);
    await _until(tester, app, ConnectionStatus.connected);
    await pumpRounds(tester, 2);
    expect(find.text(_online), findsOneWidget);

    app.camera.computerNetwork = const ComputerNetwork(staysOnline: false);
    await pumpUntilFound(tester, find.text(_offline));
    expect(find.text(_online), findsNothing);
    await app.dispose();
  }, variant: onMac);

  testWidgets("Don't ask again joins every time from then on", (tester) async {
    final app = await _open(tester);
    await _click(tester, 'wifi-question-dont-ask');
    await _click(tester, 'wifi-question-join');
    await _until(tester, app, ConnectionStatus.connected);
    expect(app.models.settings.askBeforeOffline, isFalse);

    await _click(tester, 'sidebar-disconnect-wifi');
    await _until(tester, app, ConnectionStatus.bluetooth);
    await _click(tester, 'sidebar-library');
    await _until(tester, app, ConnectionStatus.connected);
    await app.dispose();
  }, variant: onMac);

  testWidgets('live view asks too, in words that follow the cable; Remote '
      'withdraws the question', (tester) async {
    final app = await _open(
      tester,
      shootMode: ShootMode.liveView,
      page: DesktopPage.shoot,
    );
    await pumpUntilFound(tester, _question);
    app.camera.computerNetwork = const ComputerNetwork(staysOnline: true);
    await pumpUntilFound(tester, find.text('Internet stays on'));
    expect(find.textContaining('no internet until you'), findsNothing);
    app.camera.computerNetwork = const ComputerNetwork(staysOnline: false);
    await pumpUntilFound(tester, find.text('No internet meanwhile'));

    await tapWhenReady(tester, find.byKey(const ValueKey(ShootMode.remote)));
    await _expectNoJoin(tester, app);
    expect(_question, findsNothing);

    await tapWhenReady(tester, find.byKey(const ValueKey(ShootMode.liveView)));
    await _click(tester, 'wifi-question-join');
    await pumpUntilFound(tester, _key('live-picture'));
    await app.dispose();
  }, variant: onMac);

  testWidgets('a page that needs no Wi-Fi withdraws the question', (
    tester,
  ) async {
    final app = await _open(tester);
    await pumpUntilFound(tester, _question);
    for (final page in ['shoot', 'settings']) {
      await _click(tester, 'sidebar-$page');
      await _expectNoJoin(tester, app);
      expect(app.models.connection.offlineQuestion, isFalse);
      await _click(tester, 'sidebar-library');
      await pumpUntilFound(tester, _question);
    }
    await app.dispose();
  }, variant: onMac);

  testWidgets("Connect on the camera's page is the answer itself, beside what "
      'the Mac is on', (tester) async {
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
    // Nor does the Library ask on that Wi-Fi.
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

  group('after live view was disconnected', () {
    Future<TestApp> disconnected(WidgetTester tester) async {
      final app = await _open(
        tester,
        staysOnline: true,
        shootMode: ShootMode.liveView,
        page: DesktopPage.shoot,
      );
      await pumpUntilFound(tester, _key('live-picture'));
      await _click(tester, 'sidebar-disconnect-wifi');
      await _until(tester, app, ConnectionStatus.bluetooth);
      await _expectNoJoin(tester, app);
      return app;
    }

    testWidgets('a window hidden and shown again joins nothing', (
      tester,
    ) async {
      final app = await disconnected(tester);
      [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ].forEach(tester.binding.handleAppLifecycleStateChanged);
      await _expectNoJoin(tester, app);
      expect(find.byType(DesktopNotConnected).hitTestable(), findsOneWidget);
      await app.dispose();
    }, variant: onMac);

    testWidgets('choosing Shoot again joins', (tester) async {
      final app = await disconnected(tester);
      await _click(tester, 'sidebar-shoot');
      await _until(tester, app, ConnectionStatus.connected);
      await app.dispose();
    }, variant: onMac);

    testWidgets('choosing Live view after Remote joins', (tester) async {
      final app = await disconnected(tester);
      await tapWhenReady(tester, find.byKey(const ValueKey(ShootMode.remote)));
      await _expectNoJoin(tester, app);
      await tapWhenReady(
        tester,
        find.byKey(const ValueKey(ShootMode.liveView)),
      );
      await _until(tester, app, ConnectionStatus.connected);
      await app.dispose();
    }, variant: onMac);
  });

  testWidgets("a Mac left on the camera's Wi-Fi is told what to do, and not "
      'asked about a network it is not on', (tester) async {
    final app = await _open(tester, page: DesktopPage.settings);
    app.camera.computerNetwork = const ComputerNetwork(
      staysOnline: false,
      stillOnCamera: true,
    );
    await pumpUntilFound(tester, find.text("Still on a camera's Wi-Fi"));
    expect(_key('sidebar-disconnect-wifi'), findsNothing);

    await _click(tester, 'sidebar-library');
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
    await pumpUntilFound(
      tester,
      find.textContaining('192.168.0.x'),
      timeout: const Duration(seconds: 60),
    );
    await app.dispose();
  }, variant: onMac);

  testWidgets('the question is answered with the keyboard, and a rail says '
      'whether the Mac is online', (tester) async {
    final app = await _open(tester, size: const Size(960, 640));
    await pumpUntilFound(tester, _question);
    Future<void> press(String key) async {
      bool focused() => Focus.of(
        tester.element(
          find.descendant(of: _key(key), matching: find.byType(Text)).first,
        ),
      ).hasPrimaryFocus;
      for (var i = 0; i < 40 && !focused(); i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      expect(focused(), isTrue, reason: 'Tab reaches $key');
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
    }

    final semantics = tester.ensureSemantics();
    await press('wifi-question-dont-ask');
    expect(
      tester.getSemantics(find.bySemanticsLabel("Don't ask again")),
      isSemantics(isToggled: true, hasToggledState: true),
    );
    semantics.dispose();
    await press('wifi-question-join');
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
