import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:gr_fake_camera/gr_fake_camera.dart';
import 'package:grphoto/src/cameras/presentation/camera_drawing.dart';
import 'package:grphoto/src/connection/domain/camera_tab.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';
import 'package:grphoto/src/connection/domain/link_state.dart';
import 'package:grphoto/src/connection/presentation/camera_pill.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/test_app.dart';

const _pill = Key('camera-pill');
const _bonded = FakeCameraConfig(bonded: true);

/// A phone-sized screen with the pill at the top, without the Library.
Future<TestApp> _start(
  WidgetTester tester, {
  FakeCameraConfig config = _bonded,
  GrSessionOptions sessionOptions = const GrSessionOptions(),
}) async {
  tester.view
    ..physicalSize = const Size(1170, 2532)
    ..devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final app = (await tester.runAsync(
    () => createTestApp(
      config: config,
      saveCamera: true,
      sessionOptions: sessionOptions,
    ),
  ))!;
  await app.pumpWithin(
    tester,
    const Scaffold(
      body: SafeArea(
        child: Align(alignment: Alignment.topLeft, child: CameraPill()),
      ),
    ),
  );
  return app;
}

Future<void> _connect(WidgetTester tester, TestApp app) async {
  unawaited(app.models.connection.openCamera(CameraTab.library));
  await pumpUntil(
    tester,
    () => app.models.connection.status == ConnectionStatus.connected,
    reason: 'connected',
  );
}

Future<void> _openSheet(WidgetTester tester) async {
  await tapWhenReady(tester, find.byKey(_pill));
  await pumpUntilFound(tester, find.byKey(const Key('camera-sheet')));
}

Future<void> _tap(WidgetTester tester, Key key) =>
    tapWhenReady(tester, find.byKey(key));

void main() {
  testWidgets('the pill shows the Bluetooth link, then joining Wi-Fi and '
      'the battery', (tester) async {
    final app = await _start(
      tester,
      config: const FakeCameraConfig(bonded: true, poweredOn: false),
    );
    final connection = app.models.connection;
    expect(find.text('GR IV'), findsOneWidget);
    expect(find.text('Offline'), findsOneWidget);

    final seen = <LinkLabel>[];
    void record() {
      final label = LinkState.of(connection).label;
      if (seen.isEmpty || seen.last != label) seen.add(label);
    }

    connection.addListener(record);
    unawaited(connection.connect());
    await tester.pump();
    expect(find.text('Connecting…'), findsOneWidget);
    await pumpUntilFound(tester, find.text('Bluetooth'));

    unawaited(connection.openCamera(CameraTab.library));
    await pumpUntilFound(tester, find.byKey(const Key('camera-pill-battery')));
    expect(find.text('Wi-Fi'), findsOneWidget);
    expect(find.text('82%'), findsOneWidget);
    expect(seen, [
      LinkLabel.connecting,
      LinkLabel.bluetooth,
      LinkLabel.connectingWifi,
      LinkLabel.wifi,
    ]);
    connection.removeListener(record);

    await app.dispose();
  });

  testWidgets('the connected sheet shows the camera; disconnecting Wi-Fi '
      'keeps Bluetooth', (tester) async {
    final app = await _start(tester);
    await _connect(tester, app);
    await _openSheet(tester);

    expect(
      tester.widget<Text>(find.byKey(const Key('camera-sheet-battery'))).data,
      '82%',
    );
    // The camera has a card and internal memory: both show, SD first.
    final sd = find.byKey(const Key('camera-sheet-storage-sd1'));
    final internal = find.byKey(const Key('camera-sheet-storage-in'));
    expect(sd, findsOneWidget);
    expect(internal, findsOneWidget);
    expect(tester.getTopLeft(sd).dy, lessThan(tester.getTopLeft(internal).dy));
    // Two storages and the caption make the storage tile's content taller
    // than the battery's; the tiles are one height all the same.
    final batteryTile = tester.getRect(
      find.byKey(const Key('camera-sheet-battery-tile')),
    );
    final storageTile = tester.getRect(
      find.byKey(const Key('camera-sheet-storage-tile')),
    );
    expect(batteryTile.top, storageTile.top);
    expect(batteryTile.height, storageTile.height);
    expect(find.text('No. 1234567 · fw 1.20'), findsOneWidget);
    expect(
      tester
          .widget<CameraDrawing>(find.byKey(const Key('camera-sheet-drawing')))
          .body
          .model,
      GrModel.gr4,
    );

    await _tap(tester, const Key('camera-sheet-wifi-disconnect'));
    await pumpUntil(
      tester,
      () => app.models.connection.status == ConnectionStatus.bluetooth,
      reason: 'back on Bluetooth',
    );

    await app.dispose();
  });

  testWidgets('the pill and the sheet both show a lost Wi-Fi link being '
      'got back', (tester) async {
    final app = await _start(tester);
    await _connect(tester, app);
    await _openSheet(tester);

    app.camera.dropWifi(recoverable: false);
    await pumpUntilFound(
      tester,
      find.descendant(
        of: find.byKey(const Key('camera-sheet-wifi')),
        matching: find.text('Reconnecting…'),
      ),
    );
    expect(
      find.descendant(
        of: find.byType(CameraPill),
        matching: find.text('Reconnecting…'),
      ),
      findsOneWidget,
    );

    await app.dispose();
  });

  testWidgets('a firmware update shows in the sheet after the next link', (
    tester,
  ) async {
    final app = await _start(tester);
    final serial = app.models.cameras.current!.serial;
    await tester.runAsync(
      () => app.models.cameras.recordFirmware(serial, '1.10'),
    );
    await _openSheet(tester);
    expect(find.text('No. 1234567 · fw 1.10'), findsOneWidget);

    unawaited(app.models.connection.connect());
    await pumpUntilFound(tester, find.text('No. 1234567 · fw 1.20'));
    expect(app.models.cameras.current!.firmware, '1.20');

    await app.dispose();
  });

  testWidgets('the connected sheet fits a phone at large text sizes', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final app = await _start(tester);
    await _connect(tester, app);
    await _openSheet(tester);
    await pumpUntilFound(
      tester,
      find.byKey(const Key('camera-sheet-storage-in')).hitTestable(),
    );
    // Layout overflows are reported as test failures; check the lines are
    // drawn inside their tile as well.
    final tile = tester.getRect(find.byKey(const Key('camera-sheet-storage')));
    for (final id in ['sd1', 'in']) {
      final line = tester.getRect(find.byKey(Key('camera-sheet-storage-$id')));
      expect(line.right, lessThanOrEqualTo(tile.right + .5));
    }

    await app.dispose();
  });
}
