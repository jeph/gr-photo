import 'dart:io' show File;

import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/looks/domain/look_draft.dart';
import 'package:grphoto/src/looks/domain/look_save_exception.dart';
import 'package:grphoto/src/looks/domain/looks_model.dart';
import 'package:grphoto/src/looks/domain/looks_store.dart';
import 'package:grphoto/src/looks/domain/saved_look.dart';
import 'package:grphoto/src/looks/presentation/look_spec.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/gr_dialog.dart';
import 'package:grphoto/src/shared/widgets/gr_text_field.dart';
import 'package:grphoto/src/shared/widgets/image_orientation.dart';
import 'package:grphoto/src/shared/widgets/toast.dart';
import 'package:grphoto/src/shared/window/desktop_layout.dart';
import 'package:material_ui/material_ui.dart';

/// The picture standing for a look: the photo it was saved from, turned
/// upright by [orientation] ([SavedLook.photoOrientation]), or a swatch in
/// the colours of its base image.
class LookThumb extends StatelessWidget {
  const new({
    required this.photo,
    required this.look,
    super.key,
    this.orientation,
    this.pixels = 400,
  });

  /// How wide the photo is decoded, in pixels.
  final int pixels;

  /// The path of the photo; null shows the swatch.
  final String? photo;
  final Look? look;
  final int? orientation;

  @override
  Widget build(BuildContext context) {
    final photo = this.photo;
    if (photo != null) {
      return ExifOrientation(
        orientation: orientation ?? 1,
        child: Image.file(
          File(photo),
          fit: BoxFit.cover,
          cacheWidth: pixels,
          errorBuilder: (_, _, _) => _Swatch(look: look),
        ),
      );
    }
    return _Swatch(look: look);
  }
}

class _Swatch extends StatelessWidget {
  const new({required this.look});

  final Look? look;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final base = look?.base;
    final colors = base == null ? [c.s3, c.s2] : swatchColors(base);
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: colors,
        ),
      ),
      child: Center(
        child: Icon(
          Icons.tune_rounded,
          size: 20,
          color: Colors.white.withValues(alpha: .7),
        ),
      ),
    );
  }
}

class PhotoTag extends StatelessWidget {
  const new(this.text, {super.key, this.icon});

  final String text;

  /// A sign before the text, for a tag that does something when tapped.
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final icon = this.icon;
    final label = Text(
      text,
      style: const TextStyle(
        fontFamily: GrFonts.mono,
        fontSize: 10,
        fontWeight: FontWeight.w600,
        color: Colors.white,
      ),
    );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: GrColors.photoBadgeScrim,
        borderRadius: BorderRadius.circular(6),
      ),
      child: icon == null
          ? label
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 12, color: Colors.white),
                const SizedBox(width: 4),
                label,
              ],
            ),
    );
  }
}

class MiniTag extends StatelessWidget {
  const new(this.text, {super.key, this.accent = false});

  final String text;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: accent ? c.accent.withValues(alpha: .16) : c.s3,
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w600,
          color: accent ? c.accent : c.t2,
        ),
      ),
    );
  }
}

/// Which Custom slots hold a saved look ([LooksModel.slotsHolding]), or that
/// it is only saved.
class SavedLookTags extends StatelessWidget {
  const new({required this.inSlots, super.key});

  final List<int> inSlots;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    if (inSlots.isEmpty) return MiniTag(l10n.looksTagSaved);
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 4,
      children: [
        for (final n in inSlots) MiniTag(l10n.looksTagInSlot(n), accent: true),
      ],
    );
  }
}

/// What is under the finger or the pointer while [saved] is dragged onto a
/// slot.
class LookDragPicture extends StatelessWidget {
  const new({
    required this.photo,
    required this.saved,
    super.key,
    this.size = const Size.square(72),
  });

  /// The path of the look's photo, if it has one.
  final String? photo;
  final SavedLook saved;
  final Size size;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.transparent,
    child: Container(
      width: size.width,
      height: size.height,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(color: GrColors.of(context).shadow, blurRadius: 18),
        ],
      ),
      child: LookThumb(
        photo: photo,
        orientation: saved.photoOrientation,
        look: saved.look,
      ),
    ),
  );
}

/// Asks before loading [look] under [name] into slot [number], naming what
/// it replaces and what the camera will call it when that differs
/// ([cameraLookName]), then loads it and says so in a toast. Returns whether
/// the camera took it; a refusal reaches [LooksModel.refusals].
Future<bool> confirmAndLoad(
  BuildContext context,
  LooksModel model, {
  required String name,
  required Look look,
  required int number,
}) async {
  final current = model.slots?[number - 1];
  final base = look.base;
  final cameraName = base == null ? name : cameraLookName(name, base);
  final l10n = context.l10n;
  final toasts = Toasts.of(context);
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => GrDialog(
      title: l10n.looksLoadConfirmTitle(name, number),
      message: [
        if (current == null || current.name.isEmpty)
          l10n.looksLoadConfirmBody(number)
        else
          l10n.looksLoadConfirmReplaces(number, current.name),
        if (cameraName != name) l10n.looksLoadConfirmCameraName(cameraName),
      ].join('\n\n'),
      actions: [
        GrDialogAction(
          label: l10n.commonCancel,
          onPressed: () => Navigator.pop(context, false),
        ),
        GrDialogAction.answer(
          key: const Key('looks-load-confirm'),
          label: l10n.looksLoadInto(number),
          onPressed: () => Navigator.pop(context, true),
        ),
      ],
    ),
  );
  if (ok != true) return false;
  final loaded = await model.load(number, name: name, look: look);
  if (loaded) toasts.done(l10n.looksLoaded(name, number));
  return loaded;
}

