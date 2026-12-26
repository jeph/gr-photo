import 'dart:io';

import 'package:grphoto/src/settings/data/json_settings_repository.dart';
import 'package:grphoto/src/settings/domain/settings.dart';
import 'package:grphoto/src/settings/presentation/settings_l10n.dart';

/// The settings kept in [dataDir], loaded as the app loads them.
Future<SettingsController> loadSettings(Directory dataDir) =>
    SettingsController.load(
      JsonSettingsRepository(dataDir, languageTags: appLanguages.keys),
    );
