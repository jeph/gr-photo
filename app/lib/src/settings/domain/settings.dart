import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:grphoto/src/downloads/domain/save_destination.dart';
import 'package:grphoto/src/shared/theme/app_theme.dart';

/// How long the camera's Wi-Fi stays connected without use before the app
/// leaves it.
enum AutoDisconnect {
  oneMinute(Duration(minutes: 1)),
  fiveMinutes(Duration(minutes: 5)),
  tenMinutes(Duration(minutes: 10)),
  fifteenMinutes(Duration(minutes: 15)),
  never(null);

  new(this.after);

  /// Null for [never].
  final Duration? after;
}

/// The Shoot tab's two modes.
enum ShootMode {
  /// Shutter, self-timer and drive over Bluetooth alone.
  remote,

  /// The camera's picture over its Wi-Fi.
  liveView,
}

/// Characters an album name cannot hold. Android keeps the album as a
/// folder under `Pictures`, and MediaStore accepts only what a FAT file
/// name allows there; iOS takes any title, and gets the same names so a
/// name means the same on both.
final albumNameForbidden = RegExp(r'[/\\:*?"<>|\x00-\x1F\x7F]');

/// [name] as an album can be called: without [albumNameForbidden]
/// characters and without spaces or dots at either end. Android hides a
/// folder whose name starts with a dot from gallery apps, and a FAT name
/// cannot end in one. Empty when nothing of [name] is left.
String cleanAlbumName(String name) => name
    .replaceAll(albumNameForbidden, '')
    .replaceAll(RegExp(r'^[.\s]+|[.\s]+$'), '');

/// [name] cleaned ([cleanAlbumName]); null when nothing of it is left.
String? usableAlbumName(String name) {
  final cleaned = cleanAlbumName(name);
  return cleaned.isEmpty ? null : cleaned;
}

/// How wide the thumbnails of the desktop Library can be, in points.
const ({double min, double max}) thumbnailSizes = (min: 110, max: 300);

/// How high the rows of the desktop Library's gallery can be, in points.
const ({double min, double max}) galleryHeights = (min: 140, max: 400);

/// How the desktop Library shows its shots when it does not show one of them.
enum LibraryView {
  /// The thumbnails of [grid] beside the shot chosen.
  split,

  /// Thumbnails of one size, with their labels.
  grid,

  /// Whole photos, side by side.
  gallery,
}

/// Every setting at one moment, as [SettingsController] describes them.
@immutable
final class Settings {
  const new({
    this.theme = AppTheme.system,
    this.autoDisconnect = AutoDisconnect.fiveMinutes,
    this.connectWhenNearby = true,
    this.shootMode = ShootMode.remote,
    this.debugLogging,
    this.languageTag,
    this.albumName,
    this.saveFolder,
    this.thumbnailSize,
    this.libraryView,
    this.galleryHeight,
    this.shotDetailsShown,
    this.shotDetailsWidth,
    this.sidebarCollapsed,
    this.askBeforeOffline,
  });

  final AppTheme theme;
  final AutoDisconnect autoDisconnect;
  final bool connectWhenNearby;
  final ShootMode shootMode;
  final bool? debugLogging;
  final String? languageTag;
  final String? albumName;
  final SaveFolder? saveFolder;
  final double? thumbnailSize;
  final LibraryView? libraryView;
  final double? galleryHeight;
  final bool? shotDetailsShown;
  final double? shotDetailsWidth;
  final bool? sidebarCollapsed;
  final bool? askBeforeOffline;

  /// Settings that can be null are functions, so that they can be set to
  /// null.
  Settings copyWith({
    AppTheme? theme,
    AutoDisconnect? autoDisconnect,
    bool? connectWhenNearby,
    ShootMode? shootMode,
    bool? Function()? debugLogging,
    String? Function()? languageTag,
    String? Function()? albumName,
    SaveFolder? Function()? saveFolder,
    double? thumbnailSize,
    LibraryView? libraryView,
    double? galleryHeight,
    bool? shotDetailsShown,
    double? shotDetailsWidth,
    bool? sidebarCollapsed,
    bool? askBeforeOffline,
  }) => Settings(
    theme: theme ?? this.theme,
    autoDisconnect: autoDisconnect ?? this.autoDisconnect,
    connectWhenNearby: connectWhenNearby ?? this.connectWhenNearby,
    shootMode: shootMode ?? this.shootMode,
    debugLogging: debugLogging == null ? this.debugLogging : debugLogging(),
    languageTag: languageTag == null ? this.languageTag : languageTag(),
    albumName: albumName == null ? this.albumName : albumName(),
    saveFolder: saveFolder == null ? this.saveFolder : saveFolder(),
    thumbnailSize: thumbnailSize ?? this.thumbnailSize,
    libraryView: libraryView ?? this.libraryView,
    galleryHeight: galleryHeight ?? this.galleryHeight,
    shotDetailsShown: shotDetailsShown ?? this.shotDetailsShown,
    shotDetailsWidth: shotDetailsWidth ?? this.shotDetailsWidth,
    sidebarCollapsed: sidebarCollapsed ?? this.sidebarCollapsed,
    askBeforeOffline: askBeforeOffline ?? this.askBeforeOffline,
  );
}

