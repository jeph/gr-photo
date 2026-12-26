import 'dart:async';

import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/settings/domain/download_album.dart';
import 'package:grphoto/src/settings/domain/settings.dart';
import 'package:grphoto/src/settings/presentation/debug_log_group.dart';
import 'package:grphoto/src/settings/presentation/downloads_group.dart';
import 'package:grphoto/src/settings/presentation/location_group.dart';
import 'package:grphoto/src/settings/presentation/privacy_policy_screen.dart';
import 'package:grphoto/src/settings/presentation/settings_l10n.dart';
import 'package:grphoto/src/shared/app_info.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/theme/app_theme.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/group.dart';
import 'package:grphoto/src/shared/widgets/pressable.dart';
import 'package:grphoto/src/shared/widgets/trailing_fit.dart';
import 'package:grphoto/src/updates/domain/app_updates.dart';
import 'package:grphoto/src/updates/presentation/update_screen.dart';
import 'package:material_ui/material_ui.dart';

/// App settings (subset of mock `b-settings`): appearance and language,
/// connecting to the camera when the app opens, leaving its Wi-Fi when the
/// app is not used, where downloads are saved, the location history of
/// background geotagging, the debug log, licenses, the privacy policy, the
/// note that GR Photo is not Ricoh's and the app's version.
class SettingsScreen extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = Provided.of<SettingsController>(context);
    final updates = Provided.of<AppUpdates?>(context);
    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.settingsTitle)),
      body: ListenableBuilder(
        listenable: settings,
        builder: (context, _) => ListView(
          padding: EdgeInsets.only(
            bottom: 24 + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            SectionLabel(l10n.settingsAppearance),
            _ThemeGroup(
              theme: settings.theme,
              onChanged: (theme) => settings.theme = theme,
            ),
            const SizedBox(height: 12),
            GroupBox(
              children: [
                GroupRow(
                  key: const Key('setting-language'),
                  icon: Icons.language_rounded,
                  title: l10n.settingsLanguage,
                  trailing: TrailingFit.value(
                    context,
                    _languageLabel(l10n, settings.language),
                  ),
                  chevron: true,
                  onTap: () => unawaited(_chooseLanguage(context)),
                ),
              ],
            ),
            SectionLabel(l10n.settingsCamera),
            GroupBox(
              children: [
                GroupRow(
                  key: const Key('setting-connect-nearby'),
                  icon: Icons.bluetooth_searching_rounded,
                  title: l10n.settingsConnectNearby,
                  subtitle: l10n.settingsConnectNearbySubtitle,
                  trailing: Switch(
                    key: const Key('setting-connect-nearby-switch'),
                    value: settings.connectWhenNearby,
                    onChanged: (v) => settings.connectWhenNearby = v,
                  ),
                  onTap: () =>
                      settings.connectWhenNearby = !settings.connectWhenNearby,
                ),
                GroupRow(
                  key: const Key('setting-auto-disconnect'),
                  icon: Icons.timer_outlined,
                  title: l10n.settingsAutoDisconnect,
                  subtitle: l10n.settingsAutoDisconnectSubtitle,
                  trailing: TrailingFit.value(
                    context,
                    _autoDisconnectLabel(l10n, settings.autoDisconnect),
                  ),
                  chevron: true,
                  onTap: () => unawaited(_chooseAutoDisconnect(context)),
                ),
              ],
            ),
            SectionLabel(l10n.settingsDownloads),
            DownloadsGroup(
              settings: settings,
              media: Provided.of(context),
              album: Provided.of<DownloadAlbum>(context).name,
            ),
            SectionLabel(l10n.settingsLocation),
            LocationGroup(geotag: Provided.of(context)),
            SectionLabel(l10n.settingsDebugLog),
            DebugLogGroup(log: Provided.of(context)),
            SectionLabel(context.l10n.privacyAboutSection),
            GroupBox(
              children: [
                if (offersUpdates && updates != null)
                  GroupRow(
                    icon: Icons.system_update_rounded,
                    title: l10n.updateTitle,
                    chevron: true,
                    onTap: () => unawaited(updates.show(context)),
                  ),
                GroupRow(
                  icon: Icons.info_outline_rounded,
                  title: context.l10n.privacyLicensesRow,
                  chevron: true,
                  onTap: () => showLicensePage(
                    context: context,
                    applicationName: context.l10n.appTitle,
                  ),
                ),
                GroupRow(
                  key: const Key('setting-privacy-policy'),
                  icon: Icons.privacy_tip_outlined,
                  title: context.l10n.privacyPolicyRow,
                  chevron: true,
                  onTap: () => unawaited(PrivacyPolicyScreen.push(context)),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 12, 22, 0),
              child: Text(
                l10n.privacyNotAffiliated,
                key: const Key('setting-not-affiliated'),
                style: TextStyle(
                  fontSize: 12.5,
                  color: GrColors.of(context).t2,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 8, 22, 0),
              child: Text(
                l10n.settingsVersion(Provided.of<AppInfo>(context).version),
                key: const Key('setting-version'),
                style: TextStyle(
                  fontSize: 12.5,
                  color: GrColors.of(context).t2,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// `5 min`, `Never`.
String _autoDisconnectLabel(AppLocalizations l10n, AutoDisconnect choice) =>
    switch (choice.after) {
      null => l10n.settingsAutoDisconnectNever,
      final after => l10n.settingsAutoDisconnectMinutes(after.inMinutes),
    };

Future<void> _chooseAutoDisconnect(BuildContext context) {
  final settings = Provided.of<SettingsController>(context);
  return _showChoices(
    context,
    title: context.l10n.settingsAutoDisconnectSheetTitle,
    choices: AutoDisconnect.values,
    selected: settings.autoDisconnect,
    keyOf: (choice) => 'auto-disconnect:${choice.name}',
    labelOf: _autoDisconnectLabel,
    onChosen: (choice) => settings.autoDisconnect = choice,
  );
}

/// The language under its own name; `System default` for null, which
/// follows the phone's language.
String _languageLabel(AppLocalizations l10n, Locale? language) =>
    language == null ? l10n.settingsLanguageSystem : languageName(language);

Future<void> _chooseLanguage(BuildContext context) {
  final settings = Provided.of<SettingsController>(context);
  return _showChoices(
    context,
    title: context.l10n.settingsLanguage,
    choices: [null, ...AppLocalizations.supportedLocales],
    selected: settings.language,
    keyOf: (choice) => 'language:${choice?.toLanguageTag() ?? 'system'}',
    labelOf: _languageLabel,
    onChosen: (choice) => settings.language = choice,
  );
}

/// A sheet listing [choices] under [title], with a check mark on
/// [selected]. Tapping one passes it to [onChosen] and closes the sheet.
Future<void> _showChoices<T>(
  BuildContext context, {
  required String title,
  required List<T> choices,
  required T selected,
  required String Function(T choice) keyOf,
  required String Function(AppLocalizations l10n, T choice) labelOf,
  required ValueChanged<T> onChosen,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  // A list taller than the screen scrolls below the status bar.
  useSafeArea: true,
  builder: (context) => SafeArea(
    child: SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionLabel(title),
          GroupBox(
            children: [
              for (final choice in choices)
                GroupRow(
                  key: ValueKey(keyOf(choice)),
                  title: labelOf(context.l10n, choice),
                  trailing: choice == selected
                      ? Icon(
                          Icons.check_rounded,
                          color: GrColors.of(context).accent,
                        )
                      : null,
                  onTap: () {
                    onChosen(choice);
                    Navigator.of(context).pop();
                  },
                ),
            ],
          ),
        ],
      ),
    ),
  ),
);

class _ThemeGroup extends StatelessWidget {
  const new({required this.theme, required this.onChanged});

  final AppTheme theme;
  final ValueChanged<AppTheme> onChanged;

  /// Auto with the two themes it follows, then the tinted themes.
  static const List<List<AppTheme>> _rows = [
    [AppTheme.system, AppTheme.light, AppTheme.dark],
    [AppTheme.darkroom, AppTheme.paper, AppTheme.cyanotype],
  ];

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 16),
      decoration: BoxDecoration(
        color: c.s1,
        borderRadius: BorderRadius.circular(GrRadii.lg),
        border: Border.all(color: c.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          Text(
            l10n.settingsTheme,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
          ),
          for (final row in _rows)
            Row(
              spacing: 8,
              children: [
                for (final choice in row)
                  Expanded(
                    child: _ThemeTile(
                      key: ValueKey('theme:${choice.name}'),
                      theme: choice,
                      selected: theme == choice,
                      onTap: () => onChanged(choice),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

/// A tiny Library drawn in the theme it selects; Auto is half light, half
/// dark (mock `.tpick`).
class _ThemeTile extends StatelessWidget {
  const new({
    required this.theme,
    required this.selected,
    required this.onTap,
    super.key,
  });

  final AppTheme theme;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    final colors = theme.colors;
    final preview = colors == null
        ? const Row(
            children: [
              Expanded(child: _MiniLibrary(GrColors.light, clipRight: true)),
              Expanded(child: _MiniLibrary(GrColors.dark, clipLeft: true)),
            ],
          )
        : _MiniLibrary(colors);
    return Semantics(
      button: true,
      selected: selected,
      label: l10n.settingsThemeSemantics(theme.name),
      child: Pressable(
        onTap: onTap,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        child: Column(
          children: [
            Container(
              height: 56,
              clipBehavior: Clip.antiAlias,
              foregroundDecoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: selected ? c.accent : c.line2,
                  width: selected ? 2 : 1,
                ),
              ),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
              ),
              child: preview,
            ),
            const SizedBox(height: 6),
            Text(
              l10n.settingsThemeName(theme.name),
              style: TextStyle(
                fontSize: 12,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? c.t1 : c.t2,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MiniLibrary extends StatelessWidget {
  const new(this.colors, {this.clipLeft = false, this.clipRight = false});

  final GrColors colors;
  final bool clipLeft;
  final bool clipRight;

  static const _photoTones = [
    Color(0xFF8A7A4E),
    Color(0xFF9C9C98),
    Color(0xFFA0705A),
  ];

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: colors.bg,
    child: ClipRect(
      child: OverflowBox(
        alignment: clipLeft
            ? Alignment.centerRight
            : clipRight
            ? Alignment.centerLeft
            : Alignment.center,
        maxWidth: double.infinity,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(11, 10, 11, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 34,
                height: 4,
                decoration: BoxDecoration(
                  color: colors.t1,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final tone in _photoTones) ...[
                    Container(
                      width: 16,
                      height: 16,
                      decoration: BoxDecoration(
                        color: tone,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                    const SizedBox(width: 2),
                  ],
                  const SizedBox(width: 8),
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: colors.accent,
                      shape: BoxShape.circle,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
