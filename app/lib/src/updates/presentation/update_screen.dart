import 'package:flutter/services.dart' show appFlavor;
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/shared/format/format.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/group.dart';
import 'package:grphoto/src/updates/domain/app_updater.dart';
import 'package:grphoto/src/updates/domain/app_updates.dart';
import 'package:material_ui/material_ui.dart';

/// Whether this build of the phone's app offers updates. A constant, so that
/// the updater's routes are left out of store builds at compile time.
const offersUpdates = appFlavor == 'standalone';

extension ShowUpdates on AppUpdates {
  /// Opens the update screen, unless it is open.
  Future<void> show(BuildContext context) async {
    if (showing) return;
    showing = true;
    seen();
    try {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => _UpdateScreen(updates: this)),
      );
    } finally {
      showing = false;
    }
  }
}

class _UpdateScreen extends StatelessWidget {
  const new({required this.updates});

  final AppUpdates updates;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.updateTitle)),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: updates,
          builder: (context, _) => ListView(
            padding: const EdgeInsets.symmetric(vertical: 16),
            children: [
              _ReleaseCard(updates: updates),
              const SizedBox(height: 20),
              GroupBox(
                children: [
                  GroupRow(
                    title: l10n.updateChecks,
                    subtitle: l10n.updateExplain,
                    trailing: Switch(
                      value: updates.status.checks,
                      onChanged: (v) => updates.configure(checks: v),
                    ),
                    onTap: () =>
                        updates.configure(checks: !updates.status.checks),
                  ),
                  GroupRow(
                    title: l10n.updateDownloads,
                    trailing: Switch(
                      value: updates.status.checks && updates.status.downloads,
                      onChanged: updates.status.checks
                          ? (v) => updates.configure(downloads: v)
                          : null,
                    ),
                    onTap: updates.status.checks
                        ? () => updates.configure(
                            downloads: !updates.status.downloads,
                          )
                        : null,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ReleaseCard extends StatelessWidget {
  const new({required this.updates});

  final AppUpdates updates;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = GrColors.of(context);
    final state = updates.status;
    final UpdateStatus(:version, :action, :percent) = state;
    final status = switch (action) {
      UpdateAction.check => l10n.updateChecking,
      UpdateAction.download => l10n.updateDownloading,
      UpdateAction.verify => l10n.updateVerifying,
      null when state.ready => l10n.updateReady,
      null when state.current && state.failure == null => l10n.updateCurrent,
      null => null,
    };
    final error = switch (state.failure) {
      UpdateFailure.check => l10n.updateFailed,
      UpdateFailure.download => l10n.updateDownloadFailed,
      UpdateFailure.invalid => l10n.updateInvalid,
      UpdateFailure.permission => l10n.updatePermission,
      UpdateFailure.location ||
      UpdateFailure.install => l10n.updateInstallFailed,
      null => null,
    };
    return GroupBox(
      children: [
        Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              if (version != null) ...[
                Text(
                  l10n.updateAvailable(version),
                  style: const TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  formatBytes(context, state.size!),
                  style: TextStyle(color: colors.t2),
                ),
              ],
              if (status != null) Text(status),
              if (action != null)
                LinearProgressIndicator(
                  value: percent == null ? null : percent / 100,
                ),
              if (error != null)
                Text(error, style: TextStyle(color: colors.danger)),
              if (action == null && version != null)
                FilledButton(
                  onPressed: state.ready ? updates.install : updates.download,
                  child: Text(
                    state.ready ? l10n.updateInstall : l10n.updateDownload,
                  ),
                ),
              OutlinedButton(
                onPressed: action == null ? updates.check : null,
                child: Text(l10n.updateCheck),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
