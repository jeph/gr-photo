import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/src/app/app_services.dart';
import 'package:grphoto/src/cameras/domain/cameras.dart';
import 'package:grphoto/src/connection/domain/camera_link.dart';
import 'package:grphoto/src/connection/domain/connection_controller.dart';
import 'package:grphoto/src/connection/domain/idle_disconnect.dart';
import 'package:grphoto/src/debug_log/data/debug_log.dart';
import 'package:grphoto/src/downloads/domain/download_engine.dart';
import 'package:grphoto/src/downloads/domain/save_destination.dart';
import 'package:grphoto/src/geotag/domain/geotag_controller.dart';
import 'package:grphoto/src/library/domain/library_model.dart';
import 'package:grphoto/src/library/presentation/library_scope.dart';
import 'package:grphoto/src/looks/domain/looks_store.dart';
import 'package:grphoto/src/settings/domain/settings.dart';
import 'package:grphoto/src/updates/presentation/app_updates.dart';

/// App-wide models, created once in `main` and reached through
/// [AppScope.of]. Widgets listen to the individual notifiers.
final class AppModels {
  new({
    required this.services,
    required this.settings,
    required this.cameras,
    required this.connection,
    required this.debugLog,
    required this.looks,
    required this.idle,
    required this.geotag,
    required this.downloads,
    required this.library,
  });

  static Future<AppModels> load(AppServices services) async {
    final settings = await SettingsController.load(services.dataDir);
    final cameras = await CameraStore.load(services.dataDir);
    final looks = await LooksStore.load(services.dataDir);
    final debugLog = await DebugLog.open(
      dir: services.debugLogDir,
      defaultEnabled: DebugLog.defaultEnabledFor(appFlavor),
      settings: settings,
    );
    // Every camera exchange from now on goes to the log.
    services.trace.target = debugLog.sink;
    // The native code logs only while the setting is on; tell it now and on
    // every change (the log also notifies when its size changes).
    var nativeLogging = debugLog.enabled;
    unawaited(services.camera.setNativeLogging(enabled: nativeLogging));
    debugLog.addListener(() {
      if (debugLog.enabled == nativeLogging) return;
      nativeLogging = debugLog.enabled;
      unawaited(services.camera.setNativeLogging(enabled: nativeLogging));
    });
    // A run that iOS ended while on a camera's Wi-Fi left the phone on it.
    await services.camera.forgetLeftoverWifi();
    final connection = ConnectionController(
      environment: services.camera,
      cameras: cameras,
      askBeforeWifiJoin: services.askBeforeWifiJoin,
      redialDelays: services.redialDelays,
    );
    final idle = IdleDisconnect(
      connection: connection,
      settings: settings,
      environment: services.camera,
      service: services.cameraWifi,
      continued: services.background.continued,
    );
    final geotag = await GeotagController.open(
      dataDir: services.dataDir,
      location: services.camera.location,
      connection: connection,
      cameras: cameras,
      settings: settings,
    );
    // One link for the app: the Library and the download engine see the
    // same camera library.
    final link = ConnectionLink(connection);
    final downloads = DownloadEngine(
      dataDir: services.dataDir,
      cacheDir: services.cacheDir,
      media: services.media,
      link: link,
      destination: () => settings.saveFolder ?? SaveToAlbum(_album(settings)),
      // Background geotagging: a photo the camera gave no location gets
      // one from the phone's history before it is saved.
      beforeSave: geotag.geotagger.tag,
    );
    final models = AppModels(
      services: services,
      settings: settings,
      cameras: cameras,
      connection: connection,
      debugLog: debugLog,
      looks: looks,
      idle: idle,
      geotag: geotag,
      downloads: downloads,
      library: _library(
        cacheDir: services.cacheDir,
        cameras: cameras,
        link: link,
        downloads: downloads,
        idle: idle,
      ),
    );
    await geotag.start();
    return models;
  }

  static LibraryContext _library({
    required Directory cacheDir,
    required CameraStore cameras,
    required ConnectionLink link,
    required DownloadEngine downloads,
    required IdleDisconnect idle,
  }) {
    final queue = RequestQueue();
    final images = CameraImages(cacheDir: cacheDir, link: link, queue: queue);
    final movies = MovieCache(cacheDir: cacheDir);
    return LibraryContext(
      idle: idle,
      link: link,
      model: LibraryModel(
        cacheDir: cacheDir,
        cameras: cameras,
        link: link,
        queue: queue,
        copies: LibraryCopies(
          images: images,
          movies: movies,
          downloads: downloads,
        ),
      ),
      images: images,
      movies: movies,
      engine: downloads,
    );
  }

  final AppServices services;

  // Keep the updater's Flutter routes out of store builds at compile time.
  static const standalone = appFlavor == 'standalone';
  late final AppUpdates? updates = AppUpdates.forBuild(appFlavor);

  final SettingsController settings;
  final CameraStore cameras;
  final ConnectionController connection;

  /// The app's debug log, camera traffic included, for bug reports
  /// (Settings).
  final DebugLog debugLog;

  /// The user's saved Image Control looks.
  final LooksStore looks;

  /// Leaves the camera's Wi-Fi after the app was not used for a while.
  final IdleDisconnect idle;

  /// Live and background geotagging, run without a screen too.
  final GeotagController geotag;

  /// The download queue, one engine for the app's lifetime so only it uses
  /// `downloads.json` and the job files: a save still running when the
  /// camera pages close finishes in it, and the queue carries on when they
  /// open again.
  final DownloadEngine downloads;

  /// The photo library album downloads are saved to while the user has
  /// picked no folder: the one they named, or this build's own.
  String get album => _album(settings);

  /// The current camera's photos, for the Library and the Cameras screen;
  /// its cached listing is read at start.
  final LibraryContext library;

  /// Lets screens know when another route covers them (the Cameras screen
  /// stops scanning then).
  final routes = RouteObserver<ModalRoute<void>>();

  /// Removes [serial]'s camera from the app with everything kept about it:
  /// its pairing, cached listing, images and movies, downloads waiting and
  /// the record of its files saved to the phone. The photos themselves
  /// stay where they were saved. Forgetting the current camera also ends
  /// its connection.
  Future<void> forgetCamera(String serial) => Future.wait([
    cameras.remove(serial),
    library.forgetCamera(serial),
    downloads.forgetCamera(serial),
  ]);
}

String _album(SettingsController settings) =>
    settings.albumName ?? DownloadEngine.albumFor(appFlavor);

class AppScope extends InheritedWidget {
  const new({required this.models, required super.child, super.key});

  final AppModels models;

  static AppModels of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<AppScope>()!.models;

  @override
  bool updateShouldNotify(AppScope oldWidget) => models != oldWidget.models;
}
