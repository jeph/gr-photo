import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/debug_log/domain/debug_log.dart';
import 'package:grphoto/src/downloads/domain/media_saver.dart';
import 'package:grphoto/src/downloads/domain/save_destination.dart';
import 'package:grphoto/src/navigation/domain/desktop_navigation.dart';
import 'package:grphoto/src/settings/domain/download_album.dart';
import 'package:grphoto/src/settings/domain/settings.dart';
import 'package:grphoto/src/settings/presentation/debug_log_group.dart';
import 'package:grphoto/src/settings/presentation/package_licenses.dart';
import 'package:grphoto/src/settings/presentation/privacy_policy_screen.dart';
import 'package:grphoto/src/settings/presentation/save_folder.dart';
import 'package:grphoto/src/settings/presentation/settings_l10n.dart';
import 'package:grphoto/src/shared/app_info.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/theme/app_theme.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_button.dart';
import 'package:grphoto/src/shared/widgets/desktop_card.dart';
import 'package:grphoto/src/shared/widgets/desktop_menu.dart';
import 'package:grphoto/src/shared/widgets/desktop_pressable.dart';
import 'package:grphoto/src/shared/widgets/desktop_scaffold.dart';
import 'package:grphoto/src/shared/widgets/desktop_shortcuts.dart';
import 'package:grphoto/src/shared/widgets/desktop_switch.dart';
import 'package:grphoto/src/shared/widgets/toast.dart';
import 'package:grphoto/src/updates/domain/app_updates.dart';
import 'package:grphoto/src/updates/presentation/desktop_update_card.dart';
import 'package:material_ui/material_ui.dart';

/// What the settings page shows; all but [settings] have a way back.
enum _View { settings, about, privacy, licenses, license }

/// Settings in the desktop window, with About, the privacy policy and
/// the licenses on the same page.
class DesktopSettingsPage extends StatefulWidget {
  const new({super.key});

  @override
  State<DesktopSettingsPage> createState() => _DesktopSettingsPageState();
}

class _DesktopSettingsPageState extends State<DesktopSettingsPage> {
  late final DesktopNavigation _navigation = Provided.of(context);
  late _View _view = _navigation.takeAbout() ? _View.about : _View.settings;

  /// Loaded when they are first shown.
  Future<void>? _loadingLicenses;
  Map<String, List<LicenseEntry>> _licenses = const {};

  /// The package [_View.license] shows.
  String _package = '';

  @override
  void initState() {
    super.initState();
    _navigation.addListener(_onNavigation);
  }

  @override
  void dispose() {
    _navigation.removeListener(_onNavigation);
    super.dispose();
  }

  void _onNavigation() {
    if (_navigation.takeAbout()) _show(_View.about);
  }

  void _show(_View view) => setState(() => _view = view);

  void _showLicenses() {
    _loadingLicenses ??= _loadLicenses();
    _show(_View.licenses);
  }

  Future<void> _loadLicenses() async {
    final licenses = await loadPackageLicenses();
    if (mounted) setState(() => _licenses = licenses);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final back = switch (_view) {
      _View.settings => null,
      _View.about => () => _show(_View.settings),
      _View.privacy || _View.licenses => () => _show(_View.about),
      _View.license => () => _show(_View.licenses),
    };
    return DesktopShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): ?back},
      child: DesktopScaffold(
        leading: back == null
            ? null
            : DesktopIconButton(
                key: const Key('settings-back'),
                icon: Icons.arrow_back_rounded,
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                onPressed: back,
              ),
        title: switch (_view) {
          _View.settings => l10n.settingsTitle,
          _View.about => l10n.privacyAboutSection,
          _View.privacy => l10n.privacyPolicyTitle,
          _View.licenses => l10n.privacyLicensesRow,
          _View.license => _package,
        },
        body: switch (_view) {
          _View.settings => _Settings(onAbout: () => _show(_View.about)),
          _View.about => _About(
            onPrivacy: () => _show(_View.privacy),
            onLicenses: _showLicenses,
          ),
          _View.privacy => LayoutBuilder(
            builder: (context, constraints) =>
                PrivacyPolicyText(padding: _Column.paddingIn(constraints)),
          ),
          _View.licenses => _Licenses(
            licenses: _licenses,
            onOpen: (package) => setState(() {
              _package = package;
              _view = _View.license;
            }),
          ),
          _View.license => LayoutBuilder(
            builder: (context, constraints) => PackageLicenseText(
              entries: _licenses[_package]!,
              padding: _Column.paddingIn(constraints),
            ),
          ),
        },
      ),
    );
  }
}

