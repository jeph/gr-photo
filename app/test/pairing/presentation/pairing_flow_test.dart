import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:gr_fake_camera/gr_fake_camera.dart';
import 'package:gr_protocol/gr_protocol.dart'
    show
        BleAdvertisement,
        BleConnection,
        BleScanRate,
        BleTransport,
        grRicohCompanyId;
import 'package:grphoto/src/cameras/domain/saved_camera.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';
import 'package:grphoto/src/library/presentation/library_screen.dart';
import 'package:grphoto/src/pairing/presentation/pairing_flow.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/test_app.dart';

const _add = Key('pair-add-1234567');
const _find = Key('pairing-find');
const _instructions = Key('pairing-instructions');
const _progress = Key('pairing-progress');
const _failure = Key('pairing-failure');
const _done = Key('pairing-done');
const _close = Key('pairing-close');

/// The Material button inside the nearby row's Add button.
Finder get _addButton =>
    find.descendant(of: find.byKey(_add), matching: find.byType(FilledButton));

/// [finder] inside the pairing flow, not the Cameras screen under it.
Finder _inFlow(Finder finder) =>
    find.descendant(of: find.byType(PairingFlow), matching: finder);

Finder get _flowScrollable => _inFlow(find.byType(Scrollable)).first;

/// A phone-sized screen, so the pages lay out as on a device. With
/// [saveCamera], the camera is already paired (see `createTestApp`).
Future<TestApp> _create(
  WidgetTester tester, [
  FakeCameraConfig config = const FakeCameraConfig(),
  BleTransport Function(BleTransport camera)? transport,
  bool saveCamera = false,
]) async {
  tester.view
    ..physicalSize = const Size(1170, 2532)
    ..devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  return (await tester.runAsync(
    () => createTestApp(
      config: config,
      transport: transport,
      saveCamera: saveCamera,
    ),
  ))!;
}

/// Two cameras in range whose adverts carry the model but no serial (a
/// truncated Ricoh payload), so only the device id tells them apart.
final class _TwoCamerasWithoutSerials implements BleTransport {
  new(this._first, this._second, this._secondId);

  final BleTransport _first;
  final BleTransport _second;
  final String _secondId;

  static BleAdvertisement _withoutSerial(BleAdvertisement ad) {
    final ricoh = ad.manufacturerData[grRicohCompanyId]!;
    return BleAdvertisement(
      deviceId: ad.deviceId,
      rssi: ad.rssi,
      name: ad.name,
      // Marker and model tag only.
      manufacturerData: {grRicohCompanyId: Uint8List.sublistView(ricoh, 0, 3)},
      serviceUuids: ad.serviceUuids,
      connectable: ad.connectable,
    );
  }

  @override
  Future<BleAdapterState> adapterState() => _first.adapterState();

  @override
  Stream<BleAdvertisement> scan({
    List<String> serviceUuids = const [],
    BleScanRate? rate,
  }) {
    final subs = <StreamSubscription<BleAdvertisement>>[];
    late final StreamController<BleAdvertisement> out;
    out = StreamController<BleAdvertisement>(
      onListen: () {
        for (final t in [_first, _second]) {
          subs.add(
            t
                .scan(serviceUuids: serviceUuids, rate: rate)
                .map(_withoutSerial)
                .listen(out.add, onError: out.addError),
          );
        }
      },
      onCancel: () async {
        for (final s in subs) {
          await s.cancel();
        }
        await out.close();
      },
    );
    return out.stream;
  }

  @override
  Future<BleConnection> connect(String deviceId, {required Duration timeout}) =>
      (deviceId == _secondId ? _second : _first).connect(
        deviceId,
        timeout: timeout,
      );

  @override
  Future<void> close() async {
    await _first.close();
    await _second.close();
  }
}

/// The whole app with no camera paired yet, pairing opened from the
/// Cameras screen's Add a camera.
Future<TestApp> _start(
  WidgetTester tester, [
  FakeCameraConfig config = const FakeCameraConfig(),
]) async {
  final app = await _create(tester, config);
  await _open(tester, app);
  return app;
}

