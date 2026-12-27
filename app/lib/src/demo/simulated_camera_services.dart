import 'dart:io';

import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/src/app/app_dirs.dart';
import 'package:grphoto/src/app/app_services.dart';
import 'package:grphoto/src/app/device_services.dart';
import 'package:grphoto/src/connection/data/camera_wifi_service.dart';
import 'package:grphoto/src/debug_log/domain/trace_relay.dart';
import 'package:grphoto/src/downloads/data/background_downloads.dart';
import 'package:grphoto/src/downloads/data/media_saver.dart';
import 'package:grphoto/src/shared/window/desktop_layout.dart';
import 'package:grphoto/src/shared/window/desktop_window.dart';
import 'package:grphoto/src/shared/window/window_pose.dart';

/// The app's data and cache folders called [name], created when missing.
/// Each kind of simulated camera has its own, so none mixes with another or
/// with real cameras.
Future<({Directory data, Directory cache})> simulatedCameraDirectories(
  String name,
) async {
  final dirs = await appDirectories();
  final data = Directory('${dirs.data.path}/$name');
  final cache = Directory('${dirs.cache.path}/$name');
  await data.create(recursive: true);
  await cache.create(recursive: true);
  return (data: data, cache: cache);
}

/// The phone's own services around the simulated camera that [camera]
/// returns, which sends its trace to the debug log.
Future<AppServices> simulatedCameraServices({
  required GrCameraEnvironment Function(TraceSink trace) camera,
  required ({Directory data, Directory cache}) dirs,
}) async {
  final trace = TraceRelay();
  return AppServices(
    camera: camera(trace.call),
    trace: trace,
    media: PlatformMediaSaver(),
    background: PlatformBackgroundDownloads(),
    cameraWifi: PlatformCameraWifiService(),
    clientName: 'GR Photo',
    appVersion: await appVersion(),
    dataDir: dirs.data,
    cacheDir: dirs.cache,
    debugLogDir: Directory('${dirs.data.path}/debug-log'),
    // As with a real camera, so a simulated one shows the same first join.
    askBeforeWifiJoin: Platform.isAndroid,
    windowPose: PlatformWindowPose(),
    desktopWindow: usesDesktopLayout ? PlatformDesktopWindow() : null,
  );
}
