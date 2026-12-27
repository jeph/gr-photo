import 'dart:async';

import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/downloads/domain/download_engine.dart';
import 'package:grphoto/src/downloads/domain/download_progress.dart';
import 'package:grphoto/src/downloads/presentation/desktop_download_queue.dart';
import 'package:grphoto/src/library/presentation/library_screen.dart';
import 'package:grphoto/src/shared/format/format.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_pressable.dart';
import 'package:grphoto/src/shared/widgets/desktop_sidebar_box.dart';
import 'package:grphoto/src/shared/widgets/desktop_sidebar_mode.dart';
import 'package:material_ui/material_ui.dart';

/// How far the downloads are, at the foot of the desktop sidebar while there
/// are any; a click opens the queue. In a rail only the bar shows.
///
/// The sidebar is there on every page, so this also says when no download can
/// be saved.
class DesktopDownloadStatus extends StatefulWidget {
  const new({super.key});

  @override
  State<DesktopDownloadStatus> createState() => _DesktopDownloadStatusState();
}

class _DesktopDownloadStatusState extends State<DesktopDownloadStatus> {
  late final DownloadEngine _engine = Provided.of(context);
  bool _tellsProblem = false;

  @override
  void initState() {
    super.initState();
    _engine.addListener(_tellProblem);
    _tellProblem();
  }

  @override
  void dispose() {
    _engine.removeListener(_tellProblem);
    super.dispose();
  }

  void _tellProblem() {
    final problem = _engine.saveProblem;
    if (problem == null || _tellsProblem) return;
    _tellsProblem = true;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) async {
        if (!mounted) return;
        await showSaveProblem(context, problem.failure);
        _engine.dismissSaveProblem();
        _tellsProblem = false;
      })
      ..ensureVisualUpdate();
  }

  @override
  Widget build(BuildContext context) {
    final engine = _engine;
    return ListenableBuilder(
      listenable: engine,
      builder: (context, _) {
        if (engine.jobs.isEmpty) return const SizedBox.shrink();
        final title = _title(context.l10n, engine);
        final rail = DesktopSidebarMode.of(context).rail;
        return DesktopPressable(
          key: const Key('sidebar-downloads'),
          onPressed: () => unawaited(showDesktopDownloadQueue(context)),
          radius: DesktopSidebarBox.radius,
          label: rail ? title : null,
          tooltip: rail ? title : null,
          builder: (context, press) => DesktopSidebarBox(
            hovered: press.hovered,
            child: ValueListenableBuilder(
              valueListenable: engine.progress,
              builder: (context, progress, _) => rail
                  ? _bar(context, engine, progress)
                  : _status(context, engine, progress, title),
            ),
          ),
        );
      },
    );
  }

  static String _title(AppLocalizations l10n, DownloadEngine engine) {
    if (engine.remaining == 0) {
      return l10n.downloadBarFailed(engine.failedCount);
    }
    if (engine.paused) return l10n.downloadBarPaused;
    return engine.current == null
        ? l10n.downloadBarWaiting
        : l10n.downloadBarDownloading;
  }

  static Widget _status(
    BuildContext context,
    DownloadEngine engine,
    DownloadProgress progress,
    String title,
  ) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    final transferring = engine.current != null;
    final count = transferring
        ? l10n.downloadBarPosition(engine.batchDone + 1, engine.batchTotal)
        : engine.remaining > 0
        ? l10n.downloadBarLeft(engine.remaining)
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          spacing: 8,
          children: [
            Expanded(
              child: Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontWeight: FontWeight.w700, color: c.t1),
              ),
            ),
            if (count != null) Text(count, style: GrFonts.monoStyle(context)),
          ],
        ),
        if (transferring && progress.bytesPerSecond > 0)
          Text(
            formatRate(context, progress.bytesPerSecond),
            style: TextStyle(color: c.t2),
          ),
        if (transferring) ...[
          const SizedBox(height: 8),
          _bar(context, engine, progress),
        ],
      ],
    );
  }

  /// Of the whole batch.
  static Widget _bar(
    BuildContext context,
    DownloadEngine engine,
    DownloadProgress progress,
  ) {
    final c = GrColors.of(context);
    final running = engine.current == null ? 0.0 : progress.fraction;
    final total = engine.batchTotal;
    return LinearProgressIndicator(
      value: total == 0
          ? 0
          : ((engine.batchDone + running) / total).clamp(0, 1),
      minHeight: 4,
      borderRadius: BorderRadius.circular(2),
      backgroundColor: c.s4,
      color: c.accent,
    );
  }
}
