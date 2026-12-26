import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:grphoto/src/app/app.dart';
import 'package:grphoto/src/app/app_models.dart';
import 'package:grphoto/src/app/app_services.dart';
import 'package:grphoto/src/debug_log/domain/debug_log.dart';
import 'package:grphoto/src/settings/presentation/bundled_licenses.dart';

/// Runs the app on the services [buildServices] makes.
///
/// Everything runs inside [runWithDebugLog], so what the app prints lands in
/// the debug log once it is open (Settings, "Enable debug logging").
Future<void> runGrPhoto(Future<AppServices> Function() buildServices) async {
  DebugLog? log;
  await runWithDebugLog(() => log, () async {
    WidgetsFlutterBinding.ensureInitialized();
    LicenseRegistry.addLicense(bundledLicenses);
    final models = await AppModels.load(await buildServices());
    log = models.debugLog;
    PlatformDispatcher.instance.onError = models.debugLog.onUncaughtError;
    runApp(GrPhotoApp(models: models));
  });
}
