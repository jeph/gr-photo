import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/downloads/domain/download_engine.dart';
import 'package:grphoto/src/downloads/domain/download_job.dart';
import 'package:grphoto/src/downloads/presentation/download_bar.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_button.dart';
import 'package:grphoto/src/shared/widgets/desktop_card.dart';
import 'package:grphoto/src/shared/widgets/desktop_sheet.dart';
import 'package:material_ui/material_ui.dart';

/// Shows every download over the desktop window, with what can be done about
/// each and about all.
Future<void> showDesktopDownloadQueue(BuildContext context) =>
    showDesktopSheet<void>(context, builder: (_) => const _QueueSheet());

class _QueueSheet extends StatelessWidget {
  const new();

  static const double _listHeight = 340;

  @override
  Widget build(BuildContext context) {
    final engine = Provided.of<DownloadEngine>(context);
    return ListenableBuilder(
      listenable: engine,
      builder: (context, _) {
        final l10n = context.l10n;
        final jobs = engine.jobs;
        return DesktopSheet(
          title: l10n.downloadQueueTitle,
          actions: [
            if (jobs.isNotEmpty)
              DesktopButton(
                label: l10n.downloadCancelAll,
                onPressed: engine.cancelAll,
              ),
            if (engine.failedCount > 0)
              DesktopButton(
                label: l10n.downloadRetryFailed,
                onPressed: engine.retryFailed,
              ),
            if (engine.remaining > 0)
              DesktopButton(
                label: engine.paused ? l10n.downloadResume : l10n.downloadPause,
                onPressed: engine.paused ? engine.resume : engine.pause,
              ),
            DesktopButton.primary(
              label: MaterialLocalizations.of(context).closeButtonLabel,
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
          children: [
            if (jobs.isEmpty)
              Text(
                l10n.downloadQueueEmpty,
                style: TextStyle(color: GrColors.of(context).t2),
              )
            else
              DesktopCard(
                color: GrColors.of(context).s2,
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: _listHeight),
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: jobs.length,
                      separatorBuilder: (_, _) => const Divider(),
                      itemBuilder: (context, i) =>
                          _QueueRow(engine: engine, job: jobs[i]),
                    ),
                  ),
                ],
              ),
          ],
        );
      },
    );
  }
}

class _QueueRow extends StatelessWidget {
  const new({required this.engine, required this.job});

  final DownloadEngine engine;
  final DownloadJob job;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.fromSTEB(10, 8, 8, 8),
    child: Row(
      spacing: 4,
      children: [
        Expanded(
          child: DownloadJobSummary(engine: engine, job: job),
        ),
        if (job.state == DownloadState.failed)
          DesktopIconButton(
            icon: Icons.refresh_rounded,
            tooltip: context.l10n.downloadRetry,
            onPressed: () => engine.retry(job),
          ),
        DesktopIconButton(
          icon: Icons.close_rounded,
          tooltip: context.l10n.downloadCancel,
          onPressed: () => engine.cancel(job),
        ),
      ],
    ),
  );
}
