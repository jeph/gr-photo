import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:gr_fake_camera/gr_fake_camera.dart';
import 'package:gr_protocol/gr_protocol.dart'
    show WifiJoinDeclined, WifiNetworkControl, WifiSecurity;
import 'package:grphoto/src/cameras/domain/saved_camera.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';
import 'package:grphoto/src/pairing/domain/wifi_setup_controller.dart';

import '../../support/test_app.dart';

const _ssid = 'RICOH_005301';
const _passphrase = '5E005301';

void main() {
  late TestApp app;
  late _ScriptedWifi wifi;
  late WifiSetupController setup;

  /// [withOther] saves another camera, out of range, and is connecting to
  /// it.
  Future<void> start({bool withOther = false}) async {
    wifi = _ScriptedWifi();
    app = await createTestApp(
      config: const FakeCameraConfig(
        model: 'GR II',
        firmware: '3.00',
        ssid: _ssid,
        passphrase: _passphrase,
      ),
      wifi: (_) => wifi,
      sessionOptions: const GrSessionOptions(bleConnectAttempts: 1000),
    );
    addTearDown(app.dispose);
    if (withOther) {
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
      unawaited(app.models.connection.connect());
    }
    setup = WifiSetupController(
      environment: app.models.services.camera,
      cameras: app.models.cameras,
      connection: app.models.connection,
    )..showCredentials();
  }

  Future<void> connect() =>
      setup.connect(networkName: ' $_ssid ', passphrase: _passphrase);

  List<String> saved() => [
    for (final c in app.models.cameras.cameras) c.serial,
  ];

  ConnectionStatus status() => app.models.connection.status;

  test('cancelling a join leaves the Wi-Fi without an error, and the next '
      'attempt adds the camera and takes its Wi-Fi over', () async {
    await start();
    addTearDown(() => setup.dispose());
    wifi.hold = true;
    final attempt = connect();
    await _until(() => wifi.joining, 'the join');
    expect(setup.stage, WifiSetupStage.joining);

    await setup.cancel();
    await attempt;
    expect(wifi.joined, isFalse);
    expect(
      (setup.page, setup.stage, setup.error),
      (WifiSetupPage.credentials, null, null),
    );
    expect(saved(), isEmpty);

    wifi.hold = false;
    await connect();
    expect(setup.page, WifiSetupPage.done);
    expect(setup.addedSerial, '1234567');
    final camera = app.models.cameras.current!;
    expect(
      (camera.wifiSsid, camera.wifiPassphrase, camera.wifiApproved),
      (_ssid, _passphrase, true),
    );
    await _until(
      () => status() == ConnectionStatus.connected,
      'the session on the Wi-Fi',
    );
  });

  test('a declined join says so, and the next attempt clears it', () async {
    await start();
    addTearDown(() => setup.dispose());
    wifi.failure = const WifiJoinDeclined('declined');
    await connect();
    expect(setup.error?.reason, WifiSetupFailure.declined);
    expect(setup.stage, isNull);

    wifi
      ..failure = null
      ..hold = true;
    final attempt = connect();
    await _until(() => wifi.joining, 'the join');
    expect(setup.error, isNull);
    setup.showTurnOn();
    await attempt;
    expect(setup.page, WifiSetupPage.turnOn);
    expect(setup.error, isNull);
  });

  for (final stage in WifiSetupStage.values) {
    test('disposing while ${stage.name} leaves the Wi-Fi, adds nothing and '
        'connects to the saved camera again', () async {
      await start(withOther: true);
      wifi.hold = stage == WifiSetupStage.joining;
      final props = app.camera.propsGate = Completer<void>();
      addTearDown(props.complete);
      unawaited(connect());
      await _until(() => setup.stage == stage, 'the attempt to be $stage');
      await _until(() => wifi.joining || wifi.joined, 'the join');
      expect(status(), ConnectionStatus.offline);

      setup.dispose();
      await _until(() => !wifi.joining && !wifi.joined, 'the Wi-Fi left');
      await _until(
        () => status() == ConnectionStatus.connecting,
        'the session to return',
      );
      expect(saved(), ['1111111']);
    });
  }

  test('Connect does nothing while an attempt closes the old session or '
      'joins', () async {
    await start(withOther: true);
    addTearDown(() => setup.dispose());
    await _until(
      () => app.models.connection.cameraSession != null,
      'the session',
    );
    final first = connect();
    expect(setup.stage, WifiSetupStage.joining);
    wifi.hold = true;
    await connect();
    await _until(() => wifi.joining, 'the join');
    await connect();
    expect(wifi.joins, 1);

    await setup.cancel();
    await first;
    expect(saved(), ['1111111']);
  });

  test('Back and Connect again while the old session closes waits for it, '
      'and joins once', () async {
    await start(withOther: true);
    addTearDown(() => setup.dispose());
    await _until(
      () => app.models.connection.cameraSession != null,
      'the session',
    );
    final first = connect();
    var closed = false;
    unawaited(
      app.models.connection.disconnect().whenComplete(() => closed = true),
    );
    bool? closedAtJoin;
    wifi.onJoin = () => closedAtJoin ??= closed;
    setup
      ..showTurnOn()
      ..showCredentials();
    await Future.wait([first, connect()]);
    expect(closedAtJoin, isTrue);
    expect(wifi.joins, 1);
    expect(setup.page, WifiSetupPage.done);
  });

  test('a camera that cannot be saved says so and leaves the Wi-Fi, and the '
      'next attempt adds it', () async {
    await start();
    addTearDown(() => setup.dispose());
    // A folder where cameras.json goes: the write cannot replace it.
    final blocker = Directory(
      '${app.models.services.dataDir.path}/cameras.json',
    )..createSync();
    await connect();
    expect(
      (setup.page, setup.stage, setup.error, setup.saveFailed),
      (WifiSetupPage.credentials, null, null, true),
    );
    expect(wifi.joined, isFalse);

    blocker.deleteSync();
    await connect();
    expect(setup.saveFailed, isFalse);
    expect(setup.page, WifiSetupPage.done);
    expect(saved(), ['1234567']);
  });

  test('leaving without an attempt leaves the session alone', () async {
    await start(withOther: true);
    await setup.connect(networkName: '  ', passphrase: _passphrase);
    await setup.connect(networkName: _ssid, passphrase: '');
    expect(setup.stage, isNull);
    expect(status(), ConnectionStatus.connecting);
    CameraSession? session() => app.models.connection.cameraSession;
    await _until(() => session() != null, 'the session');
    final before = session();
    setup.dispose();
    await Future<void>.delayed(Duration.zero);
    expect(session(), same(before));
  });
}

/// The phone's Wi-Fi, whose joins succeed at once unless scripted.
final class _ScriptedWifi implements WifiNetworkControl {
  /// Joins wait until [leave] ends them.
  bool hold = false;

  /// What joins fail with.
  Exception? failure;

  bool joined = false;
  int joins = 0;
  void Function()? onJoin;
  Completer<void>? _held;

  bool get joining => _held != null;

  @override
  Future<void> join({
    required String ssid,
    required String passphrase,
    required WifiSecurity security,
    required Duration timeout,
    bool approved = false,
  }) async {
    joins++;
    onJoin?.call();
    if (hold) await (_held = Completer<void>()).future;
    if (failure case final failure?) throw failure;
    joined = true;
  }

  @override
  Future<void> leave() async {
    joined = false;
    final held = _held;
    _held = null;
    held?.completeError(Exception('left the network'));
  }

  @override
  Future<String?> currentSsid() async => joined ? _ssid : null;

  @override
  Stream<void> get lost => const Stream.empty();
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
