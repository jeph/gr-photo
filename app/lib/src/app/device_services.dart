import 'dart:io';

import 'package:flutter/services.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/src/app/app_dirs.dart';
import 'package:grphoto/src/app/app_services.dart';
import 'package:grphoto/src/connection/data/camera_wifi_service.dart';
import 'package:grphoto/src/debug_log/data/file_debug_log.dart';
import 'package:grphoto/src/debug_log/domain/trace_relay.dart';
import 'package:grphoto/src/downloads/data/background_downloads.dart';
import 'package:grphoto/src/downloads/data/media_saver.dart';
import 'package:grphoto/src/map/data/old_map_cache.dart';
import 'package:grphoto/src/shared/window/desktop_layout.dart';
import 'package:grphoto/src/shared/window/desktop_window.dart';
import 'package:grphoto/src/shared/window/window_pose.dart';
import 'package:grphoto/src/updates/data/platform_app_updater.dart';
import 'package:grphoto/src/updates/domain/app_updates.dart';
import 'package:grphoto/src/updates/presentation/update_screen.dart';

/// Services for a real camera. With [directHttpUri], talks directly to that
/// HTTP endpoint without platform Wi-Fi or BLE.
Future<AppServices> buildDeviceServices({Uri? directHttpUri}) async {
  final dirs = await appDirectories();
  await deleteOldMapCache(dirs.data);
  final trace = TraceRelay();
  final camera = directHttpUri != null
      ? GrCameraEnvironment.directHttp(uri: directHttpUri, trace: trace.call)
      : GrCameraEnvironment.device(trace: trace.call);
  return AppServices(
    camera: camera,
    trace: trace,
    media: PlatformMediaSaver(),
    background: PlatformBackgroundDownloads(),
    cameraWifi: PlatformCameraWifiService(),
    clientName: await deviceClientName(),
    appVersion: await appVersion(),
    dataDir: dirs.data,
    cacheDir: dirs.cache,
    debugLogDir: await FileDebugLog.platformDirectory(),
    askBeforeWifiJoin: directHttpUri == null && Platform.isAndroid,
    windowPose: PlatformWindowPose(),
    desktopWindow: usesDesktopLayout ? PlatformDesktopWindow() : null,
    // The compiler knows both, so the store builds leave the updater out.
    updates: offersUpdates || Platform.isMacOS
        ? AppUpdates.forBuild(appFlavor, const PlatformAppUpdater())
        : null,
  );
}

/// The phone's name as the camera lists it under Paired Devices: the
/// user-set device name on Android, the generic model name on iOS, "Mac" on
/// macOS, cleaned up the way GR WORLD does (printable ASCII, at most 32
/// characters). Falls back to 'GR Photo' when the platform gives nothing
/// usable.
Future<String> deviceClientName({
  MethodChannel channel = const MethodChannel('io.jeph.grphoto/device'),
}) async {
  const fallback = 'GR Photo';
  String? name;
  try {
    name = await channel.invokeMethod<String>('name');
  } on PlatformException {
    return fallback;
  } on MissingPluginException {
    return fallback;
  }
  if (name == null || name.trim().isEmpty) return fallback;
  final clean = pairedDeviceName(name);
  return clean == 'Unknown' ? fallback : clean;
}

/// GR Photo's version name: `CFBundleShortVersionString` on iOS and macOS,
/// `versionName` on Android, both set from `flutter build --build-name`.
Future<String> appVersion({
  MethodChannel channel = const MethodChannel('io.jeph.grphoto/device'),
}) async => (await channel.invokeMethod<String>('version'))!;
