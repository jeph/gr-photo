import 'package:flutter/services.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/library/domain/shot.dart';
import 'package:grphoto/src/library/domain/shot_selection.dart';
import 'package:grphoto/src/library/presentation/desktop_shot_stage.dart';
import 'package:grphoto/src/library/presentation/library_context.dart';
import 'package:grphoto/src/library/presentation/shot_facts.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_button.dart';
import 'package:grphoto/src/shared/widgets/desktop_pressable.dart';
import 'package:grphoto/src/shared/widgets/desktop_scaffold.dart';
import 'package:grphoto/src/shared/widgets/desktop_shortcuts.dart';
import 'package:material_ui/material_ui.dart';

/// The desktop Library with one shot, the current one of [selection], as
/// large as fits, and the others in a strip below. The page rebuilds it with
/// [selection], which has a current shot.
class DesktopPhotoView extends StatelessWidget {
  const new({
    required this.serial,
    required this.selection,
    required this.playKey,
    required this.active,
    required this.onFill,
    required this.onCompare,
    super.key,
  });

  final String serial;
  final ShotSelection selection;
  final PlayKey playKey;

  /// A movie may play here.
  final bool active;

  /// Fills the window with the shot.
  final VoidCallback onFill;

  /// Null while the shots picked can't be compared.
  final VoidCallback? onCompare;

  @override
  Widget build(BuildContext context) => DesktopShortcuts(
    bindings: arrowKeysOf(context, selection),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Stack(
            children: [
              Positioned.fill(
                child: DesktopShotStage(
                  serial: serial,
                  selection: selection,
                  playKey: playKey,
                  active: active,
                ),
              ),
              PositionedDirectional(
                top: 14,
                end: 14,
                child: _FillButton(onPressed: onFill),
              ),
            ],
          ),
        ),
        _bar(context),
      ],
    ),
  );

  Widget _bar(BuildContext context) {
    final shot = selection.current;
    final aside = isNarrowDesktop(context) ? 158.0 : 200.0;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: GrColors.of(context).line)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Row(
          spacing: 12,
          children: [
            SizedBox(
              width: aside,
              child: shot == null ? null : _Name(shot: shot),
            ),
            Expanded(
              child: ClipRect(
                child: DesktopShotStrip(serial: serial, selection: selection),
              ),
            ),
            SizedBox(
              width: aside,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                spacing: 5,
                children: [
                  DesktopPickButton(selection: selection),
                  if (selection.picked) _picked(context),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _picked(BuildContext context) {
    final l10n = context.l10n;
    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      spacing: 10,
      children: [
        if (onCompare != null)
          DesktopTextButton(
            key: const Key('photo-compare'),
            label: l10n.libraryDesktopCompare,
            onPressed: onCompare,
          ),
        Flexible(
          child: DesktopTextButton(
            key: const Key('photo-drop-picks'),
            label: l10n.librarySelectedCount(
              selection.chosenOf(selection.shots).length,
            ),
            tooltip: l10n.libraryCancelSelection,
            icon: Icons.close_rounded,
            onPressed: selection.dropPicks,
          ),
        ),
      ],
    );
  }
}

/// Left and right, and up and down, go through the shots of [selection].
Map<ShortcutActivator, VoidCallback> arrowKeysOf(
  BuildContext context,
  ShotSelection selection,
) {
  final rtl = Directionality.of(context) == TextDirection.rtl;
  void previous() => selection.showBy(-1);
  void next() => selection.showBy(1);
  return {
    const SingleActivator(LogicalKeyboardKey.arrowLeft): rtl ? next : previous,
    const SingleActivator(LogicalKeyboardKey.arrowRight): rtl ? previous : next,
    const SingleActivator(LogicalKeyboardKey.arrowUp): previous,
    const SingleActivator(LogicalKeyboardKey.arrowDown): next,
  };
}

/// Adds the shot shown to those picked, or leaves it out
/// ([ShotSelection.pick]).
class DesktopPickButton extends StatelessWidget {
  const new({required this.selection}) : super(key: const Key('photo-pick'));

  final ShotSelection selection;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    final shot = selection.current;
    final picked = shot != null && selection.picked && selection.contains(shot);
    final label = picked
        ? l10n.libraryDesktopSelected
        : l10n.libraryDesktopSelect;
    return DesktopPressable(
      onPressed: selection.pick,
      radius: 16,
      label: label,
      selected: picked,
      builder: (context, press) => Container(
        height: 32,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: picked
              ? c.accentSoft
              : press.hovered
              ? c.s3
              : c.s2,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: picked ? c.accent : c.line2),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 7,
          children: [
            Icon(
              picked
                  ? Icons.check_circle_rounded
                  : Icons.radio_button_unchecked_rounded,
              size: 16,
              color: picked ? c.accent : c.t2,
            ),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            Text('S', style: GrFonts.monoStyle(context, color: c.t3)),
          ],
        ),
      ),
    );
  }
}

class _Name extends StatelessWidget {
  const new({required this.shot});

  final Shot shot;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final model = Provided.of<LibraryContext>(context).model;
    return ListenableBuilder(
      listenable: model,
      builder: (context, _) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            shot.base,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GrFonts.monoStyle(
              context,
              size: 13,
              weight: FontWeight.w500,
              color: c.t1,
            ),
          ),
          Text(
            ShotFacts.of(context, shot, model).taken,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, color: c.t2),
          ),
        ],
      ),
    );
  }
}

class _FillButton extends StatelessWidget {
  const new({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: GrColors.of(context).bg.withValues(alpha: .7),
      borderRadius: BorderRadius.circular(9),
    ),
    child: DesktopIconButton(
      key: const Key('photo-fill'),
      icon: Icons.open_in_full_rounded,
      tooltip: '${context.l10n.libraryDesktopWholeWindow} (F)',
      onPressed: onPressed,
    ),
  );
}
