import 'dart:io';

import 'package:grphoto/src/downloads/domain/save_destination.dart';
import 'package:grphoto/src/settings/domain/settings.dart';
import 'package:grphoto/src/shared/storage/json_file.dart';
import 'package:grphoto/src/shared/theme/app_theme.dart';

final class JsonSettingsRepository implements SettingsRepository {
  new(Directory dataDir, {required this._languageTags})
    : _file = JsonFile(File('${dataDir.path}/settings.json'));

  final JsonFile _file;

  /// BCP 47 tags of the languages GR Photo is translated into.
  final Iterable<String> _languageTags;

  /// Holds an [AppTheme] name. Older versions saved Flutter's `ThemeMode`
  /// names here, which are the same.
  static const _themeKey = 'themeMode';
  static const _autoDisconnectKey = 'autoDisconnect';
  static const _connectWhenNearbyKey = 'connectWhenNearby';
  static const _shootModeKey = 'shootMode';
  static const _debugLoggingKey = 'debugLogging';

  /// Holds the language's BCP 47 tag (`de`, `zh-Hant`).
  static const _languageKey = 'language';
  static const _albumNameKey = 'albumName';
  static const _saveFolderKey = 'saveFolder';
  static const _thumbnailSizeKey = 'thumbnailSize';
  static const _libraryViewKey = 'libraryView';
  static const _galleryHeightKey = 'galleryHeight';
  static const _shotDetailsShownKey = 'shotDetailsShown';
  static const _shotDetailsWidthKey = 'shotDetailsWidth';
  static const _sidebarCollapsedKey = 'sidebarCollapsed';
  static const _askBeforeOfflineKey = 'askBeforeOffline';

  @override
  Future<Settings> load() async {
    final json = await _file.read();
    if (json == null) return const Settings();
    final connectWhenNearby = json[_connectWhenNearbyKey];
    final debugLogging = json[_debugLoggingKey];
    final albumName = json[_albumNameKey];
    final thumbnailSize = json[_thumbnailSizeKey];
    final galleryHeight = json[_galleryHeightKey];
    final shotDetailsShown = json[_shotDetailsShownKey];
    final shotDetailsWidth = json[_shotDetailsWidthKey];
    final sidebarCollapsed = json[_sidebarCollapsedKey];
    final askBeforeOffline = json[_askBeforeOfflineKey];
    return const Settings().copyWith(
      theme: AppTheme.values.asNameMap()[json[_themeKey]],
      autoDisconnect: AutoDisconnect.values
          .asNameMap()[json[_autoDisconnectKey]],
      connectWhenNearby: connectWhenNearby is bool ? connectWhenNearby : null,
      shootMode: ShootMode.values.asNameMap()[json[_shootModeKey]],
      debugLogging: () => debugLogging is bool ? debugLogging : null,
      // A language GR Photo is no longer translated into follows the phone.
      languageTag: () =>
          _languageTags.where((tag) => tag == json[_languageKey]).firstOrNull,
      albumName: () => albumName is String ? usableAlbumName(albumName) : null,
      saveFolder: () => _savedFolder(json[_saveFolderKey]),
      thumbnailSize: thumbnailSize is num
          ? thumbnailSize
                .clamp(thumbnailSizes.min, thumbnailSizes.max)
                .toDouble()
          : null,
      libraryView: LibraryView.values.asNameMap()[json[_libraryViewKey]],
      galleryHeight: galleryHeight is num
          ? galleryHeight
                .clamp(galleryHeights.min, galleryHeights.max)
                .toDouble()
          : null,
      shotDetailsShown: shotDetailsShown is bool ? shotDetailsShown : null,
      shotDetailsWidth: shotDetailsWidth is num
          ? shotDetailsWidth.toDouble()
          : null,
      sidebarCollapsed: sidebarCollapsed is bool ? sidebarCollapsed : null,
      askBeforeOffline: askBeforeOffline is bool ? askBeforeOffline : null,
    );
  }

  static SaveFolder? _savedFolder(Object? json) => switch (json) {
    {'id': final String id, 'name': final String name} => SaveFolder(
      id: id,
      name: name,
    ),
    _ => null,
  };

  @override
  Future<void> save(Settings settings) {
    final snapshot = {
      _themeKey: settings.theme.name,
      _autoDisconnectKey: settings.autoDisconnect.name,
      _connectWhenNearbyKey: settings.connectWhenNearby,
      _shootModeKey: settings.shootMode.name,
      _debugLoggingKey: ?settings.debugLogging,
      _languageKey: ?settings.languageTag,
      _albumNameKey: ?settings.albumName,
      if (settings.saveFolder case SaveFolder(:final id, :final name))
        _saveFolderKey: {'id': id, 'name': name},
      _thumbnailSizeKey: ?settings.thumbnailSize,
      _libraryViewKey: ?settings.libraryView?.name,
      _galleryHeightKey: ?settings.galleryHeight,
      _shotDetailsShownKey: ?settings.shotDetailsShown,
      _shotDetailsWidthKey: ?settings.shotDetailsWidth,
      _sidebarCollapsedKey: ?settings.sidebarCollapsed,
      _askBeforeOfflineKey: ?settings.askBeforeOffline,
    };
    return _file.save(() => snapshot);
  }

  @override
  Future<void> flush() => _file.flush();
}
