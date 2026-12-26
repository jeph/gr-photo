import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:grphoto/src/app/app.dart';
import 'package:grphoto/src/app/app_models.dart';
import 'package:grphoto/src/app/device_services.dart';
import 'package:grphoto/src/debug_log/data/debug_log.dart';
import 'package:grphoto/src/demo/demo_services.dart';
import 'package:grphoto/src/settings/presentation/bundled_licenses.dart';

/// `--dart-define=GR_DEMO=true` runs against the simulated camera, for the
/// emulator and for trying the app without a GR.
const _demo = bool.fromEnvironment('GR_DEMO');

/// `--dart-define=GR_DIRECT_HTTP=http://10.0.2.2:8080` connects directly to an
/// HTTP camera endpoint (such as a standalone local HTTP emulator) without
/// platform Wi-Fi joining or Bluetooth.
const _directHttp = String.fromEnvironment('GR_DIRECT_HTTP');

/// Everything runs inside [runWithDebugLog], so what the app prints lands in
/// the debug log once it is open (Settings, "Enable debug logging").
Future<void> main() async {
  DebugLog? log;
  await runWithDebugLog(() => log, () async {
    WidgetsFlutterBinding.ensureInitialized();
    LicenseRegistry.addLicense(bundledLicenses);
    final services = _demo
        ? await buildDemoServices()
        : await buildDeviceServices(
            directHttpUri: _directHttp.isEmpty ? null : Uri.parse(_directHttp),
          );
    final models = await AppModels.load(services);
    log = models.debugLog;
    PlatformDispatcher.instance.onError = models.debugLog.onUncaughtError;
    runApp(GrPhotoApp(models: models));
  });
}
