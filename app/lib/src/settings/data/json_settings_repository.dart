import 'dart:io';

import 'package:grphoto/src/downloads/domain/save_destination.dart';
import 'package:grphoto/src/settings/domain/settings.dart';
import 'package:grphoto/src/shared/storage/json_file.dart';
import 'package:grphoto/src/shared/theme/app_theme.dart';

/// The settings in `settings.json` in the app data directory.
final class JsonSettingsRepository implements SettingsRepository {
  new(Directory dataDir, {required this._languageTags})
    : _file = JsonFile(File('${dataDir.path}/settings.json'));

  final JsonFile _file;

  /// The languages GR Photo is translated into.
  final Iterable<String> _languageTags;

  /// Named from when the choices were Flutter's `ThemeMode`; its values are
  /// the [AppTheme] names, so a choice saved then still loads.
  static const _themeKey = 'themeMode';
  static const _autoDisconnectKey = 'autoDisconnect';
  static const _connectWhenNearbyKey = 'connectWhenNearby';
  static const _shootModeKey = 'shootMode';
  static const _debugLoggingKey = 'debugLogging';

  /// Holds the language's BCP 47 tag (`de`, `zh-Hant`).
  static const _languageKey = 'language';
  static const _albumNameKey = 'albumName';
  static const _saveFolderKey = 'saveFolder';

  @override
  Future<Settings> load() async {
    final json = await _file.read();
    if (json == null) return const Settings();
    final connectWhenNearby = json[_connectWhenNearbyKey];
    final debugLogging = json[_debugLoggingKey];
    final albumName = json[_albumNameKey];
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
    );
  }

  /// The folder saved as [json]; null when it is not one.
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
    };
    return _file.save(() => snapshot);
  }

  @override
  Future<void> flush() => _file.flush();
}
