import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:gr_fake_camera/gr_fake_camera.dart';
import 'package:grphoto/src/cameras/domain/saved_camera.dart';
import 'package:grphoto/src/connection/domain/connect_failure.dart';
import 'package:grphoto/src/connection/domain/connection_controller.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';
import 'package:grphoto/src/connection/domain/link_state.dart';
import 'package:grphoto/src/connection/presentation/camera_pill.dart';
import 'package:grphoto/src/library/presentation/library_screen.dart';
import 'package:grphoto/src/looks/presentation/looks_screen.dart';
import 'package:grphoto/src/navigation/presentation/camera_top_bar.dart';
import 'package:grphoto/src/pairing/presentation/pairing_flow.dart';
import 'package:grphoto/src/shared/widgets/gr_dialog.dart';
import 'package:grphoto/src/shared/widgets/sample_photos.dart';
import 'package:grphoto/src/shoot/presentation/shoot_screen.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/test_app.dart';

const _cameras = Key('cameras');

/// The GR IIIx paired earlier, which is not around.
const _other = GrPairedCamera(
  deviceId: '00:00:5E:00:53:01',
  serialNumber: '1111111',
  modelName: 'RICOH GR IIIx',
);

/// The whole app on a phone-sized screen with the fake GR IV paired.
/// [bluetoothPermission] is what the permission request answers, and
/// [connectWhenNearby] the setting of that name.
Future<TestApp> _start(
  WidgetTester tester, {
  FakeCameraConfig config = const FakeCameraConfig(bonded: true),
  GrSessionOptions sessionOptions = const GrSessionOptions(),
  List<Duration> redialDelays = const [Duration(milliseconds: 20)],
  bool withOther = false,
  bool bluetoothPermission = true,
  bool connectWhenNearby = true,
}) async {
  tester.view
    ..physicalSize = const Size(1170, 2532)
    ..devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final app = (await tester.runAsync(() async {
    final app = await createTestApp(
      config: config,
      saveCamera: true,
      sessionOptions: sessionOptions,
      redialDelays: redialDelays,
    );
    if (withOther) {
      final cameras = app.models.cameras;
      await cameras.add(
        SavedCamera(paired: _other, name: 'Street', pairedAt: DateTime(2026)),
      );
      await cameras.select(config.serial);
    }
    app.bluetoothPermission = bluetoothPermission;
    if (!connectWhenNearby) app.models.settings.connectWhenNearby = false;
    return app;
  }))!;
  await app.pumpApp(tester);
  return app;
}

Future<void> _tap(WidgetTester tester, Key key) =>
    tapWhenReady(tester, find.byKey(key));

Future<void> _untilStatus(
  WidgetTester tester,
  TestApp app,
  ConnectionStatus status,
) => pumpUntil(
  tester,
  () => app.models.connection.status == status,
  reason: status.name,
);

/// A camera that does not advertise and never answers, failing fast.
const _unreachable = FakeCameraConfig(bonded: true, unreachable: true);
const _failFast = GrSessionOptions(
  scanTimeout: Duration(seconds: 1),
  bleConnectTimeout: Duration(seconds: 1),
  bleConnectAttempts: 1,
);

/// A camera whose lost Bluetooth link counts as gone after 1.5 s; only
/// that time ends the reconnect.
const _goneSoon = GrSessionOptions(
  bleReconnectDelays: [Duration(milliseconds: 100)],
  maxBleReconnectAttempts: 1000,
  bleLostAfter: Duration(milliseconds: 1500),
);

/// Ends the session the way switching or forgetting the camera does, and
/// waits for the close (it runs on the fake camera's pumped timers).
Future<void> _disconnect(
  WidgetTester tester,
  ConnectionController connection,
) async {
  var closed = false;
  unawaited(connection.disconnect().whenComplete(() => closed = true));
  await pumpUntil(tester, () => closed, reason: 'session closed');
}

/// The opacity the card's link icon is drawn at while it shows [link].
double _iconOpacity(WidgetTester tester, String link) => tester
    .widget<FadeTransition>(
      find.descendant(
        of: find.byKey(Key('camera-card-link-$link')),
        matching: find.byType(FadeTransition),
      ),
    )
    .opacity
    .value;

/// The lowest opacity the card's link icon is drawn at over the next
/// 400 ms while it shows [link]: below 1 while it pulses.
Future<double> _dimmestIcon(WidgetTester tester, String link) async {
  var dimmest = _iconOpacity(tester, link);
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 100));
    dimmest = math.min(dimmest, _iconOpacity(tester, link));
  }
  return dimmest;
}

/// Where the controls of the Cameras screen that stay through a connection
/// are, from the camera card's corner (the list may have scrolled): the
/// card's page buttons, power button and ⋯, and Connect of the other
/// camera when there is one.
Map<String, Rect> _controlRects(WidgetTester tester) {
  final card = tester.getTopLeft(find.byKey(const Key('camera-card')));
  return {
    for (final key in [
      'camera-card-library',
      'camera-card-shoot',
      'camera-card-looks',
      'camera-card-power',
      'camera-card-more',
      'camera-row-connect-1111111',
    ])
      if (find.byKey(Key(key)).evaluate().isNotEmpty)
        key: tester.getRect(find.byKey(Key(key))).shift(-card),
  };
}

Future<void> _openSheet(WidgetTester tester, String link) async {
  await _tap(tester, Key('camera-card-link-$link'));
  await pumpUntilFound(
    tester,
    find.byKey(const Key('camera-sheet')).hitTestable(),
  );
}

/// What the camera sheet's [link] row (`bluetooth` or `wifi`) says the
/// link is doing.
Finder _sheetState(String link, String state) => find.descendant(
  of: find.byKey(Key('camera-sheet-$link')),
  matching: find.text(state),
);