/// Says that the camera did not take a look.
void showLoadRefusal(BuildContext context, LoadRefusal refusal) {
  final l10n = context.l10n;
  final code = refusal.code;
  Toasts.of(context).failed(
    code == null
        ? l10n.looksLoadFailed(refusal.slot)
        : l10n.looksLoadFailedWithCode(refusal.slot, code),
  );
}

/// A new look for [model]'s page: the first base image it can be given
/// ([LooksModel.basesFor]), with every adjustment neutral and the header of
/// [LooksModel.template] when there is one.
LookToEdit newLook(AppLocalizations l10n, LooksModel model) {
  final template = model.template;
  final base = model.basesFor(template ?? Look.onBase(LookBase.standard)).first;
  return LookToEdit.unsaved(
    name: baseLabel(l10n, base),
    look: Look.onBase(base, template: template),
  );
}

/// Saves [draft], asking for the name of one that is not in the library yet,
/// and says how it went.
Future<void> saveLook(BuildContext context, LookDraft draft) async {
  final l10n = context.l10n;
  final toasts = Toasts.of(context);
  final name = await _storeNamed(
    context,
    draft.saved != null
        ? Future.syncValue(draft.name)
        : askLookName(context, initial: draft.name),
    draft.save,
  );
  if (name != null) toasts.done(l10n.looksSaved(name));
}

/// Asks for a new name for [saved] and stores it.
Future<void> renameSavedLook(
  BuildContext context,
  LooksStore store,
  SavedLook saved,
) => _storeNamed(
  context,
  askLookName(context, initial: saved.name),
  (name) => store.update(saved.copyWith(name: name)),
);

/// Runs [store] with the look's name once [asked] has answered, and says why
/// when the library or the phone's storage refuses it. Returns the name when
/// the look is stored.
///
/// The look is stored even when [context] is gone by then: unfolding a phone
/// while the name is asked for builds the page under the dialog anew.
Future<String?> _storeNamed(
  BuildContext context,
  Future<String?> asked,
  Future<void> Function(String name) store,
) async {
  final l10n = context.l10n;
  final toasts = Toasts.of(context);
  final name = await asked;
  if (name == null) return null;
  try {
    await store(name);
    return name;
  } on LookConflict catch (conflict) {
    if (context.mounted) await showLookConflict(context, conflict);
  } on LookSaveException {
    toasts.failed(l10n.looksSaveFailed(name, thisDevice));
  }
  return null;
}

/// Null when cancelled.
Future<String?> askLookName(
  BuildContext context, {
  required String initial,
}) async {
  final name = await showDialog<String>(
    context: context,
    builder: (context) => _LookNameDialog(initial: initial),
  );
  final trimmed = name?.trim();
  return trimmed == null || trimmed.isEmpty ? null : trimmed;
}

/// The dialog of [askLookName]. It owns the field's controller because it is
/// still built after it answers, while it leaves the screen.
class _LookNameDialog extends StatefulWidget {
  const new({required this.initial});

  final String initial;

  @override
  State<_LookNameDialog> createState() => _LookNameDialogState();
}

class _LookNameDialogState extends State<_LookNameDialog> {
  late final TextEditingController _name = TextEditingController(
    text: widget.initial,
  );

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return GrDialog(
      title: l10n.looksNameTitle,
      content: GrTextField(
        key: const Key('looks-name-field'),
        controller: _name,
        autofocus: true,
        maxLength: lookNameMaxLength,
        onSubmitted: (v) => Navigator.pop(context, v),
      ),
      actions: [
        GrDialogAction(
          label: l10n.commonCancel,
          onPressed: () => Navigator.pop(context),
        ),
        GrDialogAction.answer(
          key: const Key('looks-name-ok'),
          label: l10n.looksNameSave,
          onPressed: () => Navigator.pop(context, _name.text),
        ),
      ],
    );
  }
}

/// Says why a look was not saved: the saved look [conflict] names has its
/// name, its settings or both.
Future<void> showLookConflict(BuildContext context, LookConflict conflict) {
  final l10n = context.l10n;
  final other = conflict.other.name;
  final exists = conflict.kind == LookConflictKind.nameAndSettings;
  return showDialog<void>(
    context: context,
    builder: (context) => GrDialog(
      key: Key('looks-conflict:${conflict.kind.name}'),
      title: exists ? l10n.looksConflictExistsTitle : l10n.looksConflictTitle,
      message: switch (conflict.kind) {
        LookConflictKind.nameAndSettings => l10n.looksConflictExistsBody(other),
        LookConflictKind.settings => l10n.looksConflictSettingsBody(other),
        LookConflictKind.name => l10n.looksConflictNameBody(other),
      },
      actions: [
        GrDialogAction.answer(
          key: const Key('looks-conflict-ok'),
          label: l10n.looksConflictOk,
          onPressed: () => Navigator.pop(context),
        ),
      ],
    ),
  );
}

/// Asks before deleting [saved], then deletes it. Returns whether it is gone.
Future<bool> confirmAndDelete(
  BuildContext context,
  LooksStore store,
  SavedLook saved,
) async {
  final l10n = context.l10n;
  final toasts = Toasts.of(context);
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => GrDialog(
      title: l10n.looksDeleteTitle(saved.name),
      message: l10n.looksDeleteBody,
      actions: [
        GrDialogAction(
          label: l10n.commonCancel,
          onPressed: () => Navigator.pop(context, false),
        ),
        GrDialogAction.destructive(
          key: const Key('looks-delete-confirm'),
          label: l10n.looksDelete,
          onPressed: () => Navigator.pop(context, true),
        ),
      ],
    ),
  );
  if (ok != true) return false;
  try {
    await store.delete(saved);
    return true;
  } on LookSaveException {
    toasts.failed(l10n.looksDeleteFailed(saved.name, thisDevice));
    return false;
  }
}
