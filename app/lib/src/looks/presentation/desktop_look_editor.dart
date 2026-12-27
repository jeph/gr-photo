import 'dart:async';

import 'package:flutter/services.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/looks/domain/look_draft.dart';
import 'package:grphoto/src/looks/domain/looks_model.dart';
import 'package:grphoto/src/looks/presentation/desktop_look_controls.dart';
import 'package:grphoto/src/looks/presentation/desktop_look_load.dart';
import 'package:grphoto/src/looks/presentation/look_compare.dart';
import 'package:grphoto/src/looks/presentation/look_preview_photos.dart';
import 'package:grphoto/src/looks/presentation/look_spec.dart';
import 'package:grphoto/src/looks/presentation/look_widgets.dart';
import 'package:grphoto/src/navigation/domain/desktop_navigation.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_button.dart';
import 'package:grphoto/src/shared/widgets/desktop_menu.dart';
import 'package:grphoto/src/shared/widgets/desktop_pressable.dart';
import 'package:grphoto/src/shared/widgets/desktop_scaffold.dart';
import 'package:grphoto/src/shared/widgets/desktop_segmented.dart';
import 'package:grphoto/src/shared/widgets/desktop_shortcuts.dart';
import 'package:grphoto/src/shared/widgets/gr_dialog.dart';
import 'package:grphoto/src/shared/widgets/image_orientation.dart';
import 'package:material_ui/material_ui.dart';

/// The look editor in the desktop window, in the place of the Looks page: the
/// comparison with the photos to preview on under it, and every parameter
/// beside it. Leaving it with changes that are not saved asks first, however
/// the user leaves ([DesktopNavigation.askBeforeLeaving]).
class DesktopLookEditor extends StatefulWidget {
  const new({
    required this.model,
    required this.start,
    required this.onClose,
    super.key,
  });

  final LooksModel model;
  final LookToEdit start;
  final VoidCallback onClose;

  @override
  State<DesktopLookEditor> createState() => _DesktopLookEditorState();
}

enum _Leave { discard, save }

class _DesktopLookEditorState extends State<DesktopLookEditor> {
  late final DesktopNavigation _navigation = Provided.of(context);
  late final LookDraft _draft = LookDraft(widget.model, widget.start);
  late final PreviewPhotos _photos = PreviewPhotos.of(
    widget.model,
    widget.start.saved,
  );
  late final VoidCallback _stopAsking;

  /// Which of [_photos] the user picked ([PreviewPhotos.shown]).
  int? _picked;
  LookCompareMode _mode = LookCompareMode.slide;

  @override
  void initState() {
    super.initState();
    _stopAsking = _navigation.askBeforeLeaving(_mayLeave);
  }

  @override
  void didUpdateWidget(DesktopLookEditor old) {
    super.didUpdateWidget(old);
    _draft.model = widget.model;
  }

  @override
  void dispose() {
    _stopAsking();
    _draft.dispose();
    super.dispose();
  }

  /// Closes the editor when there was something to ask about: the changes are
  /// saved or given up then.
  Future<bool> _mayLeave() async {
    if (!_draft.changed) return true;
    final l10n = context.l10n;
    final answer = await showDialog<_Leave>(
      context: context,
      builder: (context) => GrDialog(
        key: const Key('look-leave'),
        title: l10n.looksLeaveTitle(_draft.name),
        message: l10n.looksLeaveBody,
        actions: [
          GrDialogAction(
            key: const Key('look-leave-cancel'),
            label: l10n.commonCancel,
            onPressed: () => Navigator.pop(context),
          ),
          GrDialogAction(
            key: const Key('look-leave-discard'),
            label: l10n.looksLeaveDiscard,
            onPressed: () => Navigator.pop(context, _Leave.discard),
          ),
          GrDialogAction.answer(
            key: const Key('look-leave-save'),
            label: l10n.looksSave,
            onPressed: () => Navigator.pop(context, _Leave.save),
          ),
        ],
      ),
    );
    if (answer == null) return false;
    if (answer == _Leave.save && mounted) {
      await saveLook(context, _draft);
      if (_draft.changed) return false;
    }
    widget.onClose();
    return true;
  }

  Future<void> _back() async {
    if (await _navigation.mayLeave()) widget.onClose();
  }

  void _save() {
    if (_draft.unsaved) unawaited(saveLook(context, _draft));
  }

  Future<void> _rename() async {
    final name = await askLookName(context, initial: _draft.name);
    if (name != null) _draft.rename(name);
  }

