import 'package:flutter/foundation.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/settings/domain/settings.dart';

/// The app's messages in the language chosen in Settings, or else the
/// phone's: what `MaterialApp` resolves, without a widget to ask.
AppLocalizations settingsL10n(SettingsController settings) =>
    lookupAppLocalizations(
      settings.language ??
          resolveAppLocale(
            PlatformDispatcher.instance.locales,
            AppLocalizations.supportedLocales,
          ),
    );
