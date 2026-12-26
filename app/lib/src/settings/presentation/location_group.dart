import 'dart:async';

import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/geotag/domain/geotag_controller.dart';
import 'package:grphoto/src/shared/widgets/gr_dialog.dart';
import 'package:grphoto/src/shared/widgets/group.dart';
import 'package:grphoto/src/shared/widgets/toast.dart';
import 'package:material_ui/material_ui.dart';

/// Settings' Location group. The location history is one for all cameras;
/// the switch for background geotagging is in each camera's details.
class LocationGroup extends StatelessWidget {
  const new({required this.geotag, super.key});

  final GeotagController geotag;

  Future<void> _delete(BuildContext context) async {
    final toasts = Toasts.of(context);
    final l10n = context.l10n;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => GrDialog(
        title: l10n.settingsDeleteHistoryTitle,
        message: l10n.settingsDeleteHistoryBody,
        actions: [
          GrDialogAction(
            label: l10n.commonCancel,
            onPressed: () => Navigator.of(context).pop(false),
          ),
          GrDialogAction.destructive(
            key: const Key('location-history-delete-confirm'),
            label: l10n.settingsDeleteHistoryConfirm,
            onPressed: () => Navigator.of(context).pop(true),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    if (await geotag.deleteHistory()) {
      toasts.done(l10n.settingsDeleteHistoryDone);
    } else {
      toasts.failed(l10n.settingsDeleteHistoryFailed);
    }
  }

  @override
  Widget build(BuildContext context) => GroupBox(
    children: [
      GroupRow(
        key: const Key('setting-location-history-delete'),
        icon: Icons.delete_outline_rounded,
        title: context.l10n.settingsDeleteHistory,
        onTap: () => unawaited(_delete(context)),
      ),
    ],
  );
}
