import 'dart:io';

import 'package:flutter/services.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:gr_fake_camera/gr_fake_camera.dart';
import 'package:grphoto/src/app/app_services.dart';
import 'package:grphoto/src/cameras/data/json_camera_repository.dart';
import 'package:grphoto/src/demo/simulated_camera_services.dart';

/// Services backed by a simulated GR IV (`--dart-define=GR_DEMO=true`).
///
/// The camera starts off, so connecting shows the wake step. On the first
/// run nothing is paired: when the pairing screen scans, the simulated user
/// turns the camera on and opens Execute Pairing, and presses OK two
/// seconds into the bonding. Later runs find the bond in place (a phone
/// keeps it across launches). Demo data lives in its own `demo/` folders
/// so demo and real cameras never mix.
///
/// The phone's location is the real one ([devicePhoneLocation]), so
/// geotagging can be tried with its permission prompts.
Future<AppServices> buildDemoServices() async {
  final dirs = await simulatedCameraDirectories('demo');
  final deviceId = const FakeCameraConfig().deviceId;
  final saved = await JsonCameraRepository(dirs.data).load();
  final bonded = saved.any((c) => c.paired.deviceId == deviceId);
  final now = DateTime.now();

  final camera = FakeGrCamera(
    config: FakeCameraConfig(
      poweredOn: false,
      bonded: bonded,
      openExecutePairingOnScan: true,
      autoConfirmPairing: const Duration(seconds: 2),
      approvalDelay: const Duration(seconds: 2),
      bluetoothRestart: const Duration(seconds: 2),
      photos: FakePhoto.defaultCard(
        lastDay: DateTime(now.year, now.month, now.day - 1),
        videoLengths: const [demoClipLength],
      ),
      advertisingInterval: const Duration(milliseconds: 200),
      connectDelay: const Duration(milliseconds: 400),
      bleLatency: const Duration(milliseconds: 25),
      wakeDelay: const Duration(seconds: 3),
      wlanOnDelay: const Duration(seconds: 2),
      joinDelay: const Duration(milliseconds: 2500),
      httpLatency: const Duration(milliseconds: 120),
      downloadBytesPerSecond: 400 * 1024,
    ),
    media: demoMedia(_asset),
  );
  await camera.startHttp();

  return await simulatedCameraServices(
    camera: (trace) => GrCameraEnvironment(
      ble: camera.transport,
      wifi: camera.wifi,
      trace: trace,
      httpFactory: camera.httpClient,
      pairingSetting: Platform.isMacOS ? camera.pairingSetting : null,
      location: devicePhoneLocation(trace: trace),
      computerNetworkChanges: camera.computerNetworkChanges,
    ),
    dirs: dirs,
  );
}

Future<Uint8List> _asset(String name) async {
  final data = await rootBundle.load('assets/demo/$name');
  return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
}
