import 'package:grphoto/src/app/device_services.dart';
import 'package:grphoto/src/app/run_app.dart';
import 'package:grphoto/src/demo/demo_services.dart';
import 'package:grphoto/src/demo/virtual_camera_services.dart';

/// `--dart-define=GR_VIRTUAL_CAMERA=ws://10.0.2.2:8090` runs against the
/// virtual camera program (`packages/gr_fake_camera`) at that address.
const _virtualCamera = String.fromEnvironment('GR_VIRTUAL_CAMERA');

/// `--dart-define=GR_DEMO=true` runs against the simulated camera.
const _demo = bool.fromEnvironment('GR_DEMO');

/// `--dart-define=GR_DIRECT_HTTP=http://10.0.2.2:8080` connects directly to an
/// HTTP camera endpoint (such as a local emulator) without joining Wi-Fi or
/// Bluetooth.
const _directHttp = String.fromEnvironment('GR_DIRECT_HTTP');

Future<void> main() => runGrPhoto(
  () => const bool.hasEnvironment('GR_VIRTUAL_CAMERA')
      ? buildVirtualCameraServices(Uri.parse(_virtualCamera))
      : _demo
      ? buildDemoServices()
      : buildDeviceServices(
          directHttpUri: _directHttp.isEmpty ? null : Uri.parse(_directHttp),
        ),
);