/// A page's cards in one column that scrolls.
class _Column extends StatelessWidget {
  const new({required this.children, super.key});

  static const double width = 680;

  /// Gives a list as wide as the page this column.
  static EdgeInsets paddingIn(BoxConstraints page) => EdgeInsets.symmetric(
    horizontal: math.max(24, (page.maxWidth - width) / 2 + 24),
    vertical: 16,
  );

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: width),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 20,
            children: children,
          ),
        ),
      ),
    ),
  );
}

class _Settings extends StatelessWidget {
  const new({required this.onAbout});

  final VoidCallback onAbout;

  @override
  Widget build(BuildContext context) {
    final settings = Provided.of<SettingsController>(context);
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) => _content(context, settings),
    );
  }

  Widget _content(BuildContext context, SettingsController settings) {
    final l10n = context.l10n;
    return _Column(
      key: const PageStorageKey('settings'),
      children: [
        _Themes(
          theme: settings.theme,
          onChanged: (theme) => settings.theme = theme,
        ),
        DesktopCard(
          children: [
            DesktopRow(
              icon: Icons.language_rounded,
              title: l10n.settingsLanguage,
              trailing: [
                _Choice<Locale?>(
                  key: const Key('setting-language'),
                  title: l10n.settingsLanguage,
                  values: const [null, ...AppLocalizations.supportedLocales],
                  selected: settings.language,
                  labelOf: (language) => languageLabel(l10n, language),
                  onSelected: (language) => settings.language = language,
                ),
              ],
            ),
          ],
        ),
        _Downloads(settings: settings),
        DesktopCard(
          label: l10n.settingsCamera,
          children: [
            DesktopSwitchRow(
              key: const Key('setting-connect-nearby'),
              icon: Icons.bluetooth_rounded,
              title: l10n.settingsConnectNearby,
              subtitle: l10n.settingsConnectNearbySubtitle,
              value: settings.connectWhenNearby,
              onChanged: (on) => settings.connectWhenNearby = on,
            ),
            DesktopRow(
              icon: Icons.timer_outlined,
              title: l10n.settingsAutoDisconnect,
              subtitle: l10n.settingsAutoDisconnectSubtitle,
              trailing: [
                _Choice(
                  key: const Key('setting-auto-disconnect'),
                  title: l10n.settingsAutoDisconnect,
                  values: AutoDisconnect.values,
                  selected: settings.autoDisconnect,
                  labelOf: (choice) => autoDisconnectLabel(l10n, choice),
                  onSelected: (choice) => settings.autoDisconnect = choice,
                ),
              ],
            ),
          ],
        ),
        DesktopCard(children: [_AboutRow(onPressed: onAbout)]),
      ],
    );
  }
}

/// Tells of a waiting update, which About has.
class _AboutRow extends StatelessWidget {
  const new({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final c = GrColors.of(context);
    final updates = Provided.of<AppUpdates?>(context);
    return ListenableBuilder(
      listenable: Listenable.merge([updates]),
      builder: (context, _) {
        final update = switch (updates?.status) {
          final status? when status.waiting => status.version,
          _ => null,
        };
        return DesktopRow(
          key: const Key('setting-about'),
          leading: Badge(
            isLabelVisible: update != null,
            smallSize: 7,
            backgroundColor: c.accent,
            child: Icon(Icons.info_outline_rounded, size: 19, color: c.t2),
          ),
          title: l10n.privacyAboutSection,
          subtitle: update == null
              ? l10n.settingsDesktopAboutSubtitle
              : l10n.updateAvailable(update),
          onPressed: onPressed,
          trailing: const [_Chevron()],
        );
      },
    );
  }
}

/// The packages the app ships; one opens the text of its licenses.
class _Licenses extends StatelessWidget {
  const new({required this.licenses, required this.onOpen});