void main() {
  testWidgets('opens on Welcome before any camera is paired', (tester) async {
    tester.view
      ..physicalSize = const Size(1170, 2532)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final app = (await tester.runAsync(createTestApp))!;
    await app.pumpApp(tester);

    expect(find.byKey(const Key('cameras-welcome')), findsOneWidget);
    // Nothing is paired, so nothing scans.
    await pumpRounds(tester, 20);
    expect(app.ble.scans, 0);

    await _tap(tester, const Key('cameras-add'));
    await pumpUntilFound(tester, find.byType(PairingFlow));
    await _tap(tester, const Key('pairing-close'));
    await pumpUntil(tester, () => find.byType(PairingFlow).evaluate().isEmpty);
    expect(find.byKey(const Key('cameras-welcome')), findsOneWidget);

    await app.dispose();
  });

  testWidgets("Welcome shows GR Photo's photos one after another, each fading "
      'in over the one before, and taking its place at once where the '
      'phone asks for less motion', (tester) async {
    tester.view
      ..physicalSize = const Size(1170, 2532)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final app = (await tester.runAsync(createTestApp))!;
    await app.pumpApp(tester);

    final photos = find.byKey(const Key('cameras-welcome-photos'));
    List<String> shown() => [
      for (final image in tester.widgetList<Image>(
        find.descendant(of: photos, matching: find.byType(Image)),
      ))
        (image.image as AssetImage).assetName,
    ];
    double opacity() => tester
        .widget<FadeTransition>(
          find.descendant(of: photos, matching: find.byType(FadeTransition)),
        )
        .opacity
        .value;
    final assets = [for (final photo in samplePhotos) photo.asset];
    expect(assets.toSet(), hasLength(assets.length));
    const perPhoto = Duration(seconds: 6);
    const halfFade = Duration(milliseconds: 600);
    // The fade ends on the first frame after its time is up.
    const lastFrame = Duration(milliseconds: 16);
    final untilNext = perPhoto - halfFade * 2 - lastFrame;

    expect(shown(), [assets.first]);
    expect(opacity(), 1);
    // Every photo in turn, and round to the first again.
    for (var turn = 1; turn <= assets.length; turn++) {
      final from = assets[turn - 1];
      final to = assets[turn % assets.length];
      await tester.pump(turn == 1 ? perPhoto : untilNext);
      expect(shown(), [from, to], reason: 'turn $turn, fading in');
      expect(opacity(), 0);
      await tester.pump(halfFade);
      expect(shown(), [from, to]);
      expect(opacity(), closeTo(.5, .01));
      await tester.pump(halfFade);
      await tester.pump(lastFrame);
      expect(shown(), [to], reason: 'turn $turn, faded in');
      expect(opacity(), 1);
    }

    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pump();
    await tester.pump(untilNext);
    expect(shown(), [assets[1]]);
    expect(opacity(), 1);

    await app.dispose();
  });

  testWidgets('scans only while the app is visible', (tester) async {
    final app = await _start(tester, config: _unreachable);
    await pumpUntil(tester, () => app.ble.scanning == 1, reason: 'scanning');

    [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ].forEach(tester.binding.handleAppLifecycleStateChanged);
    await pumpUntil(tester, () => app.ble.scanning == 0, reason: 'stopped');

    [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ].forEach(tester.binding.handleAppLifecycleStateChanged);
    await pumpUntil(tester, () => app.ble.scanning == 1, reason: 'resumed');

    await app.dispose();
  });

  testWidgets('stops scanning while the home dock shows the saved looks', (
    tester,
  ) async {
    final app = await _start(tester, config: _unreachable);
    await pumpUntil(tester, () => app.ble.scanning == 1, reason: 'scanning');

    await _tap(tester, const Key('home-tab-looks'));
    await pumpUntil(tester, () => app.ble.scanning == 0, reason: 'stopped');

    await _tap(tester, const Key('home-tab-cameras'));
    await pumpUntil(tester, () => app.ble.scanning == 1, reason: 'resumed');

    await app.dispose();
  });

  group('a Bluetooth permission denied at first', () {
    Future<TestApp> denied(WidgetTester tester) async {
      final app = await _start(
        tester,
        withOther: true,
        bluetoothPermission: false,
      );
      await pumpRounds(tester, 20);
      expect(app.ble.scans, 0);
      expect(app.models.connection.status, ConnectionStatus.offline);
      return app;
    }

    /// The scan starts, and the camera nearby is linked by itself as on
    /// launch.
    Future<void> expectScanAndLink(WidgetTester tester, TestApp app) async {
      await pumpUntil(tester, () => app.ble.scanning == 1, reason: 'scan');
      await _untilStatus(tester, app, ConnectionStatus.bluetooth);
      expect(app.ble.connects, 1);
    }

    testWidgets('and granted in the system settings is used on return', (
      tester,
    ) async {
      final app = await denied(tester);

      [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ].forEach(tester.binding.handleAppLifecycleStateChanged);
      await pumpRounds(tester, 2);
      app.bluetoothPermission = true;
      [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ].forEach(tester.binding.handleAppLifecycleStateChanged);
      await expectScanAndLink(tester, app);

      await app.dispose();
    });

    testWidgets('and granted on another screen is used on return', (
      tester,
    ) async {
      final app = await denied(tester);

      await _tap(tester, const Key('camera-row-1111111'));
      final details = find.byKey(const Key('camera-details'));
      await pumpUntilFound(tester, details);
      app.bluetoothPermission = true;
      Navigator.of(tester.element(details)).pop();
      await expectScanAndLink(tester, app);

      await app.dispose();
    });
  });

  testWidgets('links the nearby camera over Bluetooth by itself; Wi-Fi '
      'only for the Library, and leaving it keeps Bluetooth', (tester) async {
    final app = await _start(
      tester,
      sessionOptions: _failFast,
      withOther: true,
    );

    // While it links, the chip says so and Cancel shows in a place of its
    // own; the buttons to the camera's pages stay.
    await pumpUntilFound(
      tester,
      find.byKey(const Key('camera-card-link-bluetoothConnecting')),
    );
    expect(find.text('Connecting…'), findsOneWidget);
    final cancel = tester.getCenter(
      find.byKey(const Key('camera-card-cancel')),
    );
    final whileLinking = _controlRects(tester);
    expect(whileLinking, hasLength(6));

    // Once linked, nothing has moved, and a tap that comes late for Cancel
    // lands on nothing.
    await pumpUntilFound(
      tester,
      find.byKey(const Key('camera-card-link-bluetooth')),
    );
    expect(find.byKey(const Key('camera-card-cancel')), findsNothing);
    expect(_controlRects(tester), whileLinking);
    await tester.tapAt(cancel);
    await tester.pump();
    expect(find.byKey(const Key('camera-sheet')), findsNothing);
    expect(app.models.connection.status, ConnectionStatus.bluetooth);
    await pumpRounds(tester, 30);
    expect(app.camera.wlanOn, isFalse);
    expect(find.byType(LibraryScreen), findsNothing);

    await _tap(tester, const Key('camera-card-library'));
    await pumpUntilFound(tester, find.byType(LibraryScreen));
    await pumpUntil(
      tester,
      () => app.models.connection.status == ConnectionStatus.connected,
      reason: 'Wi-Fi joined',
    );
    expect(app.ble.connects, 1);

    await _tap(tester, const Key('camera-pill'));
    await _tap(tester, const Key('camera-sheet-wifi-disconnect'));
    await pumpUntilFound(tester, find.byKey(_cameras));
    await pumpUntil(
      tester,
      () => find.byKey(const Key('camera-sheet')).evaluate().isEmpty,
      reason: 'sheet closed',
    );
    await pumpRounds(tester, 50);
    expect(app.models.connection.status, ConnectionStatus.bluetooth);
    expect(app.camera.wlanOn, isFalse);
    expect(app.ble.connects, 1);
    expect(find.byKey(const Key('camera-card-library')), findsOneWidget);

    await _tap(tester, const Key('camera-row-connect-1111111'));
    await pumpUntil(
      tester,
      () => app.models.cameras.current?.serial == '1111111',
      reason: 'Street current',
    );
    await _untilStatus(tester, app, ConnectionStatus.failed);
    expect(app.models.connection.failure?.kind, ConnectFailureKind.unreachable);
    expect(find.text("Can't reach Street"), findsOneWidget);
    // The GR IV moved to the other cameras.
    expect(app.models.cameras.cameras.map((c) => c.serial), [
      '1111111',
      '1234567',
    ]);

    await app.dispose();
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets('an unreachable camera says so on the chip, and its sheet '
        'shows the checks and Try again (text ×$scale)', (tester) async {
      // Layout overflows at large text fail the test.
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final app = await _start(
        tester,
        config: _unreachable,
        sessionOptions: _failFast,
      );

      // Not advertising, so not nearby and not connected by itself; the
      // power button links it.
      await pumpRounds(tester, 20);
      expect(app.ble.connects, 0);
      expect(find.byKey(const Key('camera-card-link-away')), findsOneWidget);
      // The crossed-out Bluetooth icon alone; the words are for screen
      // readers only.
      expect(find.byIcon(Icons.bluetooth_disabled_rounded), findsOneWidget);
      expect(find.byKey(const Key('camera-card-link-words')), findsNothing);
      expect(find.text('Not connected'), findsNothing);
      expect(
        find.byWidgetPredicate(
          (w) => w is Semantics && w.properties.label == 'Not connected',
        ),
        findsOneWidget,
      );
      final before = _controlRects(tester);
      await _tap(tester, const Key('camera-card-power'));
      await _untilStatus(tester, app, ConnectionStatus.failed);

      // The chip says what went wrong and the card stays as it was; the
      // checks are in the sheet the chip opens.
      await pumpUntilFound(
        tester,
        find.byKey(const Key('camera-card-link-failed')),
      );
      expect(find.text("Can't reach GR IV"), findsOneWidget);
      expect(find.byKey(const Key('connect-failed-unreachable')), findsNothing);
      expect(_controlRects(tester), before);
      await _openSheet(tester, 'failed');
      expect(
        find.byKey(const Key('connect-failed-unreachable')),
        findsOneWidget,
      );
      expect(find.text('Action Mode is On'), findsOneWidget);
      // What the session reported, as technical detail under the checks.
      final detail = app.models.connection.failure?.detail;
      expect(detail, isNotNull);
      expect(find.text('Error: $detail'), findsOneWidget);

      await _tap(tester, const Key('connect-retry'));
      expect(app.models.connection.status, ConnectionStatus.connecting);
      // The sheet stays and its Bluetooth row follows the attempt; the
      // chip's icon pulses for as long as it runs.
      await pumpUntilFound(
        tester,
        find.byKey(const Key('camera-sheet-bluetooth-cancel')),
      );
      expect(find.byKey(const Key('connect-failed-unreachable')), findsNothing);
      expect(await _dimmestIcon(tester, 'bluetoothConnecting'), lessThan(1));
      await _untilStatus(tester, app, ConnectionStatus.failed);

      await app.dispose();
    });
  }

  testWidgets("an unreachable GR III's checks name its own Bluetooth menu", (
    tester,
  ) async {
    final app = await _start(
      tester,
      config: const FakeCameraConfig(
        model: 'RICOH GR III',
        firmware: '2.20',
        bonded: true,
        unreachable: true,
      ),
      sessionOptions: _failFast,
    );
    await pumpRounds(tester, 20);
    await _tap(tester, const Key('camera-card-power'));
    await _untilStatus(tester, app, ConnectionStatus.failed);
    await pumpUntilFound(
      tester,
      find.byKey(const Key('camera-card-link-failed')),
    );
    await _openSheet(tester, 'failed');

    // A GR III's Action Mode has no On: it is On anytime, On when power
    // is on or Disable, under Bluetooth Setting.
    expect(find.text("Action Mode isn't Disable"), findsOneWidget);
    expect(find.text('MENU → E6 → Bluetooth Setting'), findsOneWidget);
    expect(find.text('Action Mode is On'), findsNothing);

    await app.dispose();
  });

  testWidgets('with less motion asked for, the linking icon is still', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final app = await _start(
      tester,
      config: _unreachable,
      sessionOptions: _failFast,
    );
    await pumpRounds(tester, 20);
    expect(find.byKey(const Key('camera-card-library')), findsOneWidget);

    await _tap(tester, const Key('camera-card-power'));
    expect(
      find.byKey(const Key('camera-card-link-bluetoothConnecting')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('camera-card-cancel')), findsOneWidget);
    expect(find.byKey(const Key('camera-card-library')), findsOneWidget);
    expect(await _dimmestIcon(tester, 'bluetoothConnecting'), 1);
    await _untilStatus(tester, app, ConnectionStatus.failed);

    await app.dispose();
  });

  testWidgets('a camera that dropped the pairing leads to Pair again', (
    tester,
  ) async {
    final app = await _start(tester, config: const FakeCameraConfig());
    await _untilStatus(tester, app, ConnectionStatus.failed);
    expect(
      app.models.connection.failure?.kind,
      ConnectFailureKind.needsPairing,
    );
    await pumpUntilFound(
      tester,
      find.byKey(const Key('camera-card-link-failed')),
    );
    expect(find.text('Pair GR IV again'), findsOneWidget);

    // Pairing takes the sheet's place.
    await _openSheet(tester, 'failed');
    await _tap(tester, const Key('connect-pair-again'));
    await pumpUntilFound(tester, find.byKey(const Key('pairing-find')));
    await _tap(tester, const Key('pairing-close'));
    await pumpUntil(tester, () => find.byType(PairingFlow).evaluate().isEmpty);
    expect(find.byKey(_cameras), findsOneWidget);
    expect(find.byKey(const Key('camera-sheet')), findsNothing);
    // Pairing is never retried by itself.
    expect(app.ble.connects, 1);

    await app.dispose();
  });

  testWidgets('Wi-Fi lost for good keeps the Library on Bluetooth, saying '
      'so', (tester) async {
    final app = await _start(
      tester,
      sessionOptions: const GrSessionOptions(
        livenessInterval: Duration(milliseconds: 100),
        livenessLossAfter: Duration(milliseconds: 400),
        maxWifiRecoveryAttempts: 0,
      ),
    );
    await pumpUntilFound(tester, find.byKey(const Key('camera-card-library')));
    await _tap(tester, const Key('camera-card-library'));
    await pumpUntilFound(tester, find.byType(LibraryScreen));
    await pumpUntil(
      tester,
      () => app.models.connection.status == ConnectionStatus.connected,
      reason: 'Wi-Fi joined',
    );

    app.camera.dropWifi(recoverable: false);
    await pumpUntilFound(
      tester,
      find.byKey(const Key('connect-failed-wifi')).hitTestable(),
    );
    expect(find.byType(LibraryScreen), findsOneWidget);
    expect(app.models.connection.status, ConnectionStatus.bluetooth);
    expect(find.text("Lost the camera's Wi-Fi"), findsOneWidget);

    await app.dispose();
  });

  testWidgets('a camera switched off with the Library open is left off; '
      'the Library says so, and its Turn on button turns it on and joins '
      'again', (tester) async {
    final app = await _start(tester);
    await pumpUntilFound(tester, find.byKey(const Key('camera-card-library')));
    await _tap(tester, const Key('camera-card-library'));
    await pumpUntilFound(tester, find.byType(LibraryScreen));
    await pumpUntil(
      tester,
      () => app.models.connection.status == ConnectionStatus.connected,
      reason: 'Wi-Fi joined',
    );

    app.camera.poweredOn = false;
    await pumpUntilFound(
      tester,
      find.byKey(const Key('connect-failed-cameraOff')).hitTestable(),
    );
    expect(find.byType(LibraryScreen), findsOneWidget);
    expect(find.text('GR IV is off'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Turn on'), findsOneWidget);
    expect(app.camera.poweredOn, isFalse);

    await _tap(tester, const Key('connect-retry'));
    await pumpUntil(
      tester,
      () => app.models.connection.status == ConnectionStatus.connected,
      reason: 'Wi-Fi joined again',
    );
    expect(app.camera.poweredOn, isTrue);
    expect(find.byKey(const Key('connect-failed-cameraOff')), findsNothing);

    await app.dispose();
  });

  testWidgets('back from the Library returns to Cameras with the '
      "camera's Wi-Fi still up", (tester) async {
    final app = await _start(tester);
    await pumpUntilFound(tester, find.byKey(const Key('camera-card-library')));
    await _tap(tester, const Key('camera-card-library'));
    await pumpUntilFound(tester, find.byType(LibraryScreen));
    await pumpUntil(
      tester,
      () => app.models.connection.status == ConnectionStatus.connected,
      reason: 'Wi-Fi joined',
    );

    await _tap(tester, const Key('camera-back'));
    await pumpUntil(
      tester,
      () => find.byType(LibraryScreen).evaluate().isEmpty,
    );
    await pumpUntilFound(tester, find.byKey(const Key('camera-card-library')));
    await pumpUntilFound(
      tester,
      find.byKey(const Key('camera-card-link-wifi')),
    );
    expect(_iconOpacity(tester, 'wifi'), 1);
    await pumpRounds(tester, 30);
    expect(app.models.connection.status, ConnectionStatus.connected);
    expect(await app.camera.wifi.currentSsid(), app.camera.config.ssid);
    expect(find.byKey(const Key('camera-card-link-failed')), findsNothing);

    await app.dispose();
  });

  testWidgets('Settings sits on the title row of Cameras', (tester) async {
    final app = await _start(tester);
    await pumpUntilFound(tester, find.byKey(const Key('camera-card-library')));
    final title = tester.getRect(
      find.descendant(
        of: find.byType(PageTitle),
        matching: find.text('Cameras'),
      ),
    );
    final button = tester.getRect(find.byKey(const Key('cameras-settings')));
    expect(button.center.dy, moreOrLessEquals(title.center.dy, epsilon: 1));
    expect(button.left, greaterThan(title.right));

    await app.dispose();
  });

  testWidgets('a camera says whether the scan sees it, and its details show '
      'its identity and pairing date, without a Connect of their own', (
    tester,
  ) async {
    final app = await _start(tester, config: _unreachable, withOther: true);
    // The GR IIIx in the list with its model; the card's chip without.
    await pumpUntilFound(tester, find.text('GR IIIx · looking…'));
    expect(find.byKey(const Key('camera-card-link-away')), findsOneWidget);

    await _tap(tester, const Key('camera-row-1111111'));
    await pumpUntilFound(tester, find.byKey(const Key('camera-details')));
    expect(find.text('GR IIIx · No. 1111111'), findsOneWidget);
    expect(find.text('Jan 1, 2026'), findsOneWidget);
    // Connecting is on the Cameras screen, which is still under the details.
    expect(
      find.descendant(
        of: find.byKey(const Key('camera-details')),
        matching: find.text('Connect'),
      ),
      findsNothing,
    );

    await app.dispose();
  });

  testWidgets('while connecting, the other cameras are locked and Add a '
      'camera is not', (tester) async {
    final app = await _start(
      tester,
      config: _unreachable,
      sessionOptions: const GrSessionOptions(scanTimeout: Duration(minutes: 1)),
      withOther: true,
    );
    final otherConnect = find
        .byKey(const Key('camera-row-connect-1111111'))
        .hitTestable();
    final add = find.byKey(const Key('cameras-add')).hitTestable();
    // The rows under the card start below the fold.
    await tester.ensureVisible(find.byKey(const Key('cameras-add')));
    await tester.pump();
    expect(otherConnect, findsOneWidget);
    expect(add, findsOneWidget);

    await _tap(tester, const Key('camera-card-power'));
    await _untilStatus(tester, app, ConnectionStatus.connecting);
    await tester.pump();
    expect(otherConnect, findsNothing);
    expect(add, findsOneWidget);

    await _tap(tester, const Key('cameras-add'));
    await pumpUntilFound(tester, find.byType(PairingFlow));
    expect(app.models.connection.status, ConnectionStatus.connecting);

    await app.dispose();
  });

  testWidgets('forgetting the camera while connecting ends the attempt', (
    tester,
  ) async {
    final app = await _start(
      tester,
      config: _unreachable,
      sessionOptions: const GrSessionOptions(scanTimeout: Duration(minutes: 1)),
    );
    await _tap(tester, const Key('camera-card-power'));
    await _untilStatus(tester, app, ConnectionStatus.connecting);

    await _tap(tester, const Key('camera-card-more'));
    // Below the fold: the details are taller than this screen.
    await tapWhenReady(
      tester,
      find.byKey(const Key('camera-forget'), skipOffstage: false),
    );
    await pumpUntilFound(tester, find.text('Forget GR IV?'));
    await _tap(tester, const Key('camera-forget-confirm'));

    await pumpUntilFound(tester, find.byKey(const Key('cameras-welcome')));
    expect(app.models.cameras.cameras, isEmpty);
    expect(app.models.connection.status, ConnectionStatus.offline);

    await app.dispose();
  });

  testWidgets('forgetting the only camera returns to Welcome and deletes its '
      'cached listing, images and download records', (tester) async {
    final app = await _start(tester);
    final serial = app.models.cameras.current!.serial;
    final folder = Directory('${app.models.services.cacheDir.path}/$serial');
    final downloads = app.models.downloads;
    await _tap(tester, const Key('camera-card-library'));
    await pumpUntilFound(tester, find.byType(LibraryScreen));
    final library = app.models.library.model;
    await pumpUntil(
      tester,
      () => library.shots?.isNotEmpty ?? false,
      reason: 'listing',
    );
    final shot = library.shots!.first;
    unawaited(downloads.enqueue(serial, [shot]));
    await pumpUntil(
      tester,
      () => downloads.isShotDownloaded(serial, shot),
      reason: 'downloaded',
    );
    await pumpUntil(
      tester,
      () =>
          File('${folder.path}/library.json').existsSync() &&
          folder.listSync(recursive: true).any((e) => e.path.endsWith('.jpg')),
      reason: 'listing and images cached',
    );

    await _tap(tester, const Key('camera-back'));
    await _tap(tester, const Key('camera-card-more'));
    // Below the fold: the details are taller than this screen.
    await tapWhenReady(
      tester,
      find.byKey(const Key('camera-forget'), skipOffstage: false),
    );
    await _tap(tester, const Key('camera-forget-confirm'));

    await pumpUntilFound(tester, find.byKey(const Key('cameras-welcome')));
    expect(find.byKey(const Key('cameras-add')), findsOneWidget);
    await pumpUntil(tester, () => !folder.existsSync(), reason: 'deleted');
    expect(downloads.isShotDownloaded(serial, shot), isFalse);
    expect(library.shots, isNull);

    await app.dispose();
  });

  testWidgets('the power button turns the camera off and on, keeping the '
      'link, and a camera turned on this way stays on; the chip names the '
      'change until the camera has settled, and never a lost link', (
    tester,
  ) async {
    final app = await _start(
      tester,
      // Both of a GR IV's drops at power-off: of the link it was turned
      // off over, and of the first link to it once it is off, which goes
      // before the session can use it.
      config: const FakeCameraConfig(
        bonded: true,
        firstOffLinkDrop: Duration(milliseconds: 300),
      ),
      sessionOptions: const GrSessionOptions(
        powerOffGuard: Duration(milliseconds: 300),
      ),
    );
    final connection = app.models.connection;
    await pumpUntilFound(
      tester,
      find.byKey(const Key('camera-card-link-bluetooth')),
    );
    expect(find.byKey(const Key('camera-card-power-on')), findsOneWidget);
    final labels = <LinkLabel>{};
    var linksDown = 0;
    var linked = connection.bleLinked;
    void record() {
      labels.add(LinkState.of(connection).label);
      if (linked && !connection.bleLinked) linksDown++;
      linked = connection.bleLinked;
    }

    connection.addListener(record);

    await _tap(tester, const Key('camera-card-power'));
    await pumpUntilFound(tester, find.text('Turning off…'));
    await pumpUntil(tester, () => !app.camera.poweredOn, reason: 'off');
    await pumpUntilFound(
      tester,
      find.byKey(const Key('camera-card-power-off')),
    );
    // The session links the camera again in its off state; the button is
    // busy until then.
    await pumpUntil(
      tester,
      () => connection.powerChange == null,
      reason: 'power off settled',
    );
    expect(linksDown, 1);
    expect(app.ble.connects, 3);
    expect(connection.bleLinked, isTrue);
    expect(connection.status, ConnectionStatus.bluetooth);
    expect(connection.cameraOff, isTrue);
    expect(app.camera.poweredOn, isFalse);
    await tester.pump();
    expect(find.text('Turning off…'), findsNothing);
    expect(labels, {LinkLabel.bluetooth, LinkLabel.turningOff});

    labels.clear();
    await _tap(tester, const Key('camera-card-power'));
    await pumpUntilFound(tester, find.text('Turning on…'));
    await pumpUntil(tester, () => app.camera.poweredOn, reason: 'on');
    await pumpUntilFound(tester, find.byKey(const Key('camera-card-power-on')));
    await pumpUntil(
      tester,
      () => connection.powerChange == null,
      reason: 'power on done',
    );
    expect(linksDown, 2);
    expect(connection.bleLinked, isTrue);
    expect(connection.cameraOff, isFalse);
    expect(labels, {LinkLabel.bluetooth, LinkLabel.turningOn});
    connection.removeListener(record);

    // Ending the session turns off only cameras the app woke for itself.
    await _disconnect(tester, connection);
    expect(app.camera.poweredOn, isTrue);

    await app.dispose();
  });

  testWidgets("the camera sheet's Bluetooth row names the power change "
      'while the camera has the link down for it', (tester) async {
    final app = await _start(
      tester,
      sessionOptions: const GrSessionOptions(
        powerOffGuard: Duration(milliseconds: 500),
      ),
    );
    final connection = app.models.connection;
    await _untilStatus(tester, app, ConnectionStatus.bluetooth);
    await _openSheet(tester, 'bluetooth');
    expect(_sheetState('bluetooth', 'Connected'), findsOneWidget);

    unawaited(connection.powerOff());
    await pumpUntilFound(tester, _sheetState('bluetooth', 'Turning off…'));
    expect(connection.bleLinked, isFalse);
    await pumpUntilFound(tester, _sheetState('bluetooth', 'Connected'));
    expect(connection.cameraOff, isTrue);

    unawaited(connection.powerOn());
    await pumpUntilFound(tester, _sheetState('bluetooth', 'Turning on…'));
    expect(connection.bleLinked, isFalse);
    await pumpUntilFound(tester, _sheetState('bluetooth', 'Connected'));
    expect(connection.cameraOff, isFalse);

    await app.dispose();
  });

  testWidgets("the camera sheet's Bluetooth row says a camera the session "
      'let go of is off, and turns it on instead of disconnecting it', (
    tester,
  ) async {
    final app = await _start(
      tester,
      config: const FakeCameraConfig(bonded: true, poweredOn: false),
    );
    final connection = app.models.connection;
    await pumpUntil(tester, () => connection.bleLinked, reason: 'linked');
    await _openSheet(tester, 'bluetooth');
    final disconnect = find.byKey(
      const Key('camera-sheet-bluetooth-disconnect'),
    );
    expect(disconnect, findsOneWidget);

    app.camera.dropBluetooth();
    await pumpUntil(tester, () => connection.parked, reason: 'let go of');
    await pumpUntilFound(tester, _sheetState('bluetooth', 'Camera off'));
    expect(disconnect, findsNothing);
    expect(_sheetState('bluetooth', 'Turn on'), findsOneWidget);

    await _tap(tester, const Key('camera-sheet-bluetooth-turnOn'));
    await pumpUntilFound(tester, _sheetState('bluetooth', 'Turning on…'));
    // The wake links the camera, which drops that link as it turns on.
    await pumpUntil(
      tester,
      () => connection.powerChange == null,
      reason: 'power on done',
    );
    await pumpUntilFound(tester, _sheetState('bluetooth', 'Connected'));
    expect(app.camera.poweredOn, isTrue);
    expect(connection.parked, isFalse);
    expect(disconnect, findsOneWidget);

    await app.dispose();
  });

  testWidgets("the camera sheet's Bluetooth row has no button once the link "
      "is lost for good under the camera's Wi-Fi, which its own row leaves", (
    tester,
  ) async {
    final app = await _start(
      tester,
      // Liveness takes longer than the test, so the Wi-Fi stays up, and
      // the reconnect ends with its attempts.
      sessionOptions: const GrSessionOptions(
        livenessInterval: Duration(seconds: 30),
        livenessLossAfter: Duration(seconds: 30),
        bleReconnectDelays: [Duration(milliseconds: 50)],
        maxBleReconnectAttempts: 2,
        bleConnectTimeout: Duration(seconds: 1),
      ),
    );
    final connection = app.models.connection;
    await _tap(tester, const Key('camera-card-library'));
    await _untilStatus(tester, app, ConnectionStatus.connected);

    app.camera
      ..adapterState = BleAdapterState.poweredOff
      ..dropBluetooth();
    await pumpUntil(
      tester,
      () => !connection.bleLinked && !connection.bleLinking,
      reason: 'the reconnect gave up',
    );
    expect(connection.status, ConnectionStatus.connected);

    await _tap(tester, const Key('camera-pill'));
    await pumpUntilFound(tester, _sheetState('bluetooth', 'Not connected'));
    expect(
      find.descendant(
        of: find.byKey(const Key('camera-sheet-bluetooth')),
        matching: find.byType(OutlinedButton),
      ),
      findsNothing,
    );
    expect(_sheetState('wifi', 'Connected'), findsOneWidget);
    expect(
      find.byKey(const Key('camera-sheet-wifi-disconnect')),
      findsOneWidget,
    );

    await app.dispose();
  });

  testWidgets('a screen reader can press the power button, which is disabled '
      'while it works', (tester) async {
    final semantics = tester.ensureSemantics();
    final app = await _start(tester);
    await pumpUntilFound(
      tester,
      find.byKey(const Key('camera-card-link-bluetooth')),
    );
    final button = find.byKey(const Key('camera-card-power'));
    expect(
      tester.getSemantics(button),
      isSemantics(
        label: 'Turn GR IV off',
        isButton: true,
        hasEnabledState: true,
        isEnabled: true,
        hasToggledState: true,
        isToggled: true,
        hasTapAction: true,
      ),
    );

    tester.semantics.tap(find.semantics.byLabel('Turn GR IV off'));
    await tester.pump();
    expect(
      tester.getSemantics(button),
      isSemantics(
        label: 'Turn GR IV off',
        hasEnabledState: true,
        isEnabled: false,
        hasTapAction: false,
      ),
    );
    await pumpUntil(tester, () => !app.camera.poweredOn, reason: 'off');

    await app.dispose();
    semantics.dispose();
  });

  testWidgets('the power button links an unlinked camera that is off and '
      'turns it on', (tester) async {
    final app = await _start(
      tester,
      config: const FakeCameraConfig(bonded: true, poweredOn: false),
    );
    final connection = app.models.connection;
    await _untilStatus(tester, app, ConnectionStatus.bluetooth);
    await _disconnect(tester, connection);
    // The scan sees it nearby and switched off.
    await pumpUntilFound(
      tester,
      find.byKey(const Key('camera-card-link-nearby')),
    );
    expect(find.byKey(const Key('camera-card-power-off')), findsOneWidget);

    await _tap(tester, const Key('camera-card-power'));
    await pumpUntil(tester, () => app.camera.poweredOn, reason: 'on');
    await pumpUntil(
      tester,
      () => connection.powerChange == null,
      reason: 'power on done',
    );
    expect(connection.status, ConnectionStatus.bluetooth);
    expect(find.byKey(const Key('camera-card-power-on')), findsOneWidget);

    await app.dispose();
  });

  testWidgets('while the Wi-Fi is joined the card shows the Wi-Fi alone, '
      'pulsing, also when the wake drops the Bluetooth link under it', (
    tester,
  ) async {
    final app = await _start(
      tester,
      config: const FakeCameraConfig(bonded: true, poweredOn: false),
    );
    final connection = app.models.connection;
    await pumpUntilFound(
      tester,
      find.byKey(const Key('camera-card-link-bluetooth')),
    );

    // With the camera's pages closed, as for work that goes on without
    // them.
    unawaited(connection.joinWifi());
    final joining = find.byKey(const Key('camera-card-link-wifiConnecting'));
    await pumpUntilFound(tester, joining);
    await pumpUntil(
      tester,
      () => connection.cameraSession?.bleLinked == false,
      reason: 'the wake dropped the link',
    );
    expect(connection.status, ConnectionStatus.connecting);
    expect(joining, findsOneWidget);
    expect(await _dimmestIcon(tester, 'wifiConnecting'), lessThan(1));

    await pumpUntilFound(
      tester,
      find.byKey(const Key('camera-card-link-wifi')),
    );
    expect(_iconOpacity(tester, 'wifi'), 1);

    await app.dispose();
  });

  testWidgets('a camera gone while only Bluetooth links it shows as '
      'reconnecting on its pages, then the app returns to Cameras and says '
      'it was lost', (tester) async {
    final app = await _start(tester, sessionOptions: _goneSoon);
    final connection = app.models.connection;
    await _tap(tester, const Key('camera-card-shoot'));
    await pumpUntilFound(tester, find.byType(ShootScreen));
    await pumpUntil(tester, () => connection.bleLinked, reason: 'linked');

    // Gone without saying it turned off: one that says so is waited for.
    app.camera
      ..dropBluetooth()
      ..powerOffFully();
    await pumpUntilFound(
      tester,
      find.descendant(
        of: find.byType(CameraPill),
        matching: find.text('Reconnecting…'),
      ),
    );

    await _untilStatus(tester, app, ConnectionStatus.failed);
    await pumpUntil(
      tester,
      () => find.byType(ShootScreen).evaluate().isEmpty,
      reason: "the camera's pages closed",
    );
    await pumpUntilFound(
      tester,
      find.byKey(const Key('camera-card-link-failed')).hitTestable(),
    );
    expect(find.text("Can't reach GR IV"), findsOneWidget);
    expect(connection.failure?.loss, ConnectLoss.bluetooth);

    await app.dispose();
  });

  testWidgets("disconnecting Bluetooth from the camera's pages returns to "
      'Cameras', (tester) async {
    final app = await _start(tester);
    await _tap(tester, const Key('camera-card-shoot'));
    await pumpUntilFound(tester, find.byType(ShootScreen));
    await _untilStatus(tester, app, ConnectionStatus.bluetooth);

    await _tap(tester, const Key('camera-pill'));
    await _tap(tester, const Key('camera-sheet-bluetooth-disconnect'));
    expect(app.models.connection.status, ConnectionStatus.offline);
    await pumpUntil(
      tester,
      () =>
          find.byType(ShootScreen).evaluate().isEmpty &&
          find.byKey(const Key('camera-sheet')).evaluate().isEmpty,
      reason: "the sheet and the camera's pages closed",
    );
    expect(find.byKey(_cameras).hitTestable(), findsOneWidget);

    await app.dispose();
  });

  testWidgets("the camera sheet disconnects the camera's Bluetooth, which "
      'stays off until asked for, and connects it again', (tester) async {
    final app = await _start(tester);
    final connection = app.models.connection;
    await _openSheet(tester, 'bluetooth');
    expect(_sheetState('bluetooth', 'Connected'), findsOneWidget);
    expect(_sheetState('wifi', 'Not connected'), findsOneWidget);

    await _tap(tester, const Key('camera-sheet-bluetooth-disconnect'));
    expect(connection.status, ConnectionStatus.offline);
    await pumpUntilFound(tester, _sheetState('bluetooth', 'Not connected'));
    await _disconnect(tester, connection);

    // Back on the Cameras screen, which sees the camera nearby again.
    await tester.tapAt(const Offset(195, 60));
    await pumpUntilFound(
      tester,
      find.byKey(const Key('camera-card-link-nearby')).hitTestable(),
    );
    await pumpRounds(tester, 30);
    expect(connection.status, ConnectionStatus.offline);
    expect(app.ble.connects, 1);

    await _openSheet(tester, 'nearby');
    await _tap(tester, const Key('camera-sheet-bluetooth-connect'));
    await _untilStatus(tester, app, ConnectionStatus.bluetooth);
    await pumpUntilFound(tester, _sheetState('bluetooth', 'Connected'));
    expect(app.ble.connects, 2);

    await app.dispose();
  });

  testWidgets("the camera sheet joins the camera's Wi-Fi ahead of the "
      'Library, and disconnecting Bluetooth leaves the Wi-Fi with it', (
    tester,
  ) async {
    final app = await _start(tester);
    final connection = app.models.connection;
    await _openSheet(tester, 'bluetooth');

    await _tap(tester, const Key('camera-sheet-wifi-connect'));
    await pumpUntilFound(
      tester,
      find.byKey(const Key('camera-sheet-wifi-cancel')),
    );
    await _untilStatus(tester, app, ConnectionStatus.connected);
    await pumpUntilFound(tester, _sheetState('wifi', 'Connected'));
    expect(find.byType(LibraryScreen), findsNothing);
    expect(
      tester.widget<Text>(find.byKey(const Key('camera-sheet-battery'))).data,
      '82%',
    );
    expect(await app.camera.wifi.currentSsid(), app.camera.config.ssid);

    await _tap(tester, const Key('camera-sheet-bluetooth-disconnect'));
    expect(connection.status, ConnectionStatus.offline);
    await pumpUntilFound(tester, _sheetState('wifi', 'Not connected'));
    await _disconnect(tester, connection);
    expect(await app.camera.wifi.currentSsid(), isNull);
    expect(find.byKey(const Key('camera-sheet-connected')), findsNothing);

    await app.dispose();
  });

  testWidgets('with Connect when nearby off, the nearby camera is connected '
      'only when asked for', (tester) async {
    final app = await _start(tester, connectWhenNearby: false);
    await pumpUntilFound(
      tester,
      find.byKey(const Key('camera-card-link-nearby')),
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('camera-card-link-nearby')),
        matching: find.text('Nearby'),
      ),
      findsOneWidget,
    );
    expect(find.text('Not connected'), findsNothing);
    await pumpRounds(tester, 30);
    expect(app.ble.connects, 0);
    expect(app.models.connection.status, ConnectionStatus.offline);

    await _tap(tester, const Key('camera-card-shoot'));
    await pumpUntilFound(tester, find.byType(ShootScreen));
    await _untilStatus(tester, app, ConnectionStatus.bluetooth);

    await app.dispose();
  });

  testWidgets('renaming the camera from its details updates the card', (
    tester,
  ) async {
    final app = await _start(tester);
    await _tap(tester, const Key('camera-card-more'));
    await _tap(tester, const Key('camera-details-rename'));
    await pumpUntilFound(tester, find.byKey(const Key('camera-rename-field')));
    // A name of nothing but spaces cannot be saved.
    await tester.enterText(find.byKey(const Key('camera-rename-field')), '  ');
    await tester.pump();
    expect(
      tester
          .widget<GrDialogAction>(find.byKey(const Key('camera-rename-save')))
          .onPressed,
      isNull,
    );
    await tester.enterText(
      find.byKey(const Key('camera-rename-field')),
      '  Street GR  ',
    );
    await tester.pump();
    await _tap(tester, const Key('camera-rename-save'));
    await pumpUntil(
      tester,
      () => app.models.cameras.current?.name == 'Street GR',
      reason: 'renamed',
    );
    // The details are a little taller than this screen, and reaching the
    // Name row scrolled the back button out of it.
    await tapWhenReady(
      tester,
      find.byKey(const Key('camera-details-back'), skipOffstage: false),
    );
    await pumpUntilFound(tester, find.text('Street GR').hitTestable());

    await app.dispose();
  });

  testWidgets('a camera gone while the home dock shows the saved looks '
      'leaves them in front', (tester) async {
    final app = await _start(tester, sessionOptions: _goneSoon);
    await pumpUntilFound(
      tester,
      find.byKey(const Key('camera-card-link-bluetooth')),
    );
    await _tap(tester, const Key('home-tab-looks'));

    // Gone without saying it turned off: one that says so is waited for.
    app.camera
      ..dropBluetooth()
      ..powerOffFully();
    await _untilStatus(tester, app, ConnectionStatus.failed);
    await pumpRounds(tester, 20);
    expect(find.byType(LooksScreen).hitTestable(), findsOneWidget);

    await app.dispose();
  });
}
