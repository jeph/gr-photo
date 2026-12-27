import 'package:flutter/services.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/library/domain/shot.dart';
import 'package:grphoto/src/library/domain/shot_selection.dart';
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

/// The current shot of [selection] over the whole desktop window, with its
/// neighbours below. Moving to another one chooses it, so the page under this
/// has it chosen afterwards. Closes itself once there is none.
class DesktopShotViewer extends StatefulWidget {
  const new({required this.selection, super.key});

  final ShotSelection selection;

  /// Completes when the viewer is closed.
  static Future<void> open(BuildContext context, ShotSelection selection) =>
      coverDesktopWindow(
        context,
        name: 'desktop-viewer',
        page: DesktopShotViewer(selection: selection),
      );

  @override
  State<DesktopShotViewer> createState() => _DesktopShotViewerState();
}

class _DesktopShotViewerState extends State<DesktopShotViewer> {
  late final LibraryContext _library = Provided.of(context);
  late final String? _serial = _library.model.serial;
  final _playKey = PlayKey();
  bool _infoShown = false;
  bool _closing = false;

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

  void _close() {
    if (_closing) return;
    _closing = true;
    uncoverDesktopWindow(context);
  }

  void _toggleInfo() => setState(() => _infoShown = !_infoShown);

  void _space() {
    if (widget.selection.current?.isVideo ?? false) {
      _playKey.press();
    } else {
      _close();
    }
  }

  @override
  Widget build(BuildContext context) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final selection = widget.selection;
    void previous() => selection.moveBy(-1);
    void next() => selection.moveBy(1);
    return DesktopShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowLeft): rtl
            ? next
            : previous,
        const SingleActivator(LogicalKeyboardKey.arrowRight): rtl
            ? previous
            : next,
        const SingleActivator(LogicalKeyboardKey.arrowUp): previous,
        const SingleActivator(LogicalKeyboardKey.arrowDown): next,
        const SingleActivator(LogicalKeyboardKey.escape): _close,
        const SingleActivator(LogicalKeyboardKey.space, includeRepeats: false):
            _space,
        const SingleActivator(LogicalKeyboardKey.enter, includeRepeats: false):
            _close,
        const SingleActivator(LogicalKeyboardKey.keyI, meta: true): _toggleInfo,
      },
      child: AroundPhoto(
        child: ListenableBuilder(
          listenable: selection,
          builder: (context, _) {
            final shot = selection.current;
            final serial = _serial;
            return shot == null || serial == null
                ? const SizedBox.expand()
                : _page(serial, shot);
          },
        ),
      ),
    );
  }

  Widget _page(String serial, Shot shot) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _Header(
        serial: serial,
        shot: shot,
        infoShown: _infoShown,
        onInfo: _toggleInfo,
        onBack: _close,
      ),
      Expanded(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: DesktopShotStage(
                serial: serial,
                selection: widget.selection,
                playKey: _playKey,
              ),
            ),
            if (_infoShown)
              DesktopSidePanel(
                children: [
                  DesktopShotDetails(key: ValueKey(shot.key), shot: shot),
                ],
              ),
          ],
        ),
      ),
      DesktopShotStrip(serial: serial, selection: widget.selection),
    ],
  );
}

class _Header extends StatelessWidget {
  const new({
    required this.serial,
    required this.shot,
    required this.infoShown,
    required this.onInfo,
    required this.onBack,
  });

  final String serial;
  final Shot shot;
  final bool infoShown;
  final VoidCallback onInfo;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    final library = Provided.of<LibraryContext>(context);
    return DesktopTitleBar(
      child: Row(
        spacing: 8,
        children: [
          DesktopIconButton(
            key: const Key('desktop-viewer-back'),
            icon: Icons.arrow_back_rounded,
            tooltip: MaterialLocalizations.of(context).backButtonTooltip,
            onPressed: onBack,
          ),
          Expanded(
            child: IgnorePointer(
              child: ListenableBuilder(
                listenable: library.model,
                builder: (context, _) {
                  final facts = ShotFacts.of(context, shot, library.model);
                  return Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: shot.base,
                          style: GrFonts.monoStyle(
                            context,
                            size: 13,
                            weight: FontWeight.w500,
                            color: c.t1,
                          ),
                        ),
                        TextSpan(
                          text: '   ${facts.format} · ${facts.taken}',
                          style: TextStyle(color: c.t2),
                        ),
                      ],
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                  );
                },
              ),
            ),
          ),
          DesktopIconButton(
            key: const Key('desktop-viewer-info'),
            icon: Icons.info_outline_rounded,
            tooltip: l10n.viewerInfo,
            selected: infoShown,
            onPressed: onInfo,
          ),
          DesktopShotDownloadButton(
            key: const Key('desktop-viewer-download'),
            serial: serial,
            shot: shot,
          ),
        ],
      ),
    );
  }
}
