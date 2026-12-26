import 'dart:async';
import 'dart:math' show Rectangle;

import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/debug_log/domain/debug_log.dart';
import 'package:grphoto/src/shared/widgets/gr_dialog.dart';
import 'package:grphoto/src/shared/widgets/group.dart';
import 'package:grphoto/src/shared/widgets/toast.dart';
import 'package:grphoto/src/shared/widgets/trailing_fit.dart';
import 'package:material_ui/material_ui.dart';

/// The debug logging switch, export and clear, so a bug report can carry
/// the app's debug logs, including what went to and from the camera.
class DebugLogGroup extends StatelessWidget {
  const new({required this.log, super.key});

  final DebugLog log;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return ListenableBuilder(
      listenable: log,
      builder: (context, _) => GroupBox(
        children: [
          GroupRow(
            key: const Key('setting-debug-log'),
            icon: Icons.bug_report_outlined,
            title: l10n.debugLogEnable,
            subtitle: log.available
                ? l10n.debugLogEnableSubtitle
                : l10n.debugLogUnavailable,
            trailing: Switch(
              key: const Key('setting-debug-log-switch'),
              value: log.enabled,
              onChanged: (v) => log.enabled = v,
            ),
            onTap: () => log.enabled = !log.enabled,
          ),
          Builder(
            builder: (context) => GroupRow(
              key: const Key('setting-debug-log-export'),
              icon: Icons.ios_share_rounded,
              title: l10n.debugLogExport,
              trailing: TrailingFit.value(
                context,
                formatLogSize(l10n, log.sizeBytes),
              ),
              onTap: () => unawaited(_export(context)),
            ),
          ),
          GroupRow(
            key: const Key('setting-debug-log-clear'),
            icon: Icons.delete_outline_rounded,
            title: l10n.debugLogClear,
            onTap: () => unawaited(_clear(context)),
          ),
        ],
      ),
    );
  }

  Future<void> _export(BuildContext context) async {
    final toasts = Toasts.of(context);
    final l10n = context.l10n;
    // The iPad share sheet points at the row it came from.
    final box = context.findRenderObject() as RenderBox?;
    Rectangle<double>? origin;
    if (box != null) {
      final corner = box.localToGlobal(Offset.zero);
      origin = Rectangle(corner.dx, corner.dy, box.size.width, box.size.height);
    }
    final bool exported;
    try {
      exported = await log.export(origin: origin);
    } on Exception {
      // A full disk while copying, or the share sheet failing to open: say
      // so rather than leave the tap without an answer.
      toasts.failed(l10n.debugLogExportFailed);
      return;
    }
    if (!exported) toasts.failed(l10n.debugLogEmpty);
  }

  Future<void> _clear(BuildContext context) async {
    final toasts = Toasts.of(context);
    final l10n = context.l10n;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => GrDialog(
        title: l10n.debugLogClearTitle,
        message: l10n.debugLogClearBody,
        actions: [
          GrDialogAction(
            label: l10n.commonCancel,
            onPressed: () => Navigator.of(context).pop(false),
          ),
          GrDialogAction.destructive(
            key: const Key('debug-log-clear-confirm'),
            label: l10n.debugLogClearConfirm,
            onPressed: () => Navigator.of(context).pop(true),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await log.clear();
    } on Exception {
      toasts.failed(l10n.debugLogClearFailed);
      return;
    }
    toasts.done(l10n.debugLogCleared);
  }
}

/// `1234567` → `1.2 MB` in English; the log size shown next to Export.
String formatLogSize(AppLocalizations l10n, int bytes) {
  const kilobyte = 1024;
  const megabyte = 1024 * kilobyte;
  if (bytes < kilobyte) return l10n.debugLogSizeBytes(bytes);
  if (bytes < megabyte) return l10n.debugLogSizeKilobytes(bytes / kilobyte);
  return l10n.debugLogSizeMegabytes(bytes / megabyte);
}