  final Map<String, List<LicenseEntry>> licenses;
  final ValueChanged<String> onOpen;

  @override
  Widget build(BuildContext context) {
    if (licenses.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    final l10n = MaterialLocalizations.of(context);
    return _Column(
      key: const PageStorageKey('licenses'),
      children: [
        DesktopCard(
          children: [
            for (final MapEntry(key: package, value: entries)
                in licenses.entries)
              DesktopRow(
                title: package,
                subtitle: l10n.licensesPackageDetailText(entries.length),
                onPressed: () => onOpen(package),
                trailing: const [_Chevron()],
              ),
          ],
        ),
      ],
    );
  }
}

class _Chevron extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) => Icon(
    Icons.chevron_right_rounded,
    size: 18,
    color: GrColors.of(context).t3,
  );
}

/// The value of a setting, on a button that opens the others.
class _Choice<T> extends StatelessWidget {
  const new({
    required this.title,
    required this.values,
    required this.selected,
    required this.labelOf,
    required this.onSelected,
    super.key,
  });

  /// The setting's name, for a screen reader.
  final String title;
  final List<T> values;
  final T selected;
  final String Function(T value) labelOf;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) => DesktopMenu<T>(
    values: values,
    selected: selected,
    labelOf: labelOf,
    onSelected: onSelected,
    builder: (context, open) => DesktopButton(
      label: labelOf(selected),
      semanticsLabel: '$title, ${labelOf(selected)}',
      trailingIcon: Icons.expand_more_rounded,
      size: DesktopButtonSize.small,
      onPressed: open,
    ),
  );
}

class _Themes extends StatelessWidget {
  const new({required this.theme, required this.onChanged});

  static const List<AppTheme> _order = [
    AppTheme.system,
    AppTheme.dark,
    AppTheme.light,
    AppTheme.darkroom,
    AppTheme.paper,
    AppTheme.cyanotype,
  ];

  final AppTheme theme;
  final ValueChanged<AppTheme> onChanged;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      DesktopLabel(context.l10n.settingsTheme),
      Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          for (final choice in _order)
            _Swatch(
              key: ValueKey('theme:${choice.name}'),
              theme: choice,
              selected: choice == theme,
              onPressed: () => onChanged(choice),
            ),
        ],
      ),
    ],
  );
}

/// A theme's page colour and accent; Auto is half light, half dark.
class _Swatch extends StatelessWidget {
  const new({
    required this.theme,
    required this.selected,
    required this.onPressed,
    super.key,
  });

  static const Size _size = Size(74, 48);

