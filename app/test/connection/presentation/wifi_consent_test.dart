import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:gr_fake_camera/gr_fake_camera.dart';
import 'package:grphoto/src/connection/domain/connect_failure.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';
import 'package:grphoto/src/library/presentation/library_screen.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/test_app.dart';

const _cameras = Key('cameras');
const _dialog = Key('wifi-consent');

/// The whole app with a paired camera nearby: the Cameras screen links it
/// over Bluetooth, and opening the Library asks before the first join of
/// its Wi-Fi.
Future<TestApp> _asked(WidgetTester tester) async {
  tester.view
    ..physicalSize = const Size(1170, 2532)
    ..devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final app = (await tester.runAsync(
    () => createTestApp(
      config: const FakeCameraConfig(bonded: true),
      saveCamera: true,
      askBeforeWifiJoin: true,
    ),
  ))!;
  await app.pumpApp(tester);
  await tapWhenReady(tester, find.byKey(const Key('camera-card-library')));
  await pumpUntilFound(tester, find.byKey(_dialog));
  return app;
}

Future<void> _answer(WidgetTester tester, Key button) async {
  await tester.tap(find.byKey(button));
  // Frame by frame, as on a device: the question rebuilds while it
  // animates out.
  for (var i = 0; i < 30; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
  await pumpUntil(
    tester,
    () => find.byKey(_dialog).evaluate().isEmpty,
    reason: 'the question to close',
  );
  await _pastAnimations(tester);
}

/// Lets route transitions finish; the connecting spinner never settles.
Future<void> _pastAnimations(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  testWidgets('Continue joins and hands over to the Library', (tester) async {
    final app = await _asked(tester);
    await _answer(tester, const Key('wifi-consent-join'));

    expect(find.byType(LibraryScreen), findsOneWidget);
    await pumpUntil(
      tester,
      () => app.models.connection.status == ConnectionStatus.connected,
      reason: 'joined',
    );
    expect(app.models.cameras.current?.wifiApproved, isTrue);
    await app.dispose();
  });

  testWidgets('Not now leaves the Library showing the decline', (tester) async {
    final app = await _asked(tester);
    await _answer(tester, const Key('wifi-consent-later'));

    await pumpUntil(
      tester,
      () => app.models.connection.failure != null,
      reason: 'declined',
    );
    expect(app.models.connection.status, ConnectionStatus.bluetooth);
    expect(
      app.models.connection.failure?.kind,
      ConnectFailureKind.wifiDeclined,
    );
    await pumpUntilFound(
      tester,
      find.byKey(const Key('connect-failed-wifiDeclined')).hitTestable(),
    );
    expect(find.byType(LibraryScreen), findsOneWidget);
    await app.dispose();
  });

  testWidgets('Join Wi-Fi after Not now asks again', (tester) async {
    final app = await _asked(tester);
    await _answer(tester, const Key('wifi-consent-later'));
    await tapWhenReady(tester, find.byKey(const Key('connect-retry')));
    await pumpUntilFound(tester, find.byKey(_dialog));
    await _answer(tester, const Key('wifi-consent-join'));

    await pumpUntil(
      tester,
      () => app.models.connection.status == ConnectionStatus.connected,
      reason: 'joined',
    );
    await app.dispose();
  });

  testWidgets('a cancelled attempt withdraws the question', (tester) async {
    final app = await _asked(tester);
    // The session's close writes to the camera, which answers in the
    // test's fake time, so it is pumped rather than awaited.
    unawaited(app.models.connection.disconnect());
    await pumpUntil(
      tester,
      () => find.byKey(_dialog).evaluate().isEmpty,
      reason: 'the question to close',
    );
    await _pastAnimations(tester);

    expect(find.byKey(_cameras), findsOneWidget);
    expect(app.models.connection.status, ConnectionStatus.offline);
    await app.dispose();
  });
}
