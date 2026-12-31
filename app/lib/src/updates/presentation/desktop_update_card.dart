import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/shared/format/format.dart';
import 'package:grphoto/src/shared/widgets/desktop_button.dart';
import 'package:grphoto/src/shared/widgets/desktop_card.dart';
import 'package:grphoto/src/shared/widgets/desktop_switch.dart';
import 'package:grphoto/src/updates/domain/app_updater.dart';
import 'package:grphoto/src/updates/domain/app_updates.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

/// The app's version in the desktop window, how its updating goes, and the
/// settings of that.
class DesktopUpdateCard extends StatelessWidget {
  const new(this.updates, {required this.version, super.key});

  final AppUpdates updates;

  /// The version that runs, in words.
  final String version;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return ListenableBuilder(
      listenable: updates,
      builder: (context, _) {
        final status = updates.status;
        return DesktopCard(
          children: [
            DesktopRow(
              key: const Key('update-status'),
              title: _title(l10n, status),
              subtitle: _detail(context, status),
              trailing: [_button(l10n, status)],
            ),
            DesktopSwitchRow(
              key: const Key('update-checks'),
              icon: Icons.update_rounded,
              title: l10n.updateChecks,
              subtitle: l10n.updateDesktopChecksSubtitle,
              value: status.checks,
              onChanged: (on) => updates.configure(checks: on),
            ),
            DesktopSwitchRow(
              key: const Key('update-downloads'),
              icon: Icons.download_rounded,
              title: l10n.updateDesktopDownloads,
              subtitle: l10n.updateDesktopDownloadsSubtitle,
              value: status.checks && status.downloads,
              onChanged: status.checks
                  ? (on) => updates.configure(downloads: on)
                  : null,
            ),
          ],
        );
      },
    );
  }

  String _title(AppLocalizations l10n, UpdateStatus status) {
    if (status.version case final version?) {
      return l10n.updateAvailable(version);
    }
    if (status.action != null) return l10n.updateChecking;
    return status.current ? l10n.updateCurrent : l10n.appTitle;
  }

  /// Always there, so the row keeps its height.
  String _detail(BuildContext context, UpdateStatus status) {
    final l10n = context.l10n;
    final failure = switch (status.failure) {
      UpdateFailure.check => l10n.updateFailed,
      UpdateFailure.download => l10n.updateDownloadFailed,
      UpdateFailure.invalid => l10n.updateInvalid,
      UpdateFailure.location => l10n.updateDesktopLocation,
      UpdateFailure.permission ||
      UpdateFailure.install => l10n.updateDesktopInstallFailed,
      null => null,
    };
    if (failure != null) return failure;
    final percent = status.percent;
    final percentage = NumberFormat.percentPattern(
      Localizations.localeOf(context).toString(),
    );
    return switch (status.action) {
      UpdateAction.download when percent != null =>
        '${l10n.updateDownloading} ${percentage.format(percent / 100)}',
      UpdateAction.download => l10n.updateDownloading,
      UpdateAction.verify => l10n.updateVerifying,
      _ when status.ready => l10n.updateDesktopOnQuit,
      _ => switch (status.size) {
        final size? => formatBytes(context, size),
        null => version,
      },
    };
  }

  Widget _button(AppLocalizations l10n, UpdateStatus status) {
    final idle = status.action == null;
    if (status.ready) {
      return DesktopButton.primary(
        key: const Key('update-install'),
        label: l10n.updateDesktopRestart,
        size: DesktopButtonSize.small,
        onPressed: updates.install,
      );
    }
    if (status.version != null) {
      return DesktopButton(
        key: const Key('update-download'),
        label: l10n.updateDownload,
        size: DesktopButtonSize.small,
        onPressed: idle ? updates.download : null,
      );
    }
    return DesktopButton(
      key: const Key('update-check'),
      label: l10n.updateCheck,
      size: DesktopButtonSize.small,
      onPressed: idle ? updates.check : null,
    );
  }
}
