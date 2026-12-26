import 'package:grphoto/src/app/device_services.dart';
import 'package:grphoto/src/app/run_app.dart';
import 'package:grphoto/src/demo/demo_services.dart';

/// `--dart-define=GR_DEMO=true` runs against the simulated camera, for the
/// emulator and for trying the app without a GR.
const _demo = bool.fromEnvironment('GR_DEMO');

/// `--dart-define=GR_DIRECT_HTTP=http://10.0.2.2:8080` connects directly to an
/// HTTP camera endpoint (such as a standalone local HTTP emulator) without
/// platform Wi-Fi joining or Bluetooth.
const _directHttp = String.fromEnvironment('GR_DIRECT_HTTP');

Future<void> main() => runGrPhoto(
  () => _demo
      ? buildDemoServices()
      : buildDeviceServices(
          directHttpUri: _directHttp.isEmpty ? null : Uri.parse(_directHttp),
        ),
);
