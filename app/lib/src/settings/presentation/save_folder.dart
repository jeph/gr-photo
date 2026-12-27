import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/downloads/domain/media_saver.dart';
import 'package:grphoto/src/downloads/domain/save_destination.dart';
import 'package:grphoto/src/settings/domain/settings.dart';
import 'package:grphoto/src/shared/widgets/toast.dart';
import 'package:material_ui/material_ui.dart';

/// Asks for the folder downloads are saved to. Leaving the picker without
/// one changes nothing.
Future<void> pickSaveFolder(
  BuildContext context, {
  required SettingsController settings,
  required MediaSaver media,
}) async {
  final toasts = Toasts.of(context);
  final l10n = context.l10n;
  final SaveFolder? picked;
  try {
    picked = await media.pickFolder();
  } on MediaSaveException catch (e) {
    debugPrint('Picking a folder for downloads failed: $e');
    toasts.failed(l10n.settingsFolderPickFailed);
    return;
  }
  if (picked == null) return;
  final previous = settings.saveFolder;
  settings.saveFolder = picked;
  // Android knows a folder picked again by the id it had, and that
  // access is the one just taken.
  if (previous != null && previous.id != picked.id) {
    await _forget(previous, media);
  }
}

/// Saves downloads to the album again instead of the folder the user picked.
Future<void> leaveSaveFolder({
  required SettingsController settings,
  required MediaSaver media,
}) async {
  final folder = settings.saveFolder;
  if (folder == null) return;
  settings.saveFolder = null;
  await _forget(folder, media);
}

/// Gives up the access to [folder], which downloads no longer go to. A
/// failure only leaves the platform with access GR Photo does not use.
Future<void> _forget(SaveFolder folder, MediaSaver media) async {
  try {
    await media.forgetFolder(folder);
  } on MediaSaveException catch (e) {
    debugPrint('Giving up the access to a downloads folder failed: $e');
  }
}