Future<void> _open(WidgetTester tester, TestApp app) async {
  await app.pumpApp(tester);
  await tapWhenReady(tester, find.byKey(const Key('cameras-add')));
  await pumpUntilFound(tester, find.byKey(_find));
}

/// From the find page to the instructions for the camera picked.
Future<void> _select(WidgetTester tester, {Key add = _add}) async {
  await pumpUntilFound(tester, find.byKey(_find).hitTestable());
  // At large text the nearby list starts below the fold, and the GR II
  // section below it makes a single big jump pass the list.
  final watch = Stopwatch()..start();
  var down = true;
  while (find.byKey(add).evaluate().isEmpty) {
    if (watch.elapsed > const Duration(seconds: 30)) {
      fail('Timed out waiting for $add');
    }
    final pos = tester.state<ScrollableState>(_flowScrollable).position;
    if (down && pos.pixels >= pos.maxScrollExtent) down = false;
    if (!down && pos.pixels <= pos.minScrollExtent) down = true;
    await tester.drag(_flowScrollable, Offset(0, down ? -200 : 200));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  await tapWhenReady(tester, find.byKey(add));
  expect(find.byKey(_instructions), findsOneWidget);
}

/// From the find page to the running pairing attempt.
Future<void> _selectAndPair(WidgetTester tester, {Key add = _add}) async {
  await _select(tester, add: add);
  await tapWhenReady(tester, find.byKey(const Key('pair-start')));
}

/// Waits until the code page shows (titled [title]) and the bond request
/// has reached [camera], so an OK pressed on it now, or its code typed on
/// the phone, is not lost: the screen switches before the request arrives,
/// and how long that takes depends on the machine's load.
Future<void> _awaitCode(
  WidgetTester tester,
  FakeGrCamera camera, {
  String title = 'Check the code',
}) async {
  await pumpUntilFound(tester, find.text(title));
  await pumpUntil(
    tester,
    () => camera.pairingPending,
    reason: 'bond request on the camera',
  );
}

/// Pumps a screen with a button that pushes the flow, and opens it.
Future<void> _pushFlow(WidgetTester tester, TestApp app) async {
  await app.pumpWithin(
    tester,
    Builder(
      builder: (context) => Scaffold(
        body: Center(
          child: TextButton(
            onPressed: () => PairingFlow.push(context),
            child: const Text('open'),
          ),
        ),
      ),
    ),
    colors: GrColors.dark,
  );
  await tapWhenReady(tester, find.text('open'));
  await pumpUntilFound(tester, find.byKey(_find));
}

void main() {
  testWidgets('changing the theme or the language during the Wi-Fi setup '
      'leaves the page under it alone, and it finds cameras again on Back', (
    tester,
  ) async {
    final phone = tester.platformDispatcher;
    addTearDown(phone.clearPlatformBrightnessTestValue);
    addTearDown(phone.clearLocalesTestValue);
    final app = await _start(tester);
    await pumpUntilFound(tester, find.byKey(_add));

    await tapWhenReady(tester, find.byKey(const Key('pairing-add-gr2')));
    await pumpUntilFound(tester, find.byKey(const Key('wifi-setup-next')));
    await tester.pump(const Duration(milliseconds: 400));
    phone.platformBrightnessTestValue = Brightness.dark;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull);
    phone.localesTestValue = const [Locale('fr', 'FR')];
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull);

    await tapWhenReady(tester, find.byKey(const Key('wifi-setup-back')));
    await pumpUntilFound(tester, find.byKey(_add));
    await app.dispose();
  });

  testWidgets('pairs a nearby camera and hands over to the Cameras screen, '
      'linked over Bluetooth', (tester) async {
    final app = await _start(tester);

    expect(find.byKey(_find), findsOneWidget);
    expect(find.byKey(_close), findsOneWidget);
    await pumpUntilFound(tester, find.byKey(_add));
    expect(_inFlow(find.text('GR IV')), findsOneWidget);
    expect(find.textContaining('No. 1234567'), findsOneWidget);

    app.camera.openExecutePairing();
    await _selectAndPair(tester);
    expect(find.byKey(_progress), findsOneWidget);

    await _awaitCode(tester, app.camera);
    expect(app.models.cameras.current, isNull);
    app.camera.confirmPairing();

    await pumpUntilFound(tester, find.byKey(_done));
    final saved = app.models.cameras.current!;
    expect(saved.serial, '1234567');
    expect(saved.name, 'GR IV');
    expect(saved.paired.deviceId, const FakeCameraConfig().deviceId);
    expect(find.text('GR IV is paired'), findsOneWidget);
    expect(find.text('No. 1234567 · fw 1.20'), findsOneWidget);

    // The pairing link was released, so the session links on its own,
    // over Bluetooth only.
    await pumpUntil(
      tester,
      () => app.models.connection.status == ConnectionStatus.bluetooth,
      reason: 'linked after pairing',
    );

    await tapWhenReady(tester, find.byKey(const Key('pairing-done-button')));
    await pumpUntil(tester, () => find.byKey(_done).evaluate().isEmpty);
    expect(find.byType(PairingFlow), findsNothing);
    expect(find.byKey(const Key('cameras')), findsOneWidget);
    expect(find.byType(LibraryScreen), findsNothing);
    expect(app.camera.wlanOn, isFalse);

    // Geotagging is off for a camera just paired, and nothing asked the
    // phone for its location.
    expect(app.models.cameras.current!.liveGeotagging, isFalse);
    expect(app.models.cameras.current!.backgroundGeotagging, isFalse);
    expect(app.location.whileInUseRequests, 0);

    await tapWhenReady(tester, find.byKey(const Key('camera-card-library')));
    await pumpUntilFound(tester, find.byType(LibraryScreen));
    await pumpUntil(
      tester,
      () => app.models.connection.status == ConnectionStatus.connected,
      reason: 'Wi-Fi joined',
    );

    await app.dispose();
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets('a GR III is paired by typing its code on the phone, and the '
        'pages say so (text ×$scale)', (tester) async {
      // Layout overflows at large text fail the test.
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final app = await _start(
        tester,
        const FakeCameraConfig(model: 'RICOH GR III', firmware: '2.20'),
      );

      app.camera.openExecutePairing();
      await _select(tester);

      // Its Bluetooth is under Bluetooth Setting, and nothing is confirmed
      // on the camera.
      expect(
        find.textContaining('Bluetooth Setting', findRichText: true),
        findsOneWidget,
      );
      expect(
        find.textContaining('Wireless Communication', findRichText: true),
        findsNothing,
      );
      await tester.scrollUntilVisible(
        find.text('Then enter a code'),
        200,
        scrollable: _flowScrollable,
      );
      expect(find.text('Then confirm a code'), findsNothing);

      await tapWhenReady(tester, find.byKey(const Key('pair-start')));
      await _awaitCode(tester, app.camera, title: 'Enter the code');
      expect(find.text('Check the code'), findsNothing);
      expect(
        _inFlow(find.textContaining('OK', findRichText: true)),
        findsNothing,
      );
      expect(
        find.text(
          'When your phone asks for a code, enter the one shown on the '
          'camera.',
          findRichText: true,
        ),
        findsOneWidget,
      );

      // OK on the camera is not what a GR III waits for.
      app.camera.confirmPairing();
      await pumpRounds(tester, 20);
      expect(find.byKey(_progress), findsOneWidget);
      expect(app.models.cameras.current, isNull);

      app.camera.enterPairingCode();
      await pumpUntilFound(tester, find.byKey(_done));
      expect(app.models.cameras.current!.name, 'GR III');
      expect(find.text('GR III is paired'), findsOneWidget);

      // The session links once the camera is saved, as after any pairing.
      await pumpUntil(
        tester,
        () => app.models.connection.status == ConnectionStatus.bluetooth,
        reason: 'linked after pairing',
      );

      await app.dispose();
    });
  }

  for (final scale in [1.0, 2.0]) {
    testWidgets('a refused pairing shows the checklist and never retries '
        '(text ×$scale)', (tester) async {
      // Layout overflows at large text fail the test.
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final app = await _start(
        tester,
        const FakeCameraConfig(executePairingOpen: true, refusePairing: true),
      );

      await _selectAndPair(tester);
      await pumpUntilFound(tester, find.byKey(_failure));
      expect(find.text("Pairing didn't finish"), findsOneWidget);
      // At large text the checklist runs below the fold.
      for (final text in [
        'Reopen Execute Pairing on the camera',
        'Paired this phone before?',
        'Error code: notConfirmed/unauthorized',
      ]) {
        await tester.scrollUntilVisible(
          find.text(text),
          200,
          scrollable: _flowScrollable,
        );
      }
      expect(app.ble.connects, 1);

      await tapWhenReady(tester, find.byKey(const Key('pair-again')));
      expect(find.byKey(_instructions), findsOneWidget);

      // Nothing starts another attempt until the user taps Pair.
      await pumpRounds(tester, 50);
      expect(find.byKey(_instructions), findsOneWidget);
      expect(app.ble.connects, 1);
      expect(app.models.cameras.current, isNull);

      await app.dispose();
    });
  }

  testWidgets('after a failed attempt, Pair waits until the camera accepts '
      'another one, and the pages say when', (tester) async {
    final app = await _start(
      tester,
      const FakeCameraConfig(executePairingOpen: true, refusePairing: true),
    );
    const wait = Key('pairing-retry-wait');

    await _selectAndPair(tester);
    await pumpUntilFound(tester, find.byKey(_failure));
    await tester.scrollUntilVisible(
      find.byKey(wait),
      200,
      scrollable: _flowScrollable,
    );
    expect(find.textContaining('You can pair again in 1'), findsOneWidget);

    await tapWhenReady(tester, find.byKey(const Key('pair-again')));
    expect(find.byKey(_instructions), findsOneWidget);
    final pair = find.byKey(const Key('pair-start'));
    expect(tester.widget<FilledButton>(pair).onPressed, isNull);
    await tester.scrollUntilVisible(
      find.byKey(wait),
      200,
      scrollable: _flowScrollable,
    );

    await tester.pump(PairingRun.bondInterval);
    expect(tester.widget<FilledButton>(pair).onPressed, isNotNull);
    expect(find.byKey(wait), findsNothing);
    expect(app.ble.connects, 1);

    await app.dispose();
  });

  testWidgets('cancelling pairing links the saved camera over Bluetooth '
      'again', (tester) async {
    final app = await _create(
      tester,
      const FakeCameraConfig(bonded: true, executePairingOpen: true),
      null,
      true,
    );
    await app.pumpApp(tester);
    await pumpUntil(
      tester,
      () => app.models.connection.status == ConnectionStatus.bluetooth,
      reason: 'the saved camera linked',
    );
    await tapWhenReady(tester, find.byKey(const Key('cameras-add')));
    await pumpUntilFound(tester, find.byKey(_find));

    await _selectAndPair(tester);
    await _awaitCode(tester, app.camera);
    expect(app.models.connection.status, ConnectionStatus.offline);
    await tapWhenReady(tester, find.byKey(const Key('pairing-cancel')));
    await pumpUntil(tester, () => find.byType(PairingFlow).evaluate().isEmpty);

    await pumpUntil(
      tester,
      () => app.models.connection.status == ConnectionStatus.bluetooth,
      reason: 'the saved camera linked again',
    );

    await app.dispose();
  });

  testWidgets('a camera is added while the saved one is still connecting: '
      'the attempt goes on until pairing starts, and starts again when '
      'pairing is cancelled', (tester) async {
    tester.view
      ..physicalSize = const Size(1170, 2532)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    // The saved camera is not around and connecting to it goes on for the
    // whole test; the fake camera is another one, waiting to pair.
    final app = (await tester.runAsync(() async {
      final app = await createTestApp(
        config: const FakeCameraConfig(executePairingOpen: true),
        sessionOptions: const GrSessionOptions(bleConnectAttempts: 1000),
      );
      await app.models.cameras.add(
        SavedCamera(
          paired: const GrPairedCamera(
            deviceId: '00:00:5E:00:53:01',
            serialNumber: '1111111',
            modelName: 'RICOH GR IIIx',
          ),
          name: 'Street',
          pairedAt: DateTime(2026),
        ),
      );
      return app;
    }))!;
    final connection = app.models.connection;
    await app.pumpApp(tester);
    await tapWhenReady(tester, find.byKey(const Key('camera-card-power')));
    await pumpUntil(
      tester,
      () => connection.status == ConnectionStatus.connecting,
      reason: 'connecting to the saved camera',
    );

    await tapWhenReady(tester, find.byKey(const Key('cameras-add')));
    await _select(tester);
    expect(connection.status, ConnectionStatus.connecting);

    await tapWhenReady(tester, find.byKey(const Key('pair-start')));
    await _awaitCode(tester, app.camera);
    expect(connection.status, ConnectionStatus.offline);

    await tapWhenReady(tester, find.byKey(const Key('pairing-cancel')));
    await pumpUntil(tester, () => find.byType(PairingFlow).evaluate().isEmpty);
    await pumpUntil(
      tester,
      () => connection.status == ConnectionStatus.connecting,
      reason: 'connecting to the saved camera again',
    );
    expect(app.models.cameras.current?.serial, '1111111');

    await app.dispose();
  });

  testWidgets('going back while confirming returns to the instructions', (
    tester,
  ) async {
    final app = await _start(
      tester,
      const FakeCameraConfig(executePairingOpen: true),
    );

    await _selectAndPair(tester);
    await _awaitCode(tester, app.camera);
    await tapWhenReady(tester, find.byKey(const Key('pairing-back')));
    expect(find.byKey(_instructions), findsOneWidget);

    // A late OK on the camera must not resurrect the stopped attempt.
    app.camera.confirmPairing();
    await pumpRounds(tester, 50);
    expect(find.byKey(_instructions), findsOneWidget);
    expect(find.byKey(_failure), findsNothing);
    expect(app.models.cameras.current, isNull);

    await app.dispose();
  });

  testWidgets('Bluetooth off is explained and Try again resumes scanning', (
    tester,
  ) async {
    final app = await _create(tester);
    app.camera.adapterState = BleAdapterState.poweredOff;
    await _open(tester, app);

    await pumpUntilFound(
      tester,
      find.byKey(const Key('pairing-bluetooth-off')),
    );
    expect(find.text('Bluetooth is off'), findsOneWidget);
    expect(app.ble.scans, 0);

    app.camera.adapterState = BleAdapterState.poweredOn;
    await tapWhenReady(tester, find.byKey(const Key('pairing-retry')));
    await pumpUntilFound(tester, find.byKey(_add));
    expect(app.ble.scans, 1);

    await app.dispose();
  });

  testWidgets('denied Bluetooth permission is explained', (tester) async {
    final app = await _create(tester);
    app.bluetoothPermission = false;
    await _open(tester, app);

    await pumpUntilFound(
      tester,
      find.byKey(const Key('pairing-bluetooth-denied')),
    );
    expect(app.ble.scans, 0);

    await app.dispose();
  });

  testWidgets('a camera that is off cannot be added until it turns on', (
    tester,
  ) async {
    final app = await _start(tester, const FakeCameraConfig(poweredOn: false));

    await pumpUntilFound(tester, _addButton);
    expect(find.text('Off · turn it on to pair'), findsOneWidget);
    expect(tester.widget<FilledButton>(_addButton).onPressed, isNull);

    app.camera.poweredOn = true;
    await pumpUntil(
      tester,
      () => tester.widget<FilledButton>(_addButton).onPressed != null,
      reason: 'Add enabled',
    );
    expect(find.text('Off · turn it on to pair'), findsNothing);

    await app.dispose();
  });

  testWidgets('pushed as a route it shows a close button and pops', (
    tester,
  ) async {
    final app = await _create(tester);
    await _pushFlow(tester, app);

    await tapWhenReady(tester, find.byKey(_close));
    await pumpUntil(tester, () => find.byType(PairingFlow).evaluate().isEmpty);
    expect(find.text('open'), findsOneWidget);

    await app.dispose();
  });

  testWidgets('pushed as a route, cancelling while confirming pops it', (
    tester,
  ) async {
    final app = await _create(
      tester,
      const FakeCameraConfig(executePairingOpen: true),
    );
    await _pushFlow(tester, app);

    await _selectAndPair(tester);
    await _awaitCode(tester, app.camera);
    expect(find.byKey(_close), findsOneWidget);
    await tapWhenReady(tester, find.byKey(const Key('pairing-cancel')));
    await pumpUntil(tester, () => find.byType(PairingFlow).evaluate().isEmpty);
    expect(find.text('open'), findsOneWidget);

    // A late OK on the camera must not save anything.
    app.camera.confirmPairing();
    await pumpRounds(tester, 50);
    expect(app.models.cameras.current, isNull);
    expect(app.ble.connects, 1);

    await app.dispose();
  });

  testWidgets('closing while confirming stops pairing before a late OK', (
    tester,
  ) async {
    final app = await _create(
      tester,
      const FakeCameraConfig(executePairingOpen: true),
    );
    await _pushFlow(tester, app);

    await _selectAndPair(tester);
    await _awaitCode(tester, app.camera);
    await tapWhenReady(tester, find.byKey(_close));
    // OK pressed while the flow is still animating out.
    expect(find.byType(PairingFlow), findsOneWidget);
    app.camera.confirmPairing();

    await pumpUntil(tester, () => find.byType(PairingFlow).evaluate().isEmpty);
    await pumpRounds(tester, 50);
    expect(find.byKey(_done), findsNothing);
    expect(find.text('open'), findsOneWidget);
    expect(app.models.cameras.current, isNull);

    await app.dispose();
  });

  testWidgets('a camera picked without a serial is the one that pairs', (
    tester,
  ) async {
    // The app's own camera (whose Wi-Fi and HTTP the session uses) is the
    // target; a decoy GR with Execute Pairing open advertises first.
    const targetId = '00:00:5E:00:53:B2';
    final decoyId = const FakeCameraConfig().deviceId;
    final decoy = FakeGrCamera(
      config: const FakeCameraConfig(executePairingOpen: true),
      media: syntheticMedia(),
    );
    final app = await _create(
      tester,
      const FakeCameraConfig(
        serial: '7654321',
        deviceId: targetId,
        bluetoothName: 'GR_TARGET',
        executePairingOpen: true,
      ),
      (camera) => _TwoCamerasWithoutSerials(decoy.transport, camera, targetId),
    );
    await _open(tester, app);

    // Rows are keyed by device id; a scan matching any GR would find the
    // decoy first.
    await pumpUntilFound(tester, find.byKey(Key('pair-add-$decoyId')));
    await _selectAndPair(tester, add: const Key('pair-add-$targetId'));
    await _awaitCode(tester, app.camera);
    app.camera.confirmPairing();

    await pumpUntilFound(tester, find.byKey(_done));
    // Pairing, then the session that starts once it is saved: never the
    // decoy.
    await pumpUntil(
      tester,
      () => app.models.connection.status != ConnectionStatus.offline,
      reason: 'the session to start',
    );
    expect(app.ble.connected, isNotEmpty);
    expect(app.ble.connected, everyElement(targetId));
    expect(app.models.cameras.current?.serial, '7654321');
    expect(app.models.cameras.current?.paired.deviceId, targetId);

    await app.dispose();
    await tester.runAsync(decoy.close);
  });
}
