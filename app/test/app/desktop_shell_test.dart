import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:gr_fake_camera/gr_fake_camera.dart';
import 'package:gr_protocol/gr_protocol.dart'
    show
        BleAdapterState,
        BleAdvertisement,
        BleConnection,
        BleScanRate,
        BleTransport;
import 'package:grphoto/src/cameras/domain/saved_camera.dart';
import 'package:grphoto/src/connection/domain/camera_tab.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';
import 'package:grphoto/src/connection/domain/unused_wifi.dart';
import 'package:grphoto/src/connection/presentation/connect_failure_view.dart';
import 'package:grphoto/src/connection/presentation/desktop_not_connected.dart';
import 'package:grphoto/src/library/presentation/desktop_library_page.dart';
import 'package:grphoto/src/library/presentation/desktop_shot_grid.dart';
import 'package:grphoto/src/navigation/domain/desktop_navigation.dart';
import 'package:grphoto/src/navigation/presentation/desktop_sidebar.dart';
import 'package:grphoto/src/settings/domain/settings.dart';
import 'package:grphoto/src/shared/widgets/desktop_pressable.dart';
import 'package:grphoto/src/shared/window/desktop_window.dart';
import 'package:grphoto/src/shoot/presentation/desktop_shoot_page.dart';
import 'package:material_ui/material_ui.dart';

import '../support/test_app.dart';

const _first = '1234567';
const _second = '7654321';

/// The app with the camera [_first] saved, in a window of 1280 x 800 unless
/// [size] says otherwise.
Future<TestApp> _open(
  WidgetTester tester, {
  bool connectWhenNearby = true,
  Size size = const Size(1280, 800),
  FakeCameraConfig config = const FakeCameraConfig(bonded: true),
  BleTransport Function(BleTransport camera)? transport,
  FutureOr<void> Function(TestApp app)? before,
}) async {
  final app = (await tester.runAsync(() async {
    final app = await createTestApp(
      config: config,
      saveCamera: true,
      transport: transport,
      // Gives up on a camera out of reach in seconds.
      sessionOptions: const GrSessionOptions(
        scanTimeout: Duration(seconds: 2),
        bleReconnectDelays: [Duration(milliseconds: 50)],
        bleLostAfter: Duration(seconds: 2),
        maxBleReconnectAttempts: 2,
      ),
    );
    app.models.settings.connectWhenNearby = connectWhenNearby;
    await before?.call(app);
    return app;
  }))!;
  await app.pumpDesktop(tester, size: size);
  return app;
}

/// Presses Connect on the page, above its photos or without any.
Future<void> _joinWifi(WidgetTester tester) => tapWhenReady(
  tester,
  find
      .byWidgetPredicate(
        (w) =>
            w.key == const Key('page-connect') ||
            w.key == const Key('banner-connect'),
      )
      .hitTestable(),
);

/// Shows every page; one that overflows fails the test.
Future<void> _eachPage(WidgetTester tester, TestApp app) async {
  final navigation = app.models.desktopNavigation;
  for (final page in DesktopPage.values) {
    page == DesktopPage.camera
        ? unawaited(navigation.showCamera(_first))
        : navigation.show(page);
    await pumpRounds(tester, 15);
  }
}

Future<void> _click(WidgetTester tester, String key) =>
    tapWhenReady(tester, find.byKey(Key(key)));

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

String _state(WidgetTester tester, String serial) =>
    tester.widget<Text>(find.byKey(Key('sidebar-camera-state-$serial'))).data!;

Finder get _library => find.byType(DesktopLibraryPage).hitTestable();

