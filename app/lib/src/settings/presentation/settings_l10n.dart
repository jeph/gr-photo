import 'dart:ui' show Locale, PlatformDispatcher;

import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/settings/domain/settings.dart';

/// The languages GR Photo is translated into, by their BCP 47 tags.
final Map<String, Locale> appLanguages = {
  for (final locale in AppLocalizations.supportedLocales)
    locale.toLanguageTag(): locale,
};

/// The language chosen in Settings as the widgets take it.
extension SettingsLanguage on SettingsController {
  /// One of [appLanguages]; null follows the phone's languages.
  Locale? get language => appLanguages[languageTag];
  set language(Locale? v) => languageTag = v?.toLanguageTag();
}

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
