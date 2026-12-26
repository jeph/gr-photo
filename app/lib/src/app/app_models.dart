import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/src/app/app_services.dart';
import 'package:grphoto/src/cameras/data/json_camera_repository.dart';
import 'package:grphoto/src/cameras/domain/camera_store.dart';
import 'package:grphoto/src/cameras/domain/forget_camera.dart';
import 'package:grphoto/src/connection/domain/camera_link.dart';
import 'package:grphoto/src/connection/domain/connection_controller.dart';
import 'package:grphoto/src/connection/domain/idle_disconnect.dart';
import 'package:grphoto/src/connection/presentation/camera_wifi_notice.dart';
import 'package:grphoto/src/connection/presentation/idle_input.dart';
import 'package:grphoto/src/debug_log/data/file_debug_log.dart';
import 'package:grphoto/src/debug_log/domain/debug_log.dart';
import 'package:grphoto/src/downloads/data/cache_download_staging.dart';
import 'package:grphoto/src/downloads/data/json_download_repository.dart';
import 'package:grphoto/src/downloads/domain/download_engine.dart';
import 'package:grphoto/src/downloads/domain/save_destination.dart';
import 'package:grphoto/src/geotag/data/exif_photo_location.dart';
import 'package:grphoto/src/geotag/data/file_location_history.dart';
import 'package:grphoto/src/geotag/domain/geotag_controller.dart';
import 'package:grphoto/src/geotag/presentation/localized_geotag_notice.dart';
import 'package:grphoto/src/library/data/json_listing_repository.dart';
import 'package:grphoto/src/library/domain/library_model.dart';
import 'package:grphoto/src/library/presentation/library_context.dart';
import 'package:grphoto/src/looks/data/json_look_repository.dart';
import 'package:grphoto/src/looks/domain/looks_store.dart';
import 'package:grphoto/src/settings/data/json_settings_repository.dart';
import 'package:grphoto/src/settings/domain/download_album.dart';
import 'package:grphoto/src/settings/domain/settings.dart';
import 'package:grphoto/src/settings/presentation/settings_l10n.dart';
import 'package:grphoto/src/updates/data/platform_app_updater.dart';
import 'package:grphoto/src/updates/domain/app_updates.dart';

/// App-wide models, created once in `main` and reached through
/// `Provided.of`. Widgets listen to the individual notifiers.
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
    required this.downloadAlbum,
    required this.forgetCamera,
  });

  static Future<AppModels> load(AppServices services) async {
    final settings = await SettingsController.load(
      JsonSettingsRepository(services.dataDir, languageTags: appLanguages.keys),
    );
    final cameras = await CameraStore.load(
      JsonCameraRepository(services.dataDir),
    );
    final looks = await LooksStore.load(JsonLookRepository(services.dataDir));
    final debugLog = await FileDebugLog.open(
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
      noticeText: cameraWifiNoticeText(settings),
      continued: services.background.continued,
    );
    final geotag = GeotagController(
      connection: connection,
      cameras: cameras,
      settings: settings,
      history: await FileLocationHistory.open(
        Directory('${services.dataDir.path}/location-history'),
      ),
      photos: const ExifPhotoLocation(),
      location: services.camera.location,
      noticeText: LocalizedGeotagNotice(settings),
    );
    // One link for the app: the Library and the download engine see the
    // same camera library.
    final link = ConnectionLink(connection);
    final downloadAlbum = DownloadAlbum(
      settings: settings,
      buildAlbum: DownloadEngine.albumFor(appFlavor),
    );
    final downloads = DownloadEngine(
      repository: JsonDownloadRepository(services.dataDir),
      staging: CacheDownloadStaging(services.cacheDir),
      media: services.media,
      link: link,
      destination: () => settings.saveFolder ?? SaveToAlbum(downloadAlbum.name),
      // Background geotagging: a photo the camera gave no location gets
      // one from the phone's history before it is saved.
      beforeSave: geotag.geotagger.tag,
    );
    final library = _library(
      cacheDir: services.cacheDir,
      cameras: cameras,
      link: link,
      downloads: downloads,
      idle: idle,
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
      library: library,
      downloadAlbum: downloadAlbum,
      forgetCamera: ForgetCamera(
        cameras: cameras,
        others: [library.forgetCamera, downloads.forgetCamera],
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
        listings: JsonListingRepository(cacheDir),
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

  late final AppUpdates? updates = AppUpdates.forBuild(
    appFlavor,
    const PlatformAppUpdater(),
  );

  final SettingsController settings;
  final CameraStore cameras;
  final ConnectionController connection;

  /// The app's debug log, camera traffic included, for bug reports
  /// (Settings).
  final FileDebugLog debugLog;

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

  final DownloadAlbum downloadAlbum;

  /// The album [downloadAlbum] names now.
  String get album => downloadAlbum.name;

  /// The current camera's photos, for the Library and the Cameras screen;
  /// its cached listing is read at start.
  final LibraryContext library;

  /// The one observer of the app's Navigator that [idle] hears from.
  late final idleObserver = IdleNavigatorObserver(idle);

  /// Lets screens know when another route covers them (the Cameras screen
  /// stops scanning then).
  final routes = RouteObserver<ModalRoute<void>>();

  /// Removes a camera from the app with everything kept about it, the
  /// library's copies of its files and its downloads included.
  final ForgetCamera forgetCamera;
}