void main() {
  testWidgets('Tab goes through the page and the sidebar one after the '
      'other', (tester) async {
    final app = await _open(tester);
    await _click(tester, 'sidebar-shoot');
    await pumpUntil(
      tester,
      () =>
          tester
              .widgetList<DesktopPressable>(
                find.byKey(const Key('shoot-shutter')),
              )
              .singleOrNull
              ?.onPressed !=
          null,
      reason: 'the page with its controls',
    );
    final sides = <bool>[];
    final visited = <FocusNode>{};
    while (true) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final focus = FocusManager.instance.primaryFocus!;
      if (!visited.add(focus)) break;
      sides.add(
        focus.context!.findAncestorWidgetOfExactType<DesktopSidebar>() != null,
      );
    }
    expect(sides, containsAll([true, false]));
    var changes = 0;
    for (var i = 1; i < sides.length; i++) {
      if (sides[i] != sides[i - 1]) changes++;
    }
    expect(changes, 1, reason: '$sides');
    await app.dispose();
  }, variant: onMac);

  testWidgets('the Library says above its photos when the camera is gone, and '
      'links it again when it is chosen again', (tester) async {
    final app = await _open(tester);
    await _joinWifi(tester);
    await _until(tester, app, ConnectionStatus.connected);
    await pumpUntilFound(tester, find.byType(DesktopShotCell));
    expect(_state(tester, _first), 'Wi-Fi, 82%');

    app.camera.inRange = false;
    await pumpUntil(
      tester,
      () => switch (app.models.connection.status) {
        ConnectionStatus.offline || ConnectionStatus.failed => true,
        _ => false,
      },
      reason: 'the camera given up on',
      timeout: const Duration(seconds: 60),
    );
    await pumpRounds(tester, 5);
    expect(_library, findsOneWidget);
    expect(app.models.desktopNavigation.page, DesktopPage.library);
    expect(find.byType(ConnectFailureView), findsOneWidget);
    expect(find.byType(DesktopShotCell), findsWidgets);
    expect(find.text('Connecting…'), findsNothing);

    app.camera.inRange = true;
    await pumpRounds(tester, 20);
    await _click(tester, 'sidebar-library');
    await _until(tester, app, ConnectionStatus.bluetooth);
    await app.dispose();
  }, variant: onMac);

  testWidgets('the Library says its Wi-Fi was left for lack of use, and '
      'Connect joins it again', (tester) async {
    final app = await _open(tester);
    await _joinWifi(tester);
    await _until(tester, app, ConnectionStatus.connected);
    await pumpUntilFound(tester, find.byType(DesktopShotCell));

    unawaited(
      app.models.connection.leaveUnusedWifi(
        const UnusedFor(Duration(minutes: 5)),
      ),
    );
    await _until(tester, app, ConnectionStatus.bluetooth);
    await pumpRounds(tester, 5);
    expect(find.text('Connecting…'), findsNothing);
    expect(find.byType(DesktopShotCell), findsWidgets);

    await _click(tester, 'banner-connect');
    await _until(tester, app, ConnectionStatus.connected);
    await pumpRounds(tester, 5);
    expect(find.byKey(const Key('banner-connect')), findsNothing);
    await app.dispose();
  }, variant: onMac);

  for (final (page, status) in [
    (DesktopPage.library, ConnectionStatus.connected),
    (DesktopPage.shoot, ConnectionStatus.bluetooth),
  ]) {
    testWidgets('disconnected, ${page.name} says so and Connect links what it '
        'needs', (tester) async {
      final app = await _open(tester, connectWhenNearby: false);
      await _click(tester, 'sidebar-${page.name}');
      await _until(tester, app, ConnectionStatus.bluetooth);
      unawaited(app.models.connection.disconnect());
      await _until(tester, app, ConnectionStatus.offline);
      await pumpRounds(tester, 5);
      expect(find.text('Camera not connected').hitTestable(), findsOneWidget);
      expect(find.textContaining('Connecting').hitTestable(), findsNothing);

      await tapWhenReady(
        tester,
        find.byKey(const Key('page-connect')).hitTestable(),
      );
      await _until(tester, app, status);
      await pumpRounds(tester, 5);
      expect(find.byType(DesktopNotConnected).hitTestable(), findsNothing);
      await app.dispose();
    }, variant: onMac);
  }

  testWidgets('live view whose Wi-Fi was left gets it back with Connect', (
    tester,
  ) async {
    final app = await _open(
      tester,
      connectWhenNearby: false,
      before: (app) => app.models.settings.shootMode = ShootMode.liveView,
    );
    await _click(tester, 'sidebar-shoot');
    await _joinWifi(tester);
    await _until(tester, app, ConnectionStatus.connected);
    unawaited(
      app.models.connection.leaveUnusedWifi(
        const UnusedFor(Duration(minutes: 5)),
      ),
    );
    await _until(tester, app, ConnectionStatus.bluetooth);
    await pumpUntil(
      tester,
      () => app.models.connection.bleLinked,
      reason: 'Bluetooth',
    );
    await pumpRounds(tester, 20);
    expect(app.models.connection.liveViewWanted, isTrue);
    await _click(tester, 'page-connect');
    await _until(tester, app, ConnectionStatus.connected);
    await app.dispose();
  }, variant: onMac);

  testWidgets('the scan for the other camera pauses while something uses the '
      "camera's Wi-Fi", (tester) async {
    final app = await _open(tester, before: _addSecond);
    await _joinWifi(tester);
    await _until(tester, app, ConnectionStatus.connected);
    await pumpUntil(tester, () => app.ble.scanning == 1, reason: 'the scan');

    final release = app.models.idle.hold();
    await pumpUntil(tester, () => app.ble.scanning == 0, reason: 'no scan');
    release();
    await pumpUntil(tester, () => app.ble.scanning == 1, reason: 'the scan');
    await app.dispose();
  }, variant: onMac);

  testWidgets('Looks tells the owner of a GR IV with old firmware to update '
      'it', (tester) async {
    final app = await _open(
      tester,
      connectWhenNearby: false,
      config: const FakeCameraConfig(bonded: true, firmware: '1.03'),
    );
    await _click(tester, 'sidebar-looks');
    await _click(tester, 'looks-connect');
    await _until(tester, app, ConnectionStatus.bluetooth);
    await pumpUntilFound(tester, find.textContaining('firmware 1.04 or later'));
    await app.dispose();
  }, variant: onMac);

  testWidgets(
    'closing what covers Shoot keeps the Wi-Fi join asked for there',
    (tester) async {
      final app = await _open(tester, connectWhenNearby: false);
      unawaited(app.models.desktopNavigation.showCamera(_first));
      await _click(tester, 'sidebar-shoot');
      await _until(tester, app, ConnectionStatus.bluetooth);
      unawaited(app.models.connection.disconnect());
      await _until(tester, app, ConnectionStatus.offline);

      showDialog<void>(
        context: tester.element(find.byType(DesktopShootPage)),
        builder: (_) => const Dialog(child: Text('Over the page')),
      ).ignore();
      await pumpUntilFound(tester, find.text('Over the page'));
      unawaited(app.models.connection.joinWifi());
      await tester.pump();
      expect(app.models.connection.step, ConnectStep.bluetooth);
      Navigator.of(tester.element(find.text('Over the page'))).pop();
      await _until(tester, app, ConnectionStatus.connected);
      await app.dispose();
    },
    variant: onMac,
  );

  testWidgets('Settings leaves a Wi-Fi that is up alone', (tester) async {
    final app = await _open(tester);
    await _joinWifi(tester);
    await _until(tester, app, ConnectionStatus.connected);

    await _click(tester, 'sidebar-settings');
    await pumpRounds(tester, 20);
    expect(app.models.connection.status, ConnectionStatus.connected);
    expect(app.models.connection.tab, isNull);
    expect(app.models.connection.wifiNeeded, isFalse);

    // Kept, so the Library is there at once.
    await _click(tester, 'sidebar-library');
    expect(app.models.connection.status, ConnectionStatus.connected);
    expect(app.models.connection.wifiNeeded, isTrue);
    await app.dispose();
  }, variant: onMac);

  testWidgets('Settings does not stop a Wi-Fi being joined', (tester) async {
    final app = await _open(tester);
    await _joinWifi(tester);
    final connection = app.models.connection;
    await pumpUntil(
      tester,
      () =>
          connection.status == ConnectionStatus.connecting &&
          connection.step == ConnectStep.wifi,
      reason: 'the Wi-Fi being joined',
    );
    await _click(tester, 'sidebar-settings');
    expect(connection.tab, isNull);
    await _until(tester, app, ConnectionStatus.connected);
    await app.dispose();
  }, variant: onMac);

  testWidgets('Shoot turns the camera on over Bluetooth on every visit, and a '
      'page that needs no camera turns it back off', (tester) async {
    final app = await _open(
      tester,
      connectWhenNearby: false,
      config: const FakeCameraConfig(bonded: true, poweredOn: false),
    );
    for (var visit = 0; visit < 2; visit++) {
      await _click(tester, 'sidebar-shoot');
      await pumpUntil(
        tester,
        () => app.camera.poweredOn,
        reason: 'the camera on, visit $visit',
      );
      await _until(tester, app, ConnectionStatus.bluetooth);
      expect(app.camera.wlanOn, isFalse);

      await _click(tester, 'sidebar-settings');
      await pumpUntil(
        tester,
        () => !app.camera.poweredOn,
        reason: 'the camera off, visit $visit',
      );
    }
    await app.dispose();
  }, variant: onMac);

  testWidgets('without Connect when nearby, opening the window links nothing', (
    tester,
  ) async {
    final app = await _open(tester, connectWhenNearby: false);
    await pumpUntil(
      tester,
      () => _state(tester, _first) == 'Nearby · on',
      reason: 'the camera seen',
    );
    expect(app.models.connection.status, ConnectionStatus.offline);
    expect(app.ble.connects, 0);
    await app.dispose();
  }, variant: onMac);

  testWidgets('a window opened hidden looks for the camera once it is seen', (
    tester,
  ) async {
    goOffScreen(tester);
    final app = await _open(tester);
    await pumpRounds(tester, 20);
    expect(app.ble.scans, 0);

    comeBackOnScreen(tester);
    await _until(tester, app, ConnectionStatus.bluetooth);
    await app.dispose();
  }, variant: onMac);

  testWidgets('a page is as it was left when it is shown again', (
    tester,
  ) async {
    final app = await _open(
      tester,
      connectWhenNearby: false,
      // Low enough for Settings to scroll.
      size: const Size(960, 440),
    );
    await _click(tester, 'sidebar-settings');
    final list = find
        .descendant(
          of: find.byType(Scrollable).hitTestable(),
          matching: find.byType(Scrollable),
          matchRoot: true,
        )
        .last;
    final position = tester.state<ScrollableState>(list).position..jumpTo(60);
    await _click(tester, 'sidebar-library');
    await _click(tester, 'sidebar-settings');
    expect(tester.state<ScrollableState>(list).position, same(position));
    expect(position.pixels, 60);
    await app.dispose();
  }, variant: onMac);

  testWidgets('choosing another camera shows its page and switches to it; '
      'choosing the current one only shows its page', (tester) async {
    late final FakeGrCamera other;
    final app = await _open(
      tester,
      connectWhenNearby: false,
      transport: (first) {
        other = FakeGrCamera(
          media: syntheticMedia(),
          config: const FakeCameraConfig(
            bonded: true,
            serial: _second,
            deviceId: _secondId,
          ),
        );
        return _TwoCameras(first, other.transport);
      },
      before: _addSecond,
    );

    await _click(tester, 'sidebar-camera-$_first');
    await pumpRounds(tester, 10);
    expect(app.models.desktopNavigation.cameraSerial, _first);
    expect(app.ble.connects, 0);

    await _click(tester, 'sidebar-camera-$_second');
    await _until(tester, app, ConnectionStatus.bluetooth);
    expect(app.models.cameras.current!.serial, _second);
    expect(app.models.desktopNavigation.cameraSerial, _second);
    expect(app.ble.connected, [_secondId]);
    expect(_state(tester, _second), startsWith('Bluetooth'));

    await app.dispose();
    await tester.runAsync(other.close);
  }, variant: onMac);

  testWidgets('the active camera has its own heading, apart from the others '
      'when there are any; a double click on another only switches once', (
    tester,
  ) async {
    const third = '7654323';
    final app = await _open(tester, connectWhenNearby: false);
    List<String> sidebar() => [
      for (final text in tester.widgetList<Text>(
        find.descendant(
          of: find.byType(DesktopSidebar),
          matching: find.byType(Text),
        ),
      ))
        if (const {
          'Cameras',
          'Active camera',
          'Other cameras',
          'GR IV',
          'Second',
          'Third',
        }.contains(text.data))
          text.data!,
    ];
    expect(sidebar(), ['Cameras', 'GR IV']);

    await tester.runAsync(() async {
      await _addSecond(app);
      await app.models.cameras.add(
        SavedCamera(
          paired: const GrPairedCamera(
            deviceId: '00:00:5E:00:53:BA',
            serialNumber: third,
            modelName: 'RICOH GR IIIx',
            firmwareRevision: '1.50',
            bluetoothDeviceName: 'GR_0053BA',
          ),
          name: 'Third',
          pairedAt: DateTime(2026, 11, 9),
        ),
      );
      await app.models.cameras.select(_first);
    });
    await tester.pump();
    expect(sidebar(), [
      'Active camera',
      'GR IV',
      'Other cameras',
      'Second',
      'Third',
    ]);

    final place = tester.getCenter(
      find.byKey(const Key('sidebar-camera-$_second')),
    );
    await tester.tapAt(place);
    await pumpUntil(
      tester,
      () => app.models.cameras.current?.serial == _second,
      reason: 'the camera clicked',
    );
    await tester.pump();
    expect(sidebar(), [
      'Active camera',
      'Second',
      'Other cameras',
      'GR IV',
      'Third',
    ]);
    await tester.tapAt(place);
    await pumpRounds(tester, 5);
    expect(app.models.cameras.current?.serial, _second);
    await tester.pump(const Duration(seconds: 1));
    await tester.tapAt(place);
    await pumpUntil(
      tester,
      () => app.models.cameras.current?.serial == _first,
      reason: 'the one there now',
    );
    await _until(tester, app, ConnectionStatus.bluetooth);
    await app.dispose();
  }, variant: onMac);

  testWidgets('a page the user is asked about and stays on is not left for '
      'another page or camera, nor by quitting', (tester) async {
    final app = await _open(
      tester,
      connectWhenNearby: false,
      before: _addSecond,
    );
    final navigation = app.models.desktopNavigation;
    var asked = 0;
    Completer<bool>? answer;
    final stopAsking = navigation.askBeforeLeaving(() {
      asked++;
      return (answer = Completer()).future;
    });

    var answered = 0;
    Future<void> answerWith({required bool leave}) async {
      await pumpUntil(tester, () => asked > answered, reason: 'the question');
      expect(asked, ++answered);
      answer!.complete(leave);
      await pumpRounds(tester, 5);
    }

    await _click(tester, 'sidebar-looks');
    // The question is still open: this is not a second one.
    await _click(tester, 'sidebar-shoot');
    await answerWith(leave: false);
    expect(navigation.page, DesktopPage.library);

    await _click(tester, 'sidebar-camera-$_second');
    await answerWith(leave: false);
    expect(navigation.page, DesktopPage.library);
    expect(app.models.cameras.current?.serial, _first);

    final quit = tester.binding.handleRequestAppExit();
    await answerWith(leave: false);
    expect(await quit, AppExitResponse.cancel);

    await _click(tester, 'sidebar-looks');
    await answerWith(leave: true);
    expect(navigation.page, DesktopPage.looks);

    stopAsking();
    await _click(tester, 'sidebar-settings');
    expect(asked, 4);
    expect(navigation.page, DesktopPage.settings);
    expect(await quitWhenReady(tester), AppExitResponse.exit);
    await app.dispose();
  }, variant: onMac);

  testWidgets('a camera forgotten on its page gives way to the other one, and '
      'the last one to the welcome screen', (tester) async {
    final app = await _open(
      tester,
      connectWhenNearby: false,
      before: _addSecond,
    );
    await _click(tester, 'sidebar-camera-$_second');
    unawaited(app.models.forgetCamera(_second));
    await pumpRounds(tester, 5);
    expect(app.models.desktopNavigation.cameraSerial, _first);
    expect(find.byKey(const Key('sidebar-camera-$_second')), findsNothing);

    unawaited(app.models.forgetCamera(_first));
    await pumpUntilFound(tester, find.byKey(const Key('cameras-add')));
    expect(find.byKey(const Key('sidebar-library')), findsNothing);
    await app.dispose();
  }, variant: onMac);

  testWidgets('a camera linked while something covers the page is kept on for '
      'the page once that is gone', (tester) async {
    final app = await _open(tester, connectWhenNearby: false);
    await _click(tester, 'sidebar-add-camera');
    await pumpUntilFound(tester, find.byKey(const Key('pair-add-$_first')));
    unawaited(app.models.connection.connect());
    await _until(tester, app, ConnectionStatus.bluetooth);
    await pumpRounds(tester, 20);
    expect(app.models.connection.tab, isNull);

    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await pumpUntil(
      tester,
      () => app.models.connection.tab == CameraTab.library,
      reason: 'the Library to need the camera',
    );
    await app.dispose();
  }, variant: onMac);

  testWidgets('the toolbar and the empty sidebar drag the window; a double '
      'click is the title bar’s; a button is only a button', (tester) async {
    final app = await _open(tester, connectWhenNearby: false);
    app.desktopWindow!.actions.clear();
    final actions = app.desktopWindow!.actions;
    await tester.dragFrom(const Offset(700, 26), const Offset(30, 10));
    await tester.dragFrom(const Offset(100, 500), const Offset(30, 10));
    expect(actions, [WindowAction.drag, WindowAction.drag]);

    actions.clear();
    await tester.tapAt(const Offset(700, 26));
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(const Offset(700, 26));
    await tester.pump();
    expect(actions, [WindowAction.titleBarDoubleClick]);

    actions.clear();
    await tester.drag(
      find.byKey(const Key('sidebar-shoot')),
      const Offset(30, 0),
    );
    expect(actions, isEmpty);
    await app.dispose();
  }, variant: onMac);

  testWidgets('the menu bar opens pages, but not over pairing', (tester) async {
    final app = await _open(tester, connectWhenNearby: false);
    await chooseMenuItem(tester, 'Looks');
    expect(app.models.desktopNavigation.page, DesktopPage.looks);

    await _click(tester, 'sidebar-add-camera');
    await pumpRounds(tester, 5);
    expect(menuItem(tester, 'Library').onSelected, isNull);
    expect(menuItem(tester, 'Settings…').onSelected, isNull);
    await app.dispose();
  }, variant: onMac);

  testWidgets('Cut and Paste in the menu bar work in a text field', (
    tester,
  ) async {
    String? clipboard = 'GR';
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        switch (call.method) {
          case 'Clipboard.setData':
            clipboard = (call.arguments as Map)['text'] as String?;
          case 'Clipboard.getData':
            return {'text': clipboard};
          case 'Clipboard.hasStrings':
            return {'value': true};
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final app = await _open(tester, connectWhenNearby: false);
    final text = TextEditingController(text: 'IV');
    addTearDown(text.dispose);
    showDialog<void>(
      context: tester.element(find.byType(DesktopLibraryPage)),
      builder: (_) =>
          Dialog(child: TextField(controller: text, autofocus: true)),
    ).ignore();
    await pumpRounds(tester, 20);

    await chooseMenuItem(tester, 'Select All');
    await chooseMenuItem(tester, 'Cut');
    expect(text.text, isEmpty);
    expect(clipboard, 'IV');
    clipboard = 'GR IV';
    await chooseMenuItem(tester, 'Paste');
    expect(text.text, 'GR IV');
    await app.dispose();
  }, variant: onMac);

  testWidgets('a button that stays in its place on every page collapses the '
      'sidebar and expands it; a narrow window has none and collapses it '
      'anyway', (tester) async {
    final app = await _open(tester, connectWhenNearby: false);
    final settings = app.models.settings;
    final toggle = find.byKey(const Key('sidebar-toggle')).hitTestable();
    final sidebar = find.byType(DesktopSidebar);
    bool isRail() => tester.getSize(sidebar).width < 100;
    Future<void> resize(Size size) async {
      setWindowSize(tester, size);
      await pumpRounds(tester, 3);
    }

    expect(isRail(), isFalse);
    final place = tester.getRect(toggle);
    expect(place.overlaps(tester.getRect(sidebar)), isFalse);
    await tester.tap(toggle);
    await pumpRounds(tester, 3);
    expect(isRail(), isTrue);
    expect(settings.sidebarCollapsed, isTrue);
    for (final page in DesktopPage.values) {
      page == DesktopPage.camera
          ? unawaited(app.models.desktopNavigation.showCamera(_first))
          : app.models.desktopNavigation.show(page);
      await pumpRounds(tester, 3);
      expect(tester.getRect(toggle), place, reason: '$page');
    }

    await resize(const Size(1040, 700));
    expect(toggle, findsNothing);
    await resize(const Size(1041, 700));
    await tester.tap(toggle);
    await pumpRounds(tester, 3);
    expect(isRail(), isFalse);
    expect(settings.sidebarCollapsed, isFalse);

    await resize(const Size(1040, 700));
    expect(isRail(), isTrue);
    expect(toggle, findsNothing);
    await resize(const Size(1041, 700));
    expect(isRail(), isFalse);
    expect(tester.getRect(toggle), place);
    app.desktopWindow!.fullScreen.value = true;
    await tester.pump();
    expect(tester.getRect(toggle).left, lessThan(place.left));
    await app.dispose();
  }, variant: onMac);

  for (final language in ['de', 'el']) {
    testWidgets('every page fits the smallest window in $language', (
      tester,
    ) async {
      final app = await _open(
        tester,
        size: const Size(960, 640),
        before: (app) => app.models.settings.languageTag = language,
      );
      await _eachPage(tester, app);
      app.models.desktopNavigation.show(DesktopPage.library);
      await _joinWifi(tester);
      await _until(tester, app, ConnectionStatus.connected);
      app.models.settings.sidebarCollapsed = true;
      // Just wide enough for the button that expands the sidebar.
      for (final width in [960.0, 1041.0]) {
        setWindowSize(tester, Size(width, 640));
        await _eachPage(tester, app);
      }
      await app.dispose();
    }, variant: onMac);
  }
}

