import 'dart:async';
import 'dart:typed_data';

import 'package:gr_fake_camera/gr_fake_camera.dart';
import 'package:gr_protocol/gr_protocol.dart';
import 'package:test/test.dart';

import '../support.dart';
import 'remote_support.dart';

/// The camera's Bluetooth and Wi-Fi in process and through the link: each
/// test holds for both.
void main() {
  for (final remote in [false, true]) {
    group(remote ? 'through the link:' : 'in process:', () {
      late FakeGrCamera camera;
      late BleTransport transport;
      late WifiNetworkControl wifi;
      late PairingSetting setting;

      Future<void> start(FakeCameraConfig config) async {
        if (!remote) {
          camera = await startCamera(config);
          transport = camera.transport;
          wifi = camera.wifi;
          setting = camera.pairingSetting;
          addTearDown(camera.close);
          return;
        }
        final program = await VirtualCamera.start(config);
        addTearDown(program.close);
        final phone = await RemoteFakeCamera.connect(program.address);
        addTearDown(phone.close);
        camera = program.camera;
        transport = phone.transport;
        wifi = phone.wifi;
        setting = phone.pairingSetting;
      }

      Future<BleConnection> connect() => transport.connect(
        camera.config.deviceId,
        timeout: const Duration(seconds: 5),
      );

      Future<void> join({
        String? ssid,
        String? passphrase,
        Duration timeout = const Duration(seconds: 5),
      }) => wifi.join(
        ssid: ssid ?? camera.config.ssid,
        passphrase: passphrase ?? camera.config.passphrase,
        security: WifiSecurity.wpa2,
        timeout: timeout,
      );

      Future<Uint8List> read(
        BleConnection link,
        GrBleCharacteristic<Object> c, {
        Duration? timeout,
      }) => link.read(c.service.uuid, c.uuid, timeout: timeout);

      Future<void> write(
        BleConnection link,
        GrBleCharacteristic<Object> c,
        List<int> value,
      ) => link.write(c.service.uuid, c.uuid, Uint8List.fromList(value));

      Stream<Uint8List> subscribe(
        BleConnection link,
        GrBleCharacteristic<Object> c,
      ) => link.subscribe(c.service.uuid, c.uuid);

      Matcher failsWith(BleErrorCode code, String message) => throwsA(
        isA<BleException>()
            .having((e) => e.code, 'code', code)
            .having((e) => e.message, 'message', contains(message)),
      );

      test('a scan hears the camera as it advertises', () async {
        await start(fastConfig());
        final ad = await transport.scan().first;
        expect(
          (ad.deviceId, ad.name, ad.rssi, ad.connectable),
          ('00:00:5E:00:53:A9', 'GR_H0053A9', -58, true),
        );
        expect(ad.serviceUuids, [GrBleServices.cameraInformation.uuid]);
        final decoded = GrAdvertisement(ad);
        expect(decoded.serialNumber, 1234567);
        expect(decoded.model, GrModel.gr4);
      });

      test('a scan for a service hears only cameras that have it', () async {
        await start(fastConfig());
        final heard = <BleAdvertisement>[];
        final wrong = transport
            .scan(serviceUuids: [GrBleServices.clientRegistration.uuid])
            .listen(heard.add);
        final right = transport.scan(
          serviceUuids: [GrBleServices.cameraInformation.uuid],
          rate: BleScanRate.balanced,
        );
        await right.take(3).drain<void>();
        await wrong.cancel();
        expect(heard, isEmpty);
      });

      test('discovery finds the same characteristics and properties', () async {
        await start(fastConfig());
        final link = await connect();
        expect(link.deviceId, camera.config.deviceId);
        expect(link.maximumWriteLength, 512);
        final services = await link.discover();
        const power = GrBleCatalog.cameraPower;
        final found = services
            .singleWhere((s) => s.uuid == power.service.uuid)
            .characteristics
            .singleWhere((c) => c.uuid == power.uuid);
        expect(found.properties, power.properties);
      });

      test('reads and writes reach the camera', () async {
        await start(fastConfig(bonded: true));
        final link = await connect();
        expect(await read(link, GrBleCatalog.batteryLevel), [82]);
        await write(link, GrBleCatalog.driveMode, [
          BleDriveMode.selfTimer2s.wire,
        ]);
        expect(camera.driveMode, BleDriveMode.selfTimer2s);
      });

      test('failures keep their code and message', () async {
        await start(fastConfig());
        final link = await connect();
        const dis = GrBleCatalog.disModelNumber;
        await expectLater(
          read(link, GrBleCatalog.batteryLevel),
          failsWith(BleErrorCode.unauthorized, 'insufficient'),
        );
        await expectLater(
          write(link, dis, [1]),
          failsWith(BleErrorCode.gatt, 'write not permitted'),
        );
        await expectLater(
          link.read(dis.service.uuid, GrBleCatalog.batteryLevel.uuid),
          failsWith(BleErrorCode.notFound, 'no characteristic'),
        );
        await expectLater(
          transport.connect('00:00:5E:00:53:01', timeout: ms(20)),
          failsWith(BleErrorCode.timeout, 'no answer'),
        );
        await expectLater(
          subscribe(link, GrBleCatalog.batteryLevel),
          emitsInOrder([
            emitsError(
              isA<BleException>().having(
                (e) => e.code,
                'code',
                BleErrorCode.unauthorized,
              ),
            ),
            emitsDone,
          ]),
        );
      });

      test("a refused Wi-Fi is told by the camera's own ATT error", () async {
        await start(fastConfig(bonded: true));
        camera.refusesWifi = true;
        final link = await connect();
        await expectLater(
          write(link, GrBleCatalog.networkType, [BleNetworkType.ap.wire]),
          throwsA(
            isA<BleException>().having((e) => e.attError, 'attError', 0x80),
          ),
        );
      });

      test('notifications arrive in the order they were sent', () async {
        await start(fastConfig(bonded: true));
        final link = await connect();
        final levels = <int>[];
        final battery = subscribe(
          link,
          GrBleCatalog.batteryLevel,
        ).listen((v) => levels.add(v.single));
        // Answered after the subscription has reached the camera.
        await read(link, GrBleCatalog.batteryLevel);
        for (var level = 50; level > 0; level--) {
          camera.battery = level;
        }
        await until(() => levels.length == 50);
        expect(levels, [for (var level = 50; level > 0; level--) level]);

        await battery.cancel();
        camera.battery = 99;
        expect(await read(link, GrBleCatalog.batteryLevel), [99]);
        expect(levels, hasLength(50));
      });

      test('pairing waits for the user without holding up a read', () async {
        await start(fastConfig(executePairingOpen: true));
        final link = await connect();
        const probe = GrBleCatalog.batteryLevel;
        var paired = false;
        final pairing = link
            .pair(
              probeServiceUuid: probe.service.uuid,
              probeCharacteristicUuid: probe.uuid,
              timeout: const Duration(seconds: 5),
            )
            .then((_) => paired = true);
        await until(() => camera.pairingPending);
        await read(link, GrBleCatalog.disModelNumber);
        expect(paired, isFalse);
        camera.confirmPairing();
        await pairing;
        expect(await read(link, probe), [82]);
      });

      test("pairing gives up after the caller's timeout", () async {
        await start(fastConfig(executePairingOpen: true));
        final link = await connect();
        const probe = GrBleCatalog.batteryLevel;
        await expectLater(
          link.pair(
            probeServiceUuid: probe.service.uuid,
            probeCharacteristicUuid: probe.uuid,
            timeout: ms(20),
          ),
          failsWith(BleErrorCode.timeout, 'not confirmed'),
        );
      });

      test('a restarting camera leaves a read to its timeout, then drops '
          'the link', () async {
        await start(fastConfig(poweredOn: false, bonded: true));
        final link = await connect();
        await write(link, GrBleCatalog.operationMode, [
          BleOperationMode.capture.wire,
        ]);
        await expectLater(
          read(link, GrBleCatalog.batteryLevel, timeout: ms(10)),
          failsWith(BleErrorCode.timeout, 'did not answer'),
        );
        await expectLater(
          read(link, GrBleCatalog.batteryLevel),
          failsWith(BleErrorCode.notConnected, 'link is down'),
        );
        expect((await link.disconnected).reason, 'camera restarted');
      });

      test(
        'a connect longer than its timeout fails and leaves no link',
        () async {
          await start(fastConfig(connectDelay: const Duration(seconds: 30)));
          await expectLater(
            transport.connect(camera.config.deviceId, timeout: ms(10)),
            failsWith(BleErrorCode.timeout, 'no answer'),
          );
          expect(camera.linkCount, 0);
        },
      );

      test('a dropped link reports why, ends its notifications and refuses '
          'the rest', () async {
        await start(fastConfig(bonded: true));
        final link = await connect();
        final ended = expectLater(
          subscribe(link, GrBleCatalog.batteryLevel),
          emitsDone,
        );
        await read(link, GrBleCatalog.batteryLevel);
        camera.dropBluetooth();
        final why = await link.disconnected;
        expect(
          (why.requested, why.reason, why.bondRejected),
          (false, 'link supervision timeout', false),
        );
        await ended;
        await expectLater(
          read(link, GrBleCatalog.batteryLevel),
          failsWith(BleErrorCode.notConnected, 'link is down'),
        );
        await link.disconnect();
      });

      test(
        'disconnecting is reported as requested by the time it is done',
        () async {
          await start(fastConfig());
          final link = await connect();
          BleDisconnect? why;
          unawaited(link.disconnected.then((w) => why = w));
          await link.disconnect();
          expect(why?.requested, isTrue);
          expect(camera.linkCount, 0);
        },
      );

      test('closing the transport closes every link', () async {
        await start(fastConfig());
        final links = [await connect(), await connect()];
        await transport.close();
        for (final link in links) {
          expect((await link.disconnected).requested, isTrue);
        }
        expect(camera.linkCount, 0);
      });

      test('with Bluetooth off nothing is heard or connected', () async {
        await start(fastConfig());
        camera.adapterState = BleAdapterState.poweredOff;
        expect(await transport.adapterState(), BleAdapterState.poweredOff);
        await expectLater(
          connect(),
          failsWith(BleErrorCode.poweredOff, 'Bluetooth is poweredOff'),
        );
        await expectLater(
          transport.scan().first,
          failsWith(BleErrorCode.poweredOff, 'Bluetooth is poweredOff'),
        );
      });

      test('Wi-Fi is joined, reported lost once, and left', () async {
        await start(fastConfig(bonded: true));
        await expectLater(
          join(),
          throwsA(
            isA<FakeWifiException>().having(
              (e) => e.message,
              'message',
              'network "GR_H0053A8" not found',
            ),
          ),
        );
        camera.turnOnWifi();
        await expectLater(
          join(passphrase: 'wrong-one'),
          throwsA(
            isA<FakeWifiException>().having(
              (e) => e.message,
              'message',
              contains('authentication failed'),
            ),
          ),
        );
        expect(await wifi.currentSsid(), isNull);
        await join();
        expect(camera.wifiJoined, isTrue);
        expect(await wifi.currentSsid(), 'GR_H0053A8');

        var losses = 0;
        final lost = wifi.lost.listen((_) => losses++);
        camera.dropWifi();
        expect(await wifi.currentSsid(), isNull);
        await until(() => losses > 0);

        camera.turnOnWifi();
        await join();
        await wifi.leave();
        expect(camera.wifiJoined, isFalse);
        expect(await wifi.currentSsid(), isNull);
        expect(losses, 1);
        await lost.cancel();
      });

      group('the setting a Mac pairs with', () {
        Matcher settingFails(PairingSettingFailure failure) => throwsA(
          isA<PairingSettingException>().having(
            (e) => e.failure,
            'failure',
            failure,
          ),
        );

        test('goes on and back with a restart of Bluetooth each', () async {
          await start(fastConfig());
          camera.pairingSettingValue = 3;
          final link = await connect();
          final hold = await setting.turnOn();
          expect(await setting.value(), PairingSetting.on);
          expect(await transport.adapterState(), BleAdapterState.resetting);
          expect((await link.disconnected).requested, isFalse);
          await hold.inEffect;
          expect(await transport.adapterState(), BleAdapterState.poweredOn);

          await hold.release();
          await hold.ended;
          expect(await setting.value(), 3);
          expect(await transport.adapterState(), BleAdapterState.resetting);
          await until(() => camera.adapterState == BleAdapterState.poweredOn);
        });

        test('keeps the note of the app', () async {
          await start(fastConfig());
          expect(await setting.record(), isNull);
          for (final note in const [
            PairingSettingRecord(previous: 3),
            PairingSettingRecord(previous: null),
            null,
          ]) {
            await setting.setRecord(note);
            expect(await setting.record(), note);
          }
        });

        test('is left on by a root process that was killed, until it is put '
            'back', () async {
          await start(fastConfig());
          final hold = await setting.turnOn();
          await hold.inEffect;
          camera.endPairingSettingHold(restores: false);
          await hold.ended;
          await expectLater(
            hold.release(),
            settingFails(PairingSettingFailure.notRestored),
          );
          expect(await setting.value(), PairingSetting.on);
          await setting.putBack(const PairingSettingRecord(previous: null));
          expect(await setting.value(), isNull);
        });

        test('fails as the Mac is told to', () async {
          await start(fastConfig());
          camera.pairingSettingOutcome = FakePairingSettingOutcome.decline;
          await expectLater(
            setting.turnOn(),
            settingFails(PairingSettingFailure.declined),
          );
          expect(await setting.value(), isNull);

          camera.pairingSettingOutcome = FakePairingSettingOutcome.inUse;
          expect(await setting.isHeld(), isTrue);
          final refused = await setting.turnOn();
          await expectLater(
            refused.inEffect,
            settingFails(PairingSettingFailure.inUse),
          );
          await expectLater(
            refused.release(),
            settingFails(PairingSettingFailure.inUse),
          );
          expect(await setting.value(), isNull);

          camera.pairingSettingOutcome = FakePairingSettingOutcome.notInEffect;
          expect(await setting.isHeld(), isFalse);
          final hold = await setting.turnOn();
          await expectLater(
            hold.inEffect,
            settingFails(PairingSettingFailure.notInEffect),
          );
          await hold.release();
          expect(await setting.value(), isNull);

          camera.pairingSettingOutcome =
              FakePairingSettingOutcome.bluetoothStaysOff;
          final off = await setting.turnOn();
          await off.inEffect;
          expect(await transport.adapterState(), BleAdapterState.poweredOff);
          await off.release();
          await until(() => camera.adapterState == BleAdapterState.poweredOn);

          camera.pairingSettingOutcome = FakePairingSettingOutcome.notRestored;
          final stuck = await setting.turnOn();
          await expectLater(
            stuck.release(),
            settingFails(PairingSettingFailure.notRestored),
          );
          expect(await setting.value(), PairingSetting.on);
        });
      });
    });
  }
}
