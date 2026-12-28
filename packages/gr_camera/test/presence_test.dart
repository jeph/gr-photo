import 'package:flutter_test/flutter_test.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:gr_fake_camera/gr_fake_camera.dart';

void main() {
  test('a camera gone since the last scan is not nearby in the next one, until '
      'it advertises again', () async {
    final camera = FakeGrCamera(
      config: const FakeCameraConfig(
        bonded: true,
        advertisingInterval: Duration(milliseconds: 5),
      ),
      media: syntheticMedia(),
    );
    addTearDown(camera.close);
    const forgetAfter = Duration(milliseconds: 100);
    final scanner = PresenceScanner(
      GrCameraEnvironment(
        ble: camera.transport,
        wifi: camera.wifi,
        trace: (_) {},
      ),
      forgetAfter: forgetAfter,
    );
    addTearDown(scanner.dispose);
    bool nearby() =>
        scanner.sighting(deviceId: 'another', serial: camera.config.serial) !=
        null;
    Future<void> seen() async {
      while (!nearby()) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }

    scanner.start();
    await seen();
    await scanner.stop();
    camera.inRange = false;
    await Future<void>.delayed(forgetAfter * 2);

    final told = <bool>[];
    scanner
      ..addListener(() => told.add(nearby()))
      ..start();
    expect(told, isNot(contains(true)));

    camera.inRange = true;
    await seen();
  });
}
