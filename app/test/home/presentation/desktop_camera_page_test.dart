import 'package:flutter_test/flutter_test.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:gr_fake_camera/gr_fake_camera.dart';
import 'package:grphoto/src/cameras/domain/saved_camera.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';
import 'package:grphoto/src/shared/widgets/desktop_card.dart';
import 'package:grphoto/src/shared/widgets/desktop_switch.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/test_app.dart';

const _serial = '1234567';
const _second = '7654321';

/// The page of the camera [_serial], or of [show], with nothing connecting
/// by itself.
Future<TestApp> _open(
  WidgetTester tester, {
  FakeCameraConfig config = const FakeCameraConfig(bonded: true),
  Size size = const Size(1280, 800),
  String show = _serial,
}) async {
  final app = (await tester.runAsync(() async {
    final app = await createTestApp(
      config: config,
      saveCamera: true,
      // Gives up on a camera out of reach in seconds.
      sessionOptions: const GrSessionOptions(
        scanTimeout: Duration(seconds: 2),
        bleReconnectDelays: [Duration(milliseconds: 50)],
        bleLostAfter: Duration(seconds: 2),
        maxBleReconnectAttempts: 2,
      ),
    );
    app.models.settings.connectWhenNearby = false;
    if (show == _second) {
      await app.models.cameras.add(
        SavedCamera(
          paired: const GrPairedCamera(
            deviceId: '00:00:5E:00:53:B9',
            serialNumber: _second,
            modelName: 'RICOH GR IIIx',
            firmwareRevision: '1.20',
            bluetoothDeviceName: 'GR_H0053B9',
          ),
          name: 'Second',
          pairedAt: DateTime(2026, 11, 8),
        ),
      );
      await app.models.cameras.select(_serial);
    }
    return app;
  }))!;
  await app.models.desktopNavigation.showCamera(show);
  await app.pumpDesktop(tester, size: size);
  return app;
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

String? _state(WidgetTester tester, String link) =>
    tester.widget<DesktopRow>(find.byKey(Key('camera-$link'))).subtitle;

final Finder _battery = find.byKey(const Key('camera-battery'));

void main() {
  testWidgets('each link connects and disconnects by itself, and what the '
      'camera says of itself goes when nothing links it', (tester) async {
    final app = await _open(tester);
    await pumpUntil(
      tester,
      () => _state(tester, 'bluetooth') == 'Nearby · on',
      reason: 'the camera seen',
    );
    expect(app.ble.connects, 0);
    expect(_battery, findsNothing);
    expect(find.byKey(const Key('camera-network')), findsNothing);

    await _click(tester, 'camera-wifi-connect');
    await _until(tester, app, ConnectionStatus.connected);
    expect(_state(tester, 'bluetooth'), 'Connected');
    expect(_state(tester, 'wifi'), 'Connected');
    expect(find.text('82%'), findsOneWidget);
    expect(find.text('1,234 shots left'), findsOneWidget);

    await _click(tester, 'camera-wifi-disconnect');
    await _until(tester, app, ConnectionStatus.bluetooth);
    expect(_state(tester, 'wifi'), 'Not connected');
    expect(_battery, findsOneWidget);

    await _click(tester, 'camera-bluetooth-disconnect');
    await _until(tester, app, ConnectionStatus.offline);
    await tester.pump();
    expect(find.byKey(const Key('camera-wifi-connect')), findsOneWidget);
    expect(_battery, findsNothing);
    expect(find.textContaining('shots left'), findsNothing);
    await app.dispose();
  }, variant: onMac);

  testWidgets('old readings go while a lost camera is linked again', (
    tester,
  ) async {
    final app = await _open(tester);
    await _click(tester, 'camera-bluetooth-connect');
    await pumpUntilFound(tester, _battery);

    app.camera.inRange = false;
    await pumpUntil(
      tester,
      () => _state(tester, 'bluetooth') == 'Reconnecting…',
      reason: 'the link lost',
    );
    expect(_battery, findsNothing);
    await app.dispose();
  }, variant: onMac);

  for (final size in const [Size(1280, 800), Size(960, 640)]) {
    testWidgets('a camera that does not answer says why in place, at '
        '${size.width.toInt()} wide', (tester) async {
      final app = await _open(tester, size: size);
      app.camera.inRange = false;
      // Without scrolling to it, as a user sees it.
      await tester.tap(find.byKey(const Key('camera-bluetooth-connect')));
      await pumpUntil(
        tester,
        () => _state(tester, 'bluetooth') == 'Connecting…',
        reason: 'connecting',
      );
      expect(find.byKey(const Key('camera-bluetooth-cancel')), findsOneWidget);
      await _until(tester, app, ConnectionStatus.failed);
      // Past its way into view.
      await pumpRounds(tester, 20);
      final retry = find.byKey(const Key('connect-retry'));
      expect(retry.hitTestable(), findsOneWidget);
      expect(find.text('Camera forgot this Mac?'), findsOneWidget);

      app.camera.inRange = true;
      await tapWhenReady(tester, retry);
      await _until(tester, app, ConnectionStatus.bluetooth);
      await pumpRounds(tester, 3);
      expect(retry, findsNothing);
      await app.dispose();
    }, variant: onMac);
  }

  testWidgets('the power button turns the camera on and off', (tester) async {
    final app = await _open(
      tester,
      config: const FakeCameraConfig(bonded: true, poweredOn: false),
    );
    await tapWhenReady(tester, find.bySemanticsLabel('Turn GR IV on'));
    await pumpUntil(tester, () => app.camera.poweredOn, reason: 'camera on');
    await pumpUntil(
      tester,
      () => app.models.connection.powerChange == null,
      reason: 'done turning on',
    );
    await tapWhenReady(tester, find.bySemanticsLabel('Turn GR IV off'));
    await pumpUntil(tester, () => !app.camera.poweredOn, reason: 'camera off');
    await app.dispose();
  }, variant: onMac);

  testWidgets('another camera than the current one shows nothing of that '
      'one, and becomes the current one only when it is connected', (
    tester,
  ) async {
    final app = await _open(tester, show: _second);
    app.models.connection.connect().ignore();
    await _until(tester, app, ConnectionStatus.bluetooth);
    await pumpRounds(tester, 5);
    expect(find.byKey(const Key('camera-identity')), findsOneWidget);
    expect(_battery, findsNothing);
    expect(find.byKey(const Key('camera-bluetooth-disconnect')), findsNothing);
    expect(app.models.cameras.current!.serial, _serial);

    await _click(tester, 'camera-bluetooth-connect');
    await pumpUntil(
      tester,
      () => app.models.connection.camera?.serial == _second,
      reason: 'the other camera made the current one',
    );
    await _until(tester, app, ConnectionStatus.failed);
    expect(app.ble.connected.last, '00:00:5E:00:53:B9');
    await app.dispose();
  }, variant: onMac);

  testWidgets('the password of the camera’s Wi-Fi shows when asked for', (
    tester,
  ) async {
    final app = await _open(tester);
    await _click(tester, 'camera-wifi-connect');
    await _until(tester, app, ConnectionStatus.connected);
    await pumpRounds(tester, 3);
    final password = app.models.connection.passphrase!;
    expect(find.text(app.camera.config.ssid), findsOneWidget);
    expect(find.text(password), findsNothing);
    await _click(tester, 'camera-network-show');
    expect(find.text(password), findsOneWidget);
    await _click(tester, 'camera-network-show');
    expect(find.text(password), findsNothing);
    await app.dispose();
  }, variant: onMac);

  testWidgets('rename, clock and forget act on the camera; forget asks', (
    tester,
  ) async {
    final app = await _open(tester);
    await _click(tester, 'camera-rename');
    await pumpUntilFound(tester, find.byType(TextField));
    await tester.enterText(find.byType(TextField), 'Street');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await pumpUntil(
      tester,
      () => app.models.cameras.current!.name == 'Street',
      reason: 'the new name',
    );

    await tapWhenReady(
      tester,
      find.descendant(
        of: find.byKey(const Key('camera-clock')),
        matching: find.byType(DesktopSwitch),
      ),
    );
    await pumpUntil(
      tester,
      () => !app.models.cameras.current!.syncClock,
      reason: 'the clock left alone',
    );

    await _click(tester, 'camera-forget');
    expect(app.models.cameras.cameras, isNotEmpty);
    await _click(tester, 'camera-forget-confirm');
    await pumpUntilFound(tester, find.byKey(const Key('cameras-add')));
    expect(app.models.cameras.cameras, isEmpty);
    await app.dispose();
  }, variant: onMac);
}
