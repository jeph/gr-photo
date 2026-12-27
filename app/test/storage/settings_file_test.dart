import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:grphoto/src/downloads/domain/save_destination.dart';
import 'package:grphoto/src/settings/domain/settings.dart';
import 'package:grphoto/src/settings/presentation/settings_l10n.dart';
import 'package:grphoto/src/shared/theme/app_theme.dart';

import 'saved_files.dart';

/// Every setting, none as it starts.
const Map<String, Object?> _all = {
  // Named from when the choices were Flutter's ThemeMode.
  'themeMode': 'darkroom',
  'autoDisconnect': 'tenMinutes',
  'connectWhenNearby': false,
  'shootMode': 'liveView',
  'debugLogging': false,
  'language': 'zh-Hant',
  'albumName': 'Tokyo 2026',
  'saveFolder': {'id': 'content://folder/1', 'name': 'Imports'},
  'thumbnailSize': 220.5,
  'libraryView': 'gallery',
  'galleryHeight': 310.5,
  'shotDetailsShown': false,
  'sidebarCollapsed': true,
  'askBeforeOffline': false,
};

/// What is written when a setting is changed and the others never were.
const Map<String, Object?> _untouched = {
  'themeMode': 'system',
  'autoDisconnect': 'fiveMinutes',
  'connectWhenNearby': true,
  'shootMode': 'remote',
};

const Map<String, AppTheme> _themes = {
  'system': AppTheme.system,
  'light': AppTheme.light,
  'dark': AppTheme.dark,
  'darkroom': AppTheme.darkroom,
  'paper': AppTheme.paper,
  'cyanotype': AppTheme.cyanotype,
};

const Map<String, AutoDisconnect> _autoDisconnects = {
  'oneMinute': AutoDisconnect.oneMinute,
  'fiveMinutes': AutoDisconnect.fiveMinutes,
  'tenMinutes': AutoDisconnect.tenMinutes,
  'fifteenMinutes': AutoDisconnect.fifteenMinutes,
  'never': AutoDisconnect.never,
};

const Map<String, ShootMode> _shootModes = {
  'remote': ShootMode.remote,
  'liveView': ShootMode.liveView,
};

const Map<String, Locale> _languages = {
  'en': Locale('en'),
  'fr': Locale('fr'),
  'de': Locale('de'),
  'es': Locale('es'),
  'pt': Locale('pt'),
  'it': Locale('it'),
  'nl': Locale('nl'),
  'da': Locale('da'),
  'sv': Locale('sv'),
  'fi': Locale('fi'),
  'pl': Locale('pl'),
  'cs': Locale('cs'),
  'hu': Locale('hu'),
  'tr': Locale('tr'),
  'el': Locale('el'),
  'ru': Locale('ru'),
  'th': Locale('th'),
  'ko': Locale('ko'),
  'zh': Locale('zh'),
  'zh-Hant': Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
  'ja': Locale('ja'),
};

void _expectDefaults(SettingsController settings) {
  expect(settings.theme, AppTheme.system);
  expect(settings.autoDisconnect, AutoDisconnect.fiveMinutes);
  expect(settings.connectWhenNearby, isTrue);
  expect(settings.shootMode, ShootMode.remote);
  expect(settings.debugLogging, isNull);
  expect(settings.language, isNull);
  expect(settings.albumName, isNull);
  expect(settings.saveFolder, isNull);
  expect(settings.thumbnailSize, 164);
  expect(settings.libraryView, LibraryView.split);
  expect(settings.galleryHeight, 240);
  expect(settings.shotDetailsShown, isTrue);
  expect(settings.sidebarCollapsed, isFalse);
  expect(settings.askBeforeOffline, isTrue);
}

