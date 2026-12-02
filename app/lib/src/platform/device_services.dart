import 'dart:io';

import 'package:flutter/services.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/src/debug/debug_log.dart';
import 'package:grphoto/src/platform/app_dirs.dart';
import 'package:grphoto/src/platform/background_downloads.dart';
import 'package:grphoto/src/platform/camera_wifi_service.dart';
import 'package:grphoto/src/platform/media_saver.dart';
import 'package:grphoto/src/platform/window_pose.dart';
import 'package:grphoto/src/services.dart';

/// Services for a real camera: the camera layer on the phone's Bluetooth
/// and Wi-Fi, downloads saved to the photo library. When [directHttpUri] is
/// set, talks directly to that HTTP endpoint without platform Wi-Fi or BLE.
Future<AppServices> buildDeviceServices({Uri? directHttpUri}) async {
  final dirs = await appDirectories();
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
    debugLogDir: await DebugLog.platformDirectory(),
    askBeforeWifiJoin: directHttpUri == null && Platform.isAndroid,
    windowPose: PlatformWindowPose(),
  );
}

/// The phone's name as the camera lists it under Paired Devices: the
/// user-set device name on Android, the generic model name on iOS, cleaned
/// up the way GR WORLD does (printable ASCII, at most 32 characters).
/// Falls back to 'GR Photo' when the platform gives nothing usable.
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

/// GR Photo's version name: `CFBundleShortVersionString` on iOS,
/// `versionName` on Android, both set from `flutter build --build-name`.
Future<String> appVersion({
  MethodChannel channel = const MethodChannel('io.jeph.grphoto/device'),
}) async => (await channel.invokeMethod<String>('version'))!;
