import 'dart:async';

import 'package:flutter/services.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/downloads/domain/media_saver.dart';
import 'package:grphoto/src/settings/domain/settings.dart';
import 'package:grphoto/src/settings/presentation/save_folder.dart';
import 'package:grphoto/src/shared/widgets/gr_dialog.dart';
import 'package:grphoto/src/shared/widgets/gr_text_field.dart';
import 'package:grphoto/src/shared/widgets/group.dart';
import 'package:grphoto/src/shared/widgets/trailing_fit.dart';
import 'package:material_ui/material_ui.dart';

/// Settings' Downloads group: downloads go to an album in the phone's photo
/// library until Save to a folder is switched on.
class DownloadsGroup extends StatelessWidget {
  const new({
    required this.settings,
    required this.media,
    required this.album,
    super.key,
  });

  final SettingsController settings;

  /// Asks for the folder and holds the access to it.
  final MediaSaver media;

  /// The album downloads are saved to while no folder is picked.
  final String album;

  Future<void> _rename(BuildContext context) async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _AlbumNameDialog(initial: album),
    );
    if (name == null) return;
    settings.albumName = name;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final folder = settings.saveFolder;
    void toggle() => unawaited(
      folder == null
          ? pickSaveFolder(context, settings: settings, media: media)
          : leaveSaveFolder(settings: settings, media: media),
    );
    return GroupBox(
      children: [
        GroupRow(
          key: const Key('setting-save-to-folder'),
          icon: Icons.folder_outlined,
          title: l10n.settingsSaveToFolder,
          subtitle: l10n.settingsSaveToFolderSubtitle,
          trailing: Switch(
            key: const Key('setting-save-to-folder-switch'),
            value: folder != null,
            onChanged: (_) => toggle(),
          ),
          onTap: toggle,
        ),
        if (folder == null)
          GroupRow(
            key: const Key('setting-album'),
            icon: Icons.photo_album_outlined,
            title: l10n.settingsAlbum,
            subtitle: l10n.settingsAlbumSubtitle,
            trailing: TrailingFit.value(context, album),
            chevron: true,
            onTap: () => unawaited(_rename(context)),
          )
        else
          GroupRow(
            key: const Key('setting-folder'),
            icon: Icons.folder_open_outlined,
            title: l10n.settingsFolder,
            trailing: TrailingFit.value(context, folder.name),
            chevron: true,
            onTap: () => unawaited(
              pickSaveFolder(context, settings: settings, media: media),
            ),
          ),
      ],
    );
  }
}

class _AlbumNameDialog extends StatefulWidget {
  const new({required this.initial});

  final String initial;

  @override
  State<_AlbumNameDialog> createState() => _AlbumNameDialogState();
}

class _AlbumNameDialogState extends State<_AlbumNameDialog> {
  late final TextEditingController _text = TextEditingController(
    text: widget.initial,
  );

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _save() {
    final name = cleanAlbumName(_text.text);
    if (name.isEmpty) return;
    Navigator.of(context).pop(name);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _text,
    builder: (context, _) => GrDialog(
      title: context.l10n.settingsAlbumTitle,
      message: context.l10n.settingsAlbumNote,
      content: GrTextField(
        key: const Key('album-name-field'),
        controller: _text,
        autofocus: true,
        maxLength: 50,
        inputFormatters: [FilteringTextInputFormatter.deny(albumNameForbidden)],
        textCapitalization: TextCapitalization.words,
        onSubmitted: (_) => _save(),
      ),
      actions: [
        GrDialogAction(
          label: context.l10n.commonCancel,
          onPressed: () => Navigator.of(context).pop(),
        ),
        GrDialogAction.answer(
          key: const Key('album-name-save'),
          label: context.l10n.settingsAlbumSave,
          onPressed: cleanAlbumName(_text.text).isEmpty ? null : _save,
        ),
      ],
    ),
  );
}
