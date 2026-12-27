import 'dart:async';

import 'package:flutter/services.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/library/domain/shot.dart';
import 'package:grphoto/src/library/domain/shot_selection.dart';
import 'package:grphoto/src/library/presentation/desktop_photo_view.dart';
import 'package:grphoto/src/library/presentation/desktop_shot_download.dart';
import 'package:grphoto/src/library/presentation/desktop_shot_stage.dart';
import 'package:grphoto/src/library/presentation/shot_cell.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_button.dart';
import 'package:grphoto/src/shared/widgets/desktop_shortcuts.dart';
import 'package:grphoto/src/shared/widgets/window_drag_area.dart';
import 'package:material_ui/material_ui.dart';

/// The current shot of [selection] on black, over the whole desktop window.
/// Its few controls show while the mouse moves. Closes itself once there is
/// no shot.
class DesktopWholePhoto extends StatefulWidget {
  const new({required this.serial, required this.selection, super.key});

  final String serial;
  final ShotSelection selection;

  static Future<void> open(
    BuildContext context, {
    required String serial,
    required ShotSelection selection,
  }) => coverDesktopWindow(
    context,
    name: 'desktop-whole-photo',
    page: DesktopWholePhoto(serial: serial, selection: selection),
  );

  @override
  State<DesktopWholePhoto> createState() => _DesktopWholePhotoState();
}

class _DesktopWholePhotoState extends State<DesktopWholePhoto> {
  /// How long the controls stay after the mouse stopped \[design\].
  static const _rest = Duration(milliseconds: 2200);
  static const double _controlsHeight = 48;
  static const double _controlsInset = 18;

  final _playKey = PlayKey();
  Timer? _resting;
  bool _controlsShown = true;
  bool _overControls = false;

  @override
  void initState() {
    super.initState();
    widget.selection.addListener(_onSelection);
    _wake();
  }

  @override
  void dispose() {
    widget.selection.removeListener(_onSelection);
    _resting?.cancel();
    _playKey.dispose();
    super.dispose();
  }

  void _onSelection() {
    if (widget.selection.current == null) _close();
  }

  void _close() => uncoverDesktopWindow(context);

  void _wake() {
    if (!_controlsShown) setState(() => _controlsShown = true);
    _resting?.cancel();
    _resting = Timer(_rest, () {
      if (!_overControls) setState(() => _controlsShown = false);
    });
  }

  void _pick() {
    widget.selection.pick();
    _wake();
  }

  void _space() {
    if (widget.selection.current?.isVideo ?? false) {
      _playKey.press();
    } else {
      _close();
    }
  }

  @override
  Widget build(BuildContext context) => DesktopShortcuts(
    bindings: {
      ...arrowKeysOf(context, widget.selection),
      for (final key in const [
        LogicalKeyboardKey.escape,
        LogicalKeyboardKey.keyF,
        LogicalKeyboardKey.enter,
        LogicalKeyboardKey.numpadEnter,
      ])
        SingleActivator(key, includeRepeats: false): _close,
      const SingleActivator(LogicalKeyboardKey.space, includeRepeats: false):
          _space,
      const SingleActivator(LogicalKeyboardKey.keyS, includeRepeats: false):
          _pick,
    },
    child: AroundPhoto(
      child: MouseRegion(
        cursor: _controlsShown ? MouseCursor.defer : SystemMouseCursors.none,
        onHover: (_) => _wake(),
        child: ListenableBuilder(
          listenable: widget.selection,
          builder: (context, _) {
            final shot = widget.selection.current;
            return shot == null
                ? const SizedBox.expand()
                : _page(context, shot);
          },
        ),
      ),
    ),
  );

  Widget _page(BuildContext context, Shot shot) {
    final selection = widget.selection;
    return Stack(
      children: [
        Positioned.fill(
          child: Padding(
            // The movie's own controls are along its lower edge.
            padding: shot.isVideo
                ? const EdgeInsets.only(
                    bottom: _controlsHeight + 2 * _controlsInset,
                  )
                : EdgeInsets.zero,
            child: DesktopShotStage(
              serial: widget.serial,
              selection: selection,
              playKey: _playKey,
              arrowsShown: _controlsShown,
            ),
          ),
        ),
        const Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: WindowDragArea.titleBarHeight,
          child: WindowDragArea(child: SizedBox.expand()),
        ),
        if (selection.picked && selection.contains(shot))
          PositionedDirectional(
            top: 18,
            end: 18,
            child: cellBadge(GrColors.of(context), CellMark.selected)!,
          ),
        Positioned(
          left: 0,
          right: 0,
          bottom: _controlsInset,
          child: Center(
            child: AnimatedOpacity(
              opacity: _controlsShown ? 1 : 0,
              duration: const Duration(milliseconds: 200),
              child: IgnorePointer(
                ignoring: !_controlsShown,
                child: _controls(context, shot),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _controls(BuildContext context, Shot shot) {
    final c = GrColors.of(context);
    final selection = widget.selection;
    return MouseRegion(
      onEnter: (_) => _overControls = true,
      onExit: (_) => _overControls = false,
      child: Container(
        height: _controlsHeight,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: c.s1.withValues(alpha: .92),
          borderRadius: BorderRadius.circular(_controlsHeight / 2),
          border: Border.all(color: c.line2),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 10,
          children: [
            DesktopIconButton(
              key: const Key('whole-photo-close'),
              icon: Icons.close_fullscreen_rounded,
              tooltip: MaterialLocalizations.of(context).backButtonTooltip,
              onPressed: _close,
            ),
            Text(
              shot.base,
              style: GrFonts.monoStyle(
                context,
                size: 13,
                weight: FontWeight.w500,
                color: c.t1,
              ),
            ),
            DesktopPickButton(selection: selection),
            if (selection.picked)
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 10),
                child: Text(
                  context.l10n.librarySelectedCount(
                    selection.chosenOf(selection.shots).length,
                  ),
                  style: TextStyle(color: c.t2),
                ),
              )
            else
              DesktopShotDownloadButton(serial: widget.serial, shot: shot),
          ],
        ),
      ),
    );
  }
}
