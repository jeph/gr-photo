import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/cameras/domain/camera_store.dart';
import 'package:grphoto/src/cameras/domain/saved_camera.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/widgets/gr_dialog.dart';
import 'package:grphoto/src/shared/widgets/gr_text_field.dart';
import 'package:material_ui/material_ui.dart';

/// The longest name a camera can be given.
const cameraNameLength = 32;

Future<void> showRenameCameraDialog(
  BuildContext context,
  SavedCamera camera,
) async {
  final cameras = Provided.of<CameraStore>(context);
  final name = await showDialog<String>(
    context: context,
    builder: (_) => _RenameDialog(initial: camera.name),
  );
  if (name == null) return;
  await cameras.rename(camera.serial, name);
}

/// Gives the camera [serial] the name [typed] on the page that says it was
/// added, unless that is empty or the one it has. A name that can't be
/// written must not keep the page open: the log has it, and the next change
/// writes the name too.
Future<void> saveTypedCameraName(
  CameraStore cameras, {
  required String serial,
  required String typed,
}) async {
  final name = typed.trim();
  if (name.isEmpty) return;
  if (!cameras.cameras.any((c) => c.serial == serial && c.name != name)) return;
  try {
    await cameras.rename(serial, name);
  } on Object {
    return;
  }
}

class _RenameDialog extends StatefulWidget {
  const new({required this.initial});

  final String initial;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final TextEditingController _text = TextEditingController(
    text: widget.initial,
  );

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _save() {
    final name = _text.text.trim();
    if (name.isEmpty) return;
    Navigator.of(context).pop(name);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _text,
    builder: (context, _) => GrDialog(
      title: context.l10n.connectionRenameTitle,
      content: GrTextField(
        key: const Key('camera-rename-field'),
        controller: _text,
        autofocus: true,
        maxLength: cameraNameLength,
        textCapitalization: TextCapitalization.words,
        onSubmitted: (_) => _save(),
      ),
      actions: [
        GrDialogAction(
          label: context.l10n.connectionRenameCancel,
          onPressed: () => Navigator.of(context).pop(),
        ),
        GrDialogAction.answer(
          key: const Key('camera-rename-save'),
          label: context.l10n.connectionRenameSave,
          onPressed: _text.text.trim().isEmpty ? null : _save,
        ),
      ],
    ),
  );
}
