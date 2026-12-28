import 'package:flutter/services.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/library/domain/shot.dart';
import 'package:grphoto/src/library/domain/shot_selection.dart';
import 'package:grphoto/src/library/presentation/desktop_pick_button.dart';
import 'package:grphoto/src/library/presentation/desktop_shot_download.dart';
import 'package:grphoto/src/library/presentation/desktop_shot_panel.dart';
import 'package:grphoto/src/library/presentation/desktop_shot_stage.dart';
import 'package:grphoto/src/library/presentation/library_context.dart';
import 'package:grphoto/src/library/presentation/shot_facts.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_button.dart';
import 'package:grphoto/src/shared/widgets/desktop_scaffold.dart';
import 'package:grphoto/src/shared/widgets/desktop_shortcuts.dart';
import 'package:grphoto/src/shared/widgets/window_drag_area.dart';
import 'package:material_ui/material_ui.dart';

/// The one way the desktop app enlarges a photo: the current shot of
/// [selection] on black, over the whole window, with the others in a strip
/// below. Closes itself once there is no shot.
class DesktopWholePhoto extends StatefulWidget {
  const new({
    required this.serial,
    required this.selection,
    this.choosing = true,
    super.key,
  });

  final String serial;
  final ShotSelection selection;

  /// Shots can be chosen here, for a page that shows afterwards which are.
  final bool choosing;

  static Future<void> open(
    BuildContext context, {
    required String serial,
    required ShotSelection selection,
    bool choosing = true,
  }) => coverDesktopWindow(
    context,
    name: 'desktop-whole-photo',
    page: DesktopWholePhoto(
      serial: serial,
      selection: selection,
      choosing: choosing,
    ),
  );

  @override
  State<DesktopWholePhoto> createState() => _DesktopWholePhotoState();
}

class _DesktopWholePhotoState extends State<DesktopWholePhoto> {
  late final LibraryContext _library = Provided.of(context);

  /// From the window's edge, what [_BackButton] takes.
  static const double _backButtonSpace = 48;

  final _playKey = PlayKey();
  bool _infoShown = false;

  @override
  void initState() {
    super.initState();
    widget.selection.addListener(_onSelection);
  }

  @override
  void dispose() {
    widget.selection.removeListener(_onSelection);
    _playKey.dispose();
    super.dispose();
  }

  void _onSelection() {
    if (widget.selection.current == null) _close();
  }

  void _close() => uncoverDesktopWindow(context);

  void _toggleInfo() => setState(() => _infoShown = !_infoShown);

  void _pick() {
    final shot = widget.selection.current;
    if (shot != null) widget.selection.toggle(shot.key);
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
      if (widget.choosing)
        const SingleActivator(LogicalKeyboardKey.keyS, includeRepeats: false):
            _pick,
      const SingleActivator(LogicalKeyboardKey.keyI, meta: true): _toggleInfo,
    },
    child: AroundPhoto(
      child: ListenableBuilder(
        listenable: Listenable.merge([widget.selection, _library.model]),
        builder: (context, _) {
          final shot = widget.selection.current;
          return shot == null ? const SizedBox.expand() : _page(context, shot);
        },
      ),
    ),
  );

  Widget _page(BuildContext context, Shot shot) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Expanded(
        child: Stack(
          fit: StackFit.expand,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: _photo(context)),
                if (_infoShown) _details(context, shot),
              ],
            ),
            // In the window's corner, as the button that enlarges is in the
            // photo's. The details leave it its place.
            PositionedDirectional(
              top: 10,
              end: 14,
              child: _BackButton(onPressed: _close),
            ),
          ],
        ),
      ),
      _bar(context, shot),
    ],
  );

  /// Under a strip of its own that drags the window: one over the details would
  /// take their clicks once they are scrolled.
  Widget _details(BuildContext context, Shot shot) => Column(
    children: [
      SizedBox(
        height: WindowDragArea.titleBarHeight,
        width: DesktopSidePanel.widthIn(context),
        child: const WindowDragArea(),
      ),
      Expanded(
        child: DesktopSidePanel(
          children: [DesktopShotDetails(key: ValueKey(shot.key), shot: shot)],
        ),
      ),
    ],
  );

  Widget _photo(BuildContext context) => Stack(
    children: [
      Positioned.fill(
        child: MediaQuery(
          // Keeps the sign of a photo still being loaded beside the button.
          data: MediaQuery.of(context).copyWith(
            padding: EdgeInsets.only(right: _infoShown ? 0 : _backButtonSpace),
          ),
          child: DesktopShotStage(
            serial: widget.serial,
            selection: widget.selection,
            playKey: _playKey,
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
    ],
  );

  Widget _bar(BuildContext context, Shot shot) {
    final c = GrColors.of(context);
    final aside = isNarrowDesktop(context) ? 158.0 : 200.0;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.s1,
        border: Border(top: BorderSide(color: c.line)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Row(
          spacing: 10,
          children: [
            SizedBox(
              width: aside,
              child: _Name(shot: shot),
            ),
            Expanded(
              child: ClipRect(
                child: DesktopShotStrip(
                  serial: widget.serial,
                  selection: widget.selection,
                ),
              ),
            ),
            SizedBox(
              width: aside,
              child: widget.choosing
                  ? Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: DesktopPickButton(selection: widget.selection),
                    )
                  : null,
            ),
            DesktopIconButton(
              key: const Key('whole-photo-info'),
              icon: Icons.info_outline_rounded,
              tooltip: context.l10n.viewerInfo,
              selected: _infoShown,
              onPressed: _toggleInfo,
            ),
            DesktopSelectionDownloadButton(
              serial: widget.serial,
              selection: widget.selection,
            ),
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
    return Column(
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
    );
  }
}

class _BackButton extends StatelessWidget {
  const new({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.s2.withValues(alpha: .9),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: c.line2),
      ),
      child: DesktopIconButton(
        key: const Key('whole-photo-close'),
        icon: Icons.close_fullscreen_rounded,
        tooltip: '${MaterialLocalizations.of(context).backButtonTooltip} (F)',
        onPressed: onPressed,
      ),
    );
  }
}
