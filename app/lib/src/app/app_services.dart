import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/src/connection/domain/camera_wifi_service.dart';
import 'package:grphoto/src/debug_log/domain/trace_relay.dart';
import 'package:grphoto/src/downloads/domain/background_downloads.dart';
import 'package:grphoto/src/downloads/domain/media_saver.dart';
import 'package:grphoto/src/shared/window/window_pose.dart';

/// Everything that differs between the real device and the demo camera,
/// built once at start-up. `AppModels.load` hands each model its part.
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
    this.isDemo = false,
    ValueListenable<WindowPose>? windowPose,
  }) : windowPose = windowPose ?? ValueNotifier(WindowPose.none);

  /// The camera layer: Bluetooth, the camera's Wi-Fi and its tracing.
  final GrCameraEnvironment camera;

  /// The vertical bar and the fold of the app's window on a foldable
  /// iPhone; [WindowPose.none] everywhere else.
  final ValueListenable<WindowPose> windowPose;

  /// The [GrCameraEnvironment]'s trace sink, pointed at the debug log by
  /// `AppModels.load`.
  final TraceRelay trace;
  final MediaSaver media;

  /// Downloads while GR Photo is not in front (`DownloadBackground`).
  final BackgroundDownloads background;

  /// Keeps the app running on a camera's Wi-Fi (`IdleDisconnect`).
  final CameraWifiService cameraWifi;

  /// Written to the camera's Paired Devices list during pairing.
  final String clientName;

  /// GR Photo's version as the App Store and the releases list it
  /// (`0.0.N`, from `flutter build --build-name`), shown at the bottom of
  /// Settings.
  final String appVersion;

  /// Persistent app data (paired cameras, settings, download records).
  final Directory dataDir;

  /// Disposable data (thumbnails, partial downloads).
  final Directory cacheDir;

  /// Where the debug log keeps its trace files.
  final Directory debugLogDir;

  /// `ConnectionController.redialDelays`.
  final List<Duration> redialDelays;

  /// `ConnectionController.askBeforeWifiJoin`.
  final bool askBeforeWifiJoin;

  /// Running against the simulated camera.
  final bool isDemo;
}