  @override
  Widget build(BuildContext context) => DesktopShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.escape): () =>
          unawaited(_back()),
      const SingleActivator(LogicalKeyboardKey.keyS, meta: true): _save,
    },
    child: ListenableBuilder(
      listenable: Listenable.merge([widget.model, _draft]),
      builder: (context, _) {
        final l10n = context.l10n;
        return DesktopScaffold(
          key: const Key('look-editor'),
          leading: DesktopIconButton(
            key: const Key('look-editor-back'),
            icon: Icons.arrow_back_rounded,
            tooltip: MaterialLocalizations.of(context).backButtonTooltip,
            onPressed: () => unawaited(_back()),
          ),
          title: _draft.name,
          tools: [
            DesktopIconButton(
              key: const Key('look-rename'),
              icon: Icons.edit_outlined,
              tooltip: l10n.looksRename,
              onPressed: () => unawaited(_rename()),
            ),
          ],
          actions: [
            _modeSwitch(l10n),
            if (widget.model.onCamera) _loadMenu(l10n),
            DesktopButton.primary(
              key: const Key('look-save'),
              label: l10n.looksSave,
              onPressed: _draft.unsaved ? _save : null,
            ),
          ],
          body: _preview(context),
          sidePanel: _controls(context),
        );
      },
    ),
  );

  Widget _modeSwitch(AppLocalizations l10n) =>
      DesktopSegmented<LookCompareMode>(
        selected: _mode,
        onSelect: (mode) => setState(() => _mode = mode),
        segments: [
          DesktopSegment(
            LookCompareMode.slide,
            label: l10n.looksCompareSlide,
            icon: Icons.compare_rounded,
            named: false,
          ),
          DesktopSegment(
            LookCompareMode.sideBySide,
            label: l10n.looksCompareSideBySide,
            icon: Icons.view_column_outlined,
            named: false,
          ),
          DesktopSegment(
            LookCompareMode.single,
            label: l10n.looksCompareSingle,
            icon: Icons.crop_din_rounded,
            named: false,
          ),
        ],
      );

  Widget _loadMenu(AppLocalizations l10n) {
    final model = widget.model;
    final actions = loadLookActions(
      context,
      model,
      name: _draft.name,
      look: _draft.look,
    );
    return DesktopActionMenu(
      actions: actions,
      builder: (context, open) => DesktopButton(
        key: const Key('look-load'),
        label: l10n.looksLoadIntoMenu,
        // A single command needs no menu.
        onPressed: actions.length == 1
            ? actions.single.onSelected
            : _draft.canLoad
            ? open
            : null,
      ),
    );
  }

  Widget _preview(BuildContext context) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    final shown = _photos.shown(l10n, _draft.look, picked: _picked);
    return ColoredBox(
      color: c.s1,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ColoredBox(
              color: Colors.black,
              child: LookCompare(
                photo: _photos.photos[shown.index],
                // A photo whose own look cannot be undone for this look has
                // no preview: it is shown as it was taken.
                look: shown.fit == LookSourceFit.unusable ? null : _draft.look,
                mode: _mode,
              ),
            ),
          ),
          if (shown.note case final note?)
            Padding(
              key: const Key('look-preview-note'),
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              child: Text(
                note,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: c.t2),
              ),
            ),
          _PhotoStrip(
            photos: _photos,
            selected: shown.index,
            onSelect: (i) => setState(() => _picked = i),
          ),
        ],
      ),
    );
  }

  Widget _controls(BuildContext context) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    final look = _draft.look;
    final small = TextStyle(fontSize: 12, color: c.t2);
    return DesktopSidePanel(
      gap: 18,
      children: [
        DesktopLookBase(
          name: lookBaseLabel(l10n, look),
          bases: _draft.bases,
          selected: look.base,
          onSelect: _draft.setBase,
        ),
        if (_draft.notOffered)
          Text(
            l10n.looksNotOffered(lookBaseLabel(l10n, look)),
            key: const Key('look-not-offered'),
            style: small,
          ),
        if (look.base == null) Text(l10n.looksUnreadable, style: small),
        for (final MapEntry(key: group, value: parameters) in parametersByGroup(
          look,
        ).entries)
          DesktopLookGroup(
            label: groupLabel(l10n, group),
            children: [
              for (final p in parameters)
                DesktopLookParameter(
                  key: ValueKey('look-param:${p.name}'),
                  parameter: p,
                  base: look.base,
                  value: look.valueOf(p)!,
                  onChanged: (value) => _draft.setValue(p, value),
                ),
            ],
          ),
      ],
    );
  }
}

/// The photos the look can be previewed on, under the comparison. They share
/// its width, so all of them are in view.
class _PhotoStrip extends StatelessWidget {
  const new({
    required this.photos,
    required this.selected,
    required this.onSelect,
  });

  static const Size _largest = Size(81, 54);
  static const double _radius = 5;

  /// Enough for the short side of a 3:2 photo to fill a picture on a Retina
  /// display.
  static const int _pixels = 240;

  final PreviewPhotos photos;
  final int selected;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final labels = photos.labels(context.l10n);
    return Padding(
      padding: const EdgeInsets.all(14),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        spacing: 6,
        children: [
          for (final (i, photo) in photos.photos.indexed)
            Flexible(
              child: ConstrainedBox(
                constraints: BoxConstraints.loose(_largest),
                child: AspectRatio(
                  aspectRatio: _largest.aspectRatio,
                  child: _small(
                    context,
                    i,
                    photo,
                    label: labels[i],
                    own: i == 0 && photos.ownFirst,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _small(
    BuildContext context,
    int i,
    PreviewPhoto photo, {
    required String label,
    required bool own,
  }) {
    final chosen = i == selected;
    return DesktopPressable(
      key: ValueKey('look-photo:$i'),
      radius: _radius,
      label: label,
      tooltip: label,
      selected: chosen,
      onPressed: () => onSelect(i),
      builder: (context, press) => Opacity(
        opacity: chosen || press.hovered ? 1 : .72,
        child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(_radius),
          ),
          foregroundDecoration: BoxDecoration(
            borderRadius: BorderRadius.circular(_radius),
            border: chosen
                ? Border.all(color: GrColors.of(context).accent, width: 2)
                : null,
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              ExifOrientation(
                orientation: photo.orientation ?? 1,
                child: Image(
                  image: photo.decodedSmall(_pixels),
                  fit: BoxFit.cover,
                ),
              ),
              if (own)
                const PositionedDirectional(
                  end: 4,
                  bottom: 4,
                  child: Icon(
                    Icons.bookmark_rounded,
                    key: Key('look-photo-own'),
                    size: 14,
                    color: Colors.white,
                    shadows: [Shadow(blurRadius: 4)],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