  final AppTheme theme;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    final colors = theme.colors;
    return DesktopPressable(
      onPressed: onPressed,
      radius: 12,
      selected: selected,
      label: l10n.settingsThemeSemantics(theme.name),
      builder: (context, press) => ConstrainedBox(
        constraints: BoxConstraints(minWidth: _size.width),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 5,
          children: [
            Container(
              width: _size.width,
              height: _size.height,
              alignment: AlignmentDirectional.bottomEnd,
              padding: const EdgeInsets.all(8),
              foregroundDecoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                // Round the swatch, with a gap.
                border: selected
                    ? Border.all(color: c.accent, width: 2, strokeAlign: 3)
                    : Border.all(color: press.hovered ? c.t3 : c.line2),
              ),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                color: colors?.bg,
                gradient: colors == null
                    ? LinearGradient(
                        begin: const Alignment(-.9, -.35),
                        end: const Alignment(.9, .35),
                        colors: [
                          GrColors.light.bg,
                          GrColors.light.bg,
                          GrColors.dark.bg,
                          GrColors.dark.bg,
                        ],
                        stops: const [0, .5, .5, 1],
                      )
                    : null,
              ),
              child: SizedBox.square(
                dimension: 14,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: (colors ?? GrColors.dark).accent,
                  ),
                ),
              ),
            ),
            Text(
              l10n.settingsThemeName(theme.name),
              style: TextStyle(
                fontSize: 12,
                color: selected || press.hovered ? c.t1 : c.t2,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Where downloads go: a folder in Pictures until the user picks another.
class _Downloads extends StatelessWidget {
  const new({required this.settings});

  final SettingsController settings;

  Future<void> _showFolder(
    BuildContext context,
    MediaSaver media,
    SaveDestination folder,
  ) async {
    final toasts = Toasts.of(context);
    final l10n = context.l10n;
    try {
      await media.showFolder(folder);
    } on MediaSaveException catch (e) {
      debugPrint('Showing the downloads folder failed: $e');
      toasts.failed(l10n.downloadErrorFolderUnavailable);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final media = Provided.of<MediaSaver>(context);
    final album = Provided.of<DownloadAlbum>(context).name;
    final picked = settings.saveFolder;
    return DesktopCard(
      label: l10n.settingsDownloads,
      children: [
        DesktopRow(
          key: const Key('setting-save-to'),
          icon: Icons.folder_outlined,
          title: l10n.settingsDesktopSaveTo,
          subtitle: picked?.name ?? l10n.settingsDesktopPicturesFolder(album),
          trailing: [
            DesktopButton(
              key: const Key('setting-show-folder'),
              label: l10n.settingsDesktopShowInFinder,
              size: DesktopButtonSize.small,
              onPressed: () => unawaited(
                _showFolder(context, media, picked ?? SaveToAlbum(album)),
              ),
            ),
            if (picked != null)
              DesktopButton(
                key: const Key('setting-default-folder'),
                label: l10n.settingsDesktopDefaultFolder,
                size: DesktopButtonSize.small,
                onPressed: () => unawaited(
                  leaveSaveFolder(settings: settings, media: media),
                ),
              ),
            DesktopButton(
              key: const Key('setting-change-folder'),
              label: l10n.settingsDesktopChangeFolder,
              size: DesktopButtonSize.small,
              onPressed: () => unawaited(
                pickSaveFolder(context, settings: settings, media: media),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _About extends StatelessWidget {
  const new({required this.onPrivacy, required this.onLicenses});

  final VoidCallback onPrivacy;
  final VoidCallback onLicenses;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final log = Provided.of<DebugLog>(context);
    final version = l10n.settingsVersion(Provided.of<AppInfo>(context).version);
    final updates = Provided.of<AppUpdates?>(context);
    return _Column(
      children: [
        if (updates != null) DesktopUpdateCard(updates, version: version),
        DesktopCard(
          children: [
            if (updates == null)
              DesktopRow(title: l10n.appTitle, subtitle: version),
            DesktopRow(
              key: const Key('setting-privacy-policy'),
              icon: Icons.privacy_tip_outlined,
              title: l10n.privacyPolicyRow,
              onPressed: onPrivacy,
              trailing: const [_Chevron()],
            ),
            DesktopRow(
              key: const Key('setting-licenses'),
              icon: Icons.description_outlined,
              title: l10n.privacyLicensesRow,
              onPressed: onLicenses,
              trailing: const [_Chevron()],
            ),
          ],
        ),
        ListenableBuilder(
          listenable: log,
          builder: (context, _) => DesktopCard(
            label: l10n.settingsDebugLog,
            children: [
              DesktopSwitchRow(
                key: const Key('setting-debug-log'),
                icon: Icons.bug_report_outlined,
                title: l10n.debugLogEnable,
                subtitle: log.available
                    ? l10n.debugLogEnableSubtitle
                    : l10n.debugLogUnavailable,
                value: log.enabled,
                onChanged: (on) => log.enabled = on,
              ),
              Builder(
                builder: (context) => DesktopRow(
                  key: const Key('setting-debug-log-export'),
                  icon: Icons.ios_share_rounded,
                  title: l10n.debugLogExport,
                  onPressed: () => unawaited(exportDebugLog(context, log)),
                  trailing: [
                    Text(
                      formatLogSize(l10n, log.sizeBytes),
                      style: GrFonts.monoStyle(context),
                    ),
                  ],
                ),
              ),
              DesktopRow(
                key: const Key('setting-debug-log-clear'),
                icon: Icons.delete_outline_rounded,
                title: l10n.debugLogClear,
                onPressed: () => unawaited(clearDebugLog(context, log)),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: Text(
            l10n.privacyNotAffiliated,
            style: TextStyle(fontSize: 12, color: GrColors.of(context).t2),
          ),
        ),
      ],
    );
  }
}
