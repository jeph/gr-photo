import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/cameras/domain/saved_camera.dart';
import 'package:grphoto/src/shared/widgets/gr_dialog.dart';
import 'package:grphoto/src/shared/window/desktop_layout.dart';
import 'package:material_ui/material_ui.dart';

/// Asks whether to forget [camera], saying what that deletes; true when the
/// user agrees.
Future<bool> confirmForgetCamera(
  BuildContext context,
  SavedCamera camera,
) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => GrDialog(
      title: context.l10n.camerasDetailsForgetTitle(camera.name),
      message: context.l10n.camerasDetailsForgetMessage(thisDevice),
      actions: [
        GrDialogAction(
          label: context.l10n.camerasDetailsForgetCancel,
          onPressed: () => Navigator.of(context).pop(false),
        ),
        GrDialogAction.destructive(
          key: const Key('camera-forget-confirm'),
          label: context.l10n.camerasDetailsForgetConfirm,
          onPressed: () => Navigator.of(context).pop(true),
        ),
      ],
    ),
  );
  return confirmed ?? false;
}
