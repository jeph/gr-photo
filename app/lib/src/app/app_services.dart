import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/src/connection/domain/camera_wifi_service.dart';
import 'package:grphoto/src/debug_log/domain/trace_relay.dart';
import 'package:grphoto/src/downloads/domain/background_downloads.dart';
import 'package:grphoto/src/downloads/domain/media_saver.dart';
import 'package:grphoto/src/shared/window/desktop_window.dart';
import 'package:grphoto/src/shared/window/window_pose.dart';
import 'package:grphoto/src/updates/domain/app_updates.dart';

/// Everything that differs between the real device and the demo camera.
/// `AppModels.load` hands each model its part.
final class AppServices {
  new({
    required this.camera,
    required this.trace,
    required this.media,
    required this.background,
    required this.cameraWifi,
    required this.clientName,
    required this.appVersion,
    required this.dataDir,
    required this.cacheDir,
    required this.debugLogDir,
    this.redialDelays = const [
      Duration(seconds: 2),
      Duration(seconds: 5),
      Duration(seconds: 15),
    ],
    this.askBeforeWifiJoin = false,
    this.desktopWindow,
    this.updates,
    ValueListenable<WindowPose>? windowPose,
  }) : windowPose = windowPose ?? ValueNotifier(WindowPose.none);

  final GrCameraEnvironment camera;

  /// [WindowPose.none] on everything but a foldable iPhone.
  final ValueListenable<WindowPose> windowPose;

  /// Null on a phone (`usesDesktopLayout`).
  final DesktopWindow? desktopWindow;

  /// Null where a store updates the app.
  final AppUpdates? updates;

  /// The [GrCameraEnvironment]'s trace sink, pointed at the debug log by
  /// `AppModels.load`.
  final TraceRelay trace;
  final MediaSaver media;

  final BackgroundDownloads background;

  final CameraWifiService cameraWifi;

  /// Written to the camera's Paired Devices list during pairing.
  final String clientName;

  /// `AppInfo.version`.
  final String appVersion;

  /// Persistent app data (paired cameras, settings, download records).
  final Directory dataDir;

  /// Disposable data (thumbnails, partial downloads).
  final Directory cacheDir;

  final Directory debugLogDir;

  /// `ConnectionController.redialDelays`.
  final List<Duration> redialDelays;

  /// `ConnectionController.askBeforeWifiJoin`.
  final bool askBeforeWifiJoin;
}