void main() {
  late SavedFiles files;

  setUp(() async => files = await SavedFiles.create());

  Future<Object?> saved() => files.readJson('data/settings.json');

  test('settings.json loads every setting, and a change writes them all '
      'back', () async {
    await files.writeJson('data/settings.json', _all);
    final app = await files.start();
    final settings = app.models.settings;
    expect(settings.theme, AppTheme.darkroom);
    expect(settings.autoDisconnect, AutoDisconnect.tenMinutes);
    expect(settings.connectWhenNearby, isFalse);
    expect(settings.shootMode, ShootMode.liveView);
    expect(settings.debugLogging, isFalse);
    expect(settings.language, _languages['zh-Hant']);
    expect(settings.albumName, 'Tokyo 2026');
    expect(settings.saveFolder?.id, 'content://folder/1');
    expect(settings.saveFolder?.name, 'Imports');
    expect(settings.thumbnailSize, 220.5);
    expect(settings.libraryView, LibraryView.gallery);
    expect(settings.galleryHeight, 310.5);
    expect(settings.shotDetailsShown, isFalse);
    expect(settings.sidebarCollapsed, isTrue);
    expect(settings.askBeforeOffline, isFalse);

    settings.theme = AppTheme.paper;
    await settings.flush();
    expect(await saved(), {..._all, 'themeMode': 'paper'});
  });

  test('without settings.json every setting is as it starts, and each choice '
      'is written under its own key', () async {
    final app = await files.start();
    final settings = app.models.settings;
    _expectDefaults(settings);
    expect(files.file('data/settings.json').existsSync(), isFalse);

    settings.theme = AppTheme.system;
    await settings.flush();
    expect(await saved(), _untouched);

    settings
      ..theme = AppTheme.darkroom
      ..autoDisconnect = AutoDisconnect.tenMinutes
      ..connectWhenNearby = false
      ..shootMode = ShootMode.liveView
      ..debugLogging = false
      ..language = _languages['zh-Hant']
      ..albumName = 'Tokyo 2026'
      ..saveFolder = const SaveFolder(id: 'content://folder/1', name: 'Imports')
      ..thumbnailSize = 220.5
      ..libraryView = LibraryView.gallery
      ..galleryHeight = 310.5
      ..shotDetailsShown = false
      ..sidebarCollapsed = true
      ..askBeforeOffline = false;
    await settings.flush();
    expect(await saved(), _all);

    // What the user takes back is left out, not written as null.
    settings
      ..debugLogging = null
      ..language = null
      ..albumName = null
      ..saveFolder = null;
    await settings.flush();
    expect(await saved(), {
      'themeMode': 'darkroom',
      'autoDisconnect': 'tenMinutes',
      'connectWhenNearby': false,
      'shootMode': 'liveView',
      'thumbnailSize': 220.5,
      'libraryView': 'gallery',
      'galleryHeight': 310.5,
      'shotDetailsShown': false,
      'sidebarCollapsed': true,
      'askBeforeOffline': false,
    });
  });

  for (final (what, text) in [
    ('empty', ''),
    ('cut short', '{"themeMode":"dark","autoDis'),
    ('no object', '["dark"]'),
    ('an empty object', '{}'),
  ]) {
    test('a settings.json that is $what leaves every setting as it starts, '
        'and the next change writes a whole file', () async {
      await files.writeText('data/settings.json', text);
      final app = await files.start();
      _expectDefaults(app.models.settings);

      app.models.settings.shootMode = ShootMode.liveView;
      await app.models.settings.flush();
      expect(await saved(), {..._untouched, 'shootMode': 'liveView'});
    });
  }

  test('a value settings.json should not hold leaves its setting as it '
      'starts and the others as they were saved', () async {
    await files.writeJson('data/settings.json', {
      'themeMode': 'sepia',
      'autoDisconnect': 'twoHours',
      'connectWhenNearby': 'no',
      'shootMode': 3,
      'debugLogging': 'on',
      'language': 'zh_Hant',
      'albumName': 'Tokyo 2026',
      'saveFolder': 'Imports',
      'thumbnailSize': 'big',
      'libraryView': 'photo',
      'galleryHeight': 'high',
      'shotDetailsShown': 1,
      'sidebarCollapsed': 'yes',
      'askBeforeOffline': 'never',
      // Written by a version before the first release.
      'backgroundGeotagging': true,
    });
    final app = await files.start();
    final settings = app.models.settings;
    expect(settings.albumName, 'Tokyo 2026');
    settings.albumName = null;
    _expectDefaults(settings);

    await settings.flush();
    expect(await saved(), _untouched);
  });

  test('a size out of range is the nearest there is', () async {
    await files.writeJson('data/settings.json', {
      'thumbnailSize': 9000,
      'galleryHeight': 1,
    });
    final app = await files.start();
    expect(app.models.settings.thumbnailSize, thumbnailSizes.max);
    expect(app.models.settings.galleryHeight, galleryHeights.min);
  });

  test('each choice keeps the name it is saved under', () async {
    // Every choice there is, so a new one is pinned here too.
    expect(_themes.values, AppTheme.values);
    expect(_autoDisconnects.values, AutoDisconnect.values);
    expect(_shootModes.values, ShootMode.values);

    final writing = await files.start();
    final settings = writing.models.settings;
    Future<Object?> savedAs(String key) async {
      await settings.flush();
      return (await saved())! as Map<String, Object?>
        ..removeWhere((k, _) => k != key);
    }

    for (final MapEntry(key: name, value: theme) in _themes.entries) {
      settings.theme = theme;
      expect(await savedAs('themeMode'), {'themeMode': name});
    }
    for (final MapEntry(key: name, :value) in _autoDisconnects.entries) {
      settings.autoDisconnect = value;
      expect(await savedAs('autoDisconnect'), {'autoDisconnect': name});
    }
    for (final MapEntry(key: name, :value) in _shootModes.entries) {
      settings.shootMode = value;
      expect(await savedAs('shootMode'), {'shootMode': name});
    }
    for (final MapEntry(key: tag, value: language) in _languages.entries) {
      settings.language = language;
      expect(await savedAs('language'), {'language': tag});
    }
    await writing.close();

    Future<SettingsController> load(Map<String, Object?> json) async {
      await files.writeJson('data/settings.json', json);
      final app = await files.start();
      await app.close();
      return app.models.settings;
    }

    for (final MapEntry(key: name, value: theme) in _themes.entries) {
      expect((await load({'themeMode': name})).theme, theme);
    }
    for (final MapEntry(key: name, :value) in _autoDisconnects.entries) {
      expect((await load({'autoDisconnect': name})).autoDisconnect, value);
    }
    for (final MapEntry(key: name, :value) in _shootModes.entries) {
      expect((await load({'shootMode': name})).shootMode, value);
    }
    for (final MapEntry(key: tag, value: language) in _languages.entries) {
      expect((await load({'language': tag})).language, language);
    }
  });
}