abstract interface class SettingsRepository {
  /// The settings last saved. Never fails: a setting that cannot be read is
  /// as it starts.
  Future<Settings> load();

  /// Replaces what is kept with [settings], after the saves already asked
  /// for. The returned future fails when this save does, which is also
  /// reported in the debug log; later saves still run.
  Future<void> save(Settings settings);

  /// Completes when every save so far has finished; fails when the latest
  /// one did.
  Future<void> flush();
}

final class SettingsController extends ChangeNotifier {
  new _(this._repository, this._settings);

  static Future<SettingsController> load(SettingsRepository repository) async =>
      SettingsController._(repository, await repository.load());

  final SettingsRepository _repository;
  Settings _settings;

  AppTheme get theme => _settings.theme;

  /// Leave the camera's Wi-Fi after this long without use.
  AutoDisconnect get autoDisconnect => _settings.autoDisconnect;

  /// Connect to the camera used last when the app opens and the Cameras
  /// screen sees it nearby (`CamerasScreen.autoConnect`).
  bool get connectWhenNearby => _settings.connectWhenNearby;

  /// Shoot opens in the mode used last; the first time in Remote, which
  /// needs no Wi-Fi.
  ShootMode get shootMode => _settings.shootMode;

  /// Null until the user chooses, so the build's default (on in dev, off in
  /// prod) applies.
  bool? get debugLogging => _settings.debugLogging;

  /// The BCP 47 tag (`de`, `zh-Hant`) of the language the user chose; null
  /// follows the phone's languages.
  String? get languageTag => _settings.languageTag;

  /// The photo library album downloads are saved to; null for the build's
  /// own album (`DownloadEngine.albumFor`).
  String? get albumName => _settings.albumName;

  /// The folder downloads are saved to (`MediaSaver.pickFolder`); null
  /// saves to the photo library.
  SaveFolder? get saveFolder => _settings.saveFolder;

  /// The least width of a thumbnail in the desktop Library, within
  /// [thumbnailSizes].
  double get thumbnailSize => _settings.thumbnailSize ?? 164;

  LibraryView get libraryView => _settings.libraryView ?? LibraryView.split;

  /// About how high a row of the desktop Library's gallery is, within
  /// [galleryHeights].
  double get galleryHeight => _settings.galleryHeight ?? 240;

  /// The desktop Library shows the details of the chosen shots beside the
  /// grid.
  bool get shotDetailsShown => _settings.shotDetailsShown ?? true;

  /// How wide those details are, in points, as the user dragged them; null
  /// until then. The page may have less room for them.
  double? get shotDetailsWidth => _settings.shotDetailsWidth;

  /// The user made the desktop window's sidebar a rail of icons, which it is
  /// in a narrow window anyway.
  bool get sidebarCollapsed => _settings.sidebarCollapsed ?? false;

  /// Ask before joining the camera's Wi-Fi takes a computer offline
  /// (`ConnectionController.offlineQuestion`).
  bool get askBeforeOffline => _settings.askBeforeOffline ?? true;

  set theme(AppTheme v) => _update(_settings.copyWith(theme: v));
  set autoDisconnect(AutoDisconnect v) =>
      _update(_settings.copyWith(autoDisconnect: v));
  set connectWhenNearby(bool v) =>
      _update(_settings.copyWith(connectWhenNearby: v));
  set shootMode(ShootMode v) => _update(_settings.copyWith(shootMode: v));
  set debugLogging(bool? v) =>
      _update(_settings.copyWith(debugLogging: () => v));
  set languageTag(String? v) =>
      _update(_settings.copyWith(languageTag: () => v));

  /// Kept as an album can be called ([usableAlbumName]).
  set albumName(String? v) => _update(
    _settings.copyWith(albumName: () => v == null ? null : usableAlbumName(v)),
  );
  set saveFolder(SaveFolder? v) =>
      _update(_settings.copyWith(saveFolder: () => v));

  set thumbnailSize(double v) => _update(
    _settings.copyWith(
      thumbnailSize: v.clamp(thumbnailSizes.min, thumbnailSizes.max),
    ),
  );
  set libraryView(LibraryView v) => _update(_settings.copyWith(libraryView: v));
  set galleryHeight(double v) => _update(
    _settings.copyWith(
      galleryHeight: v.clamp(galleryHeights.min, galleryHeights.max),
    ),
  );
  set shotDetailsShown(bool v) =>
      _update(_settings.copyWith(shotDetailsShown: v));
  set shotDetailsWidth(double? v) =>
      _update(_settings.copyWith(shotDetailsWidth: v));
  set sidebarCollapsed(bool v) =>
      _update(_settings.copyWith(sidebarCollapsed: v));
  set askBeforeOffline(bool v) =>
      _update(_settings.copyWith(askBeforeOffline: v));

  /// Applies [changed] at once and saves every setting; a failed write goes
  /// to the debug log, and the next change writes every setting again.
  void _update(Settings changed) {
    _settings = changed;
    notifyListeners();
    unawaited(_repository.save(_settings));
  }

  /// Completes when every change so far is on disk; fails when the latest
  /// write did.
  Future<void> flush() => _repository.flush();
}