const _secondId = '00:00:5E:00:53:B9';

Future<void> _addSecond(TestApp app) async {
  await app.models.cameras.add(
    SavedCamera(
      paired: const GrPairedCamera(
        deviceId: _secondId,
        serialNumber: _second,
        modelName: 'RICOH GR IV',
        firmwareRevision: '1.20',
        bluetoothDeviceName: 'GR_H0053B9',
      ),
      name: 'Second',
      pairedAt: DateTime(2026, 11, 8),
    ),
  );
  await app.models.cameras.select(_first);
}

/// Two cameras in reach, told apart by the second one's device id.
final class _TwoCameras implements BleTransport {
  new(this._one, this._two);

  final BleTransport _one;
  final BleTransport _two;

  @override
  Future<BleAdapterState> adapterState() => _one.adapterState();

  @override
  Stream<BleAdvertisement> scan({
    List<String> serviceUuids = const [],
    BleScanRate? rate,
  }) => _one.scan(serviceUuids: serviceUuids, rate: rate);

  @override
  Future<BleConnection> connect(String deviceId, {required Duration timeout}) =>
      (deviceId == _secondId ? _two : _one).connect(deviceId, timeout: timeout);

  @override
  Future<void> close() async {
    await _one.close();
    await _two.close();
  }
}
