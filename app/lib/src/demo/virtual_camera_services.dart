import 'dart:io';

import 'package:gr_camera/gr_camera.dart';
import 'package:gr_fake_camera/gr_fake_camera.dart';
import 'package:grphoto/src/app/app_services.dart';
import 'package:grphoto/src/demo/simulated_camera_services.dart';

/// Services backed by the virtual camera program at [link]
/// (`--dart-define=GR_VIRTUAL_CAMERA=ws://10.0.2.2:8090`). Throws when the
/// program isn't running.
///
/// The phone's location is the real one, as in demo mode.
Future<AppServices> buildVirtualCameraServices(Uri link) async {
  final camera = await RemoteFakeCamera.connect(link);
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
    dirs: await simulatedCameraDirectories('virtual-camera'),
  );
}
