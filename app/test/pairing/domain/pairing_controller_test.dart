import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:gr_fake_camera/gr_fake_camera.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';
import 'package:grphoto/src/pairing/domain/pairing_controller.dart';

import '../../support/test_app.dart';

/// A camera on Execute Pairing that is already paired with the phone, and
/// whose session pairing it again ends.
const _paired = FakeCameraConfig(bonded: true, executePairingOpen: true);

void main() {
  late TestApp app;
  late PairingController pairing;
  late List<String> handedOver;

  Future<void> start(FakeCameraConfig config, {bool linked = false}) async {
    app = await createTestApp(config: config, saveCamera: linked);
    addTearDown(app.dispose);
    if (linked) await app.models.connection.connect();
    handedOver = [];
    pairing = PairingController(
      environment: app.models.services.camera,
      cameras: app.models.cameras,
      connection: app.models.connection,
      clientName: 'GR Photo',
      onPaired: handedOver.add,
    );
  }

  Future<void> select() async {
    await pairing.startFinding();
    await _until(
      () => pairing.finder.scanner!.cameras.isNotEmpty,
      'a camera to be found',
    );
    pairing.select(pairing.finder.scanner!.cameras.single);
  }

  /// Starts pairing and waits until the camera asks for OK.
  Future<void> pairUntilCode() async {
    unawaited(pairing.pair());
    await _until(
      () =>
          app.camera.pairingPending &&
          pairing.stage == GrPairingStage.awaitingConfirmation,
      'the bond request',
    );
  }

  ConnectionStatus status() => app.models.connection.status;

  test('cancelling while the camera waits for OK drops its link and goes back '
      'to the instructions; the session returns only on leaving', () async {
    await start(_paired, linked: true);
    await select();
    await pairUntilCode();
    final links = app.ble.connects;

    await pairing.cancelPairing();
    expect(pairing.page, PairingPage.instructions);
    app.camera.confirmPairing();
    await _settle();
    expect(pairing.page, PairingPage.instructions);
    expect(pairing.pairingError, isNull);
    expect(handedOver, isEmpty);
    expect(status(), ConnectionStatus.offline);
    expect(app.ble.connects, links);

    pairing.dispose();
    await _until(
      () => status() == ConnectionStatus.bluetooth,
      'the session to return',
    );
  });

  test('cancelling before the old session has ended never looks for the '
      'camera to pair', () async {
    await start(_paired, linked: true);
    addTearDown(() => pairing.dispose());
    await select();
    final (scans, links) = (app.ble.scans, app.ble.connects);

    final attempt = pairing.pair();
    unawaited(pairing.cancelPairing());
    await attempt;
    await _settle();

    expect(pairing.page, PairingPage.instructions);
    expect((app.ble.scans, app.ble.connects), (scans, links));
    expect(app.camera.executePairingOpen, isTrue);
  });

  test('disposing while the camera waits for OK pairs nothing and links the '
      'saved camera again', () async {
    await start(_paired, linked: true);
    await app.models.cameras.rename('1234567', 'Street');
    await select();
    await pairUntilCode();

    pairing.dispose();
    app.camera.confirmPairing();
    await _until(
      () => status() == ConnectionStatus.bluetooth,
      'the session to return',
    );
    expect(handedOver, isEmpty);
    expect(app.models.cameras.current!.name, 'Street');
  });

  test('disposing while Bluetooth is still checked starts no scan', () async {
    await start(const FakeCameraConfig());
    final checking = pairing.startFinding();
    pairing.dispose();
    await checking;
    expect(app.ble.scans, 0);
  });

  test('after a failure a new attempt pairs the camera, which is handed over '
      'before it is saved and then connected', () async {
    await start(const FakeCameraConfig(executePairingOpen: true));
    addTearDown(() => pairing.dispose());
    await select();
    await pairUntilCode();
    app.camera.rejectPairing();
    await _until(() => pairing.page == PairingPage.failed, 'the failure');
    expect(
      pairing.pairingError,
      isA<GrPairingException>().having(
        (e) => e.failure,
        'failure',
        GrPairingFailure.notConfirmed,
      ),
    );
    expect(pairing.nextAttemptAt, isNotNull);

    pairing.showInstructions();
    expect(pairing.page, PairingPage.instructions);
    expect(pairing.pairingError, isNull);
    app.camera.openExecutePairing();

    int? savedAtHandOver;
    app.models.cameras.addListener(() => savedAtHandOver ??= handedOver.length);
    final later = clock.now().add(PairingRun.bondInterval);
    await withClock(Clock.fixed(later), () async {
      expect(pairing.nextAttemptAt, isNull);
      await pairUntilCode();
      app.camera.confirmPairing();
      await _until(
        () => app.models.cameras.current != null,
        'the camera to be saved',
      );
    });
    expect(handedOver, ['1234567']);
    expect(savedAtHandOver, 1);
    await _until(
      () => status() == ConnectionStatus.bluetooth,
      'the new camera to be linked',
    );
  });

  test('pairing a saved camera again keeps its name and geotagging', () async {
    await start(_paired, linked: true);
    addTearDown(() => pairing.dispose());
    final cameras = app.models.cameras;
    await cameras.rename('1234567', 'Street');
    await cameras.setBackgroundGeotagging('1234567', on: true);
    final before = cameras.current!.pairedAt;
    await select();
    await pairUntilCode();
    app.camera.confirmPairing();
    await _until(
      () => status() == ConnectionStatus.bluetooth,
      'the camera to be linked again',
    );
    final saved = cameras.current!;
    expect(
      (saved.name, saved.backgroundGeotagging, saved.liveGeotagging),
      ('Street', true, false),
    );
    expect(saved.pairedAt, isNot(before));
  });
}

Future<void> _until(bool Function() condition, String what) async {
  final watch = Stopwatch()..start();
  while (!condition()) {
    if (watch.elapsed > const Duration(seconds: 10)) {
      fail('Timed out waiting for $what');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

/// Long enough for a late answer of the fake camera to have had an effect.
Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 300));
