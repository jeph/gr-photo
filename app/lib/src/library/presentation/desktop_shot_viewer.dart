import 'dart:async';

import 'package:flutter/services.dart';
import 'package:gr_camera/gr_camera.dart' show GrImageSize;
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/library/domain/shot.dart';
import 'package:grphoto/src/library/domain/shot_selection.dart';
import 'package:grphoto/src/library/presentation/desktop_shot_download.dart';
import 'package:grphoto/src/library/presentation/desktop_shot_panel.dart';
import 'package:grphoto/src/library/presentation/library_context.dart';
import 'package:grphoto/src/library/presentation/shot_cell.dart';
import 'package:grphoto/src/library/presentation/shot_facts.dart';
import 'package:grphoto/src/library/presentation/shot_format_label.dart';
import 'package:grphoto/src/library/presentation/shot_pages.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_button.dart';
import 'package:grphoto/src/shared/widgets/desktop_pressable.dart';
import 'package:grphoto/src/shared/widgets/desktop_scaffold.dart';
import 'package:grphoto/src/shared/widgets/desktop_shortcuts.dart';
import 'package:grphoto/src/shared/widgets/window_drag_area.dart';
import 'package:grphoto/src/shared/window/desktop_window.dart';
import 'package:material_ui/material_ui.dart';

/// The current shot of [selection] over the whole desktop window, with its
/// neighbours below. Moving to another one chooses it, so the page under this
/// has it chosen afterwards. Closes itself once there is none.
class DesktopShotViewer extends StatefulWidget {
  const new({required this.selection, super.key});

  final ShotSelection selection;

  /// Completes when the viewer is closed.
  static Future<void> open(BuildContext context, ShotSelection selection) =>
      Navigator.of(context).push(
        PageRouteBuilder<void>(
          settings: const RouteSettings(name: 'desktop-viewer'),
          transitionDuration: const Duration(milliseconds: 160),
          reverseTransitionDuration: const Duration(milliseconds: 160),
          pageBuilder: (_, _, _) => DesktopShotViewer(selection: selection),
          transitionsBuilder: (_, animation, _, child) =>
              FadeTransition(opacity: animation, child: child),
        ),
      );

  @override
  State<DesktopShotViewer> createState() => _DesktopShotViewerState();
}

final class _KeyPress extends ChangeNotifier {
  void tell() => notifyListeners();
}

class _DesktopShotViewerState extends State<DesktopShotViewer> {
  late final LibraryContext _library = Provided.of(context);
  late final String? _serial = _library.model.serial;
  final _playKey = _KeyPress();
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
    final route = ModalRoute.of(context);
    if (route == null) return;
    _closing = true;
    final navigator = Navigator.of(context);
    // A question may lie over this.
    if (route.isCurrent) {
      navigator.pop();
    } else {
      navigator.removeRoute(route);
    }
  }

  void _toggleInfo() => setState(() => _infoShown = !_infoShown);

  void _space() {
    if (widget.selection.current?.isVideo ?? false) {
      _playKey.tell();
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
    final own = GrColors.of(context);
    return Theme(
      // Around a photo everything is dark, also in a light theme.
      data: own.brightness == Brightness.light
          ? grTheme(GrColors.dark)
          : Theme.of(context),
      child: DesktopShortcuts(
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
          const SingleActivator(
            LogicalKeyboardKey.space,
            includeRepeats: false,
          ): _space,
          const SingleActivator(
            LogicalKeyboardKey.enter,
            includeRepeats: false,
          ): _close,
          const SingleActivator(LogicalKeyboardKey.keyI, meta: true):
              _toggleInfo,
        },
        child: Material(
          color: Colors.black,
          textStyle: const TextStyle(
            fontFamily: GrFonts.ui,
            fontSize: 13,
            height: 1.4,
            color: Colors.white,
          ),
          child: ListenableBuilder(
            listenable: selection,
            builder: (context, _) {
              final shot = selection.current;
              final serial = _serial;
              if (shot == null || serial == null) {
                return const SizedBox.expand();
              }
              return _page(serial, shot, previous, next);
            },
          ),
        ),
      ),
    );
  }

  Widget _page(
    String serial,
    Shot shot,
    VoidCallback previous,
    VoidCallback next,
  ) {
    final shots = widget.selection.shots;
    final place = widget.selection.currentPlace ?? 0;
    final l10n = context.l10n;
    return Column(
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
                child: Stack(
                  children: [
                    Positioned.fill(child: _shot(serial, shot)),
                    _arrow(
                      const Key('desktop-viewer-previous'),
                      start: _arrowInset,
                      icon: Icons.chevron_left_rounded,
                      label: l10n.viewerDesktopPrevious,
                      onPressed: place == 0 ? null : previous,
                    ),
                    _arrow(
                      const Key('desktop-viewer-next'),
                      end: _arrowInset,
                      icon: Icons.chevron_right_rounded,
                      label: l10n.viewerDesktopNext,
                      onPressed: place == shots.length - 1 ? null : next,
                    ),
                  ],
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
        _Strip(serial: serial, selection: widget.selection),
      ],
    );
  }

  static const double _arrowInset = 14;

  static Widget _arrow(
    Key key, {
    required IconData icon,
    required String label,
    required VoidCallback? onPressed,
    double? start,
    double? end,
  }) => PositionedDirectional(
    start: start,
    end: end,
    top: 0,
    bottom: 0,
    child: Center(
      child: _Arrow(key: key, icon: icon, label: label, onPressed: onPressed),
    ),
  );

  Widget _shot(String serial, Shot shot) => shot.isVideo
      ? VideoPage(
          key: ValueKey(shot.key),
          serial: serial,
          shot: shot,
          active: true,
          immersed: kAlwaysDismissedAnimation,
          playKey: _playKey,
        )
      : PhotoPage(
          key: ValueKey(shot.key),
          serial: serial,
          shot: shot,
          immersed: kAlwaysCompleteAnimation,
          headerVisibility: kAlwaysDismissedAnimation,
          onHold: (_) {},
          onTap: null,
          doubleClickZooms: true,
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
    final fullScreen = Provided.of<DesktopWindow>(context).fullScreen;
    return ValueListenableBuilder(
      valueListenable: fullScreen,
      builder: (context, full, child) => SizedBox(
        height: WindowDragArea.titleBarHeight,
        child: WindowDragArea(
          child: Padding(
            // The window's buttons are on the left in every language.
            padding: EdgeInsets.only(
              left: full ? 14 : WindowDragArea.windowButtonsWidth,
              right: 14,
            ),
            child: child,
          ),
        ),
      ),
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

class _Arrow extends StatelessWidget {
  const new({
    required this.icon,
    required this.label,
    required this.onPressed,
    super.key,
  });

  static const double _size = 40;

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Visibility(
    visible: onPressed != null,
    child: DesktopPressable(
      onPressed: onPressed,
      label: label,
      tooltip: label,
      radius: _size / 2,
      builder: (context, press) => Container(
        width: _size,
        height: _size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: press.hovered
              ? const Color(0xE6333333)
              : const Color(0x99000000),
        ),
        // These two icons turn around by themselves from right to left.
        child: Icon(icon, size: 24, color: Colors.white),
      ),
    ),
  );
}

/// The shots around the current one, which stays in the middle.
class _Strip extends StatelessWidget {
  const new({required this.serial, required this.selection});

  static const double _height = 78;
  static const _thumb = Size(81, 54);
  static const double _gap = 6;

  final String serial;
  final ShotSelection selection;

  @override
  Widget build(BuildContext context) {
    final shots = selection.shots;
    final current = selection.currentPlace ?? 0;
    return SizedBox(
      height: _height,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final step = _thumb.width + _gap;
          final aside = ((constraints.maxWidth - _thumb.width) / 2 / step)
              .floor()
              .clamp(0, 6);
          final middle = (constraints.maxWidth - _thumb.width) / 2;
          return Stack(
            children: [
              for (
                var i = (current - aside).clamp(0, shots.length);
                i <= current + aside && i < shots.length;
                i++
              )
                PositionedDirectional(
                  key: ValueKey(shots[i].key),
                  start: middle + (i - current) * step,
                  top: (_height - _thumb.height) / 2 - 4,
                  width: _thumb.width,
                  height: _thumb.height,
                  child: _thumbOf(context, shots[i], current: i == current),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _thumbOf(BuildContext context, Shot shot, {required bool current}) {
    final c = GrColors.of(context);
    return DesktopPressable(
      onPressed: () => selection.select(shot.key),
      radius: 5,
      selected: current,
      label: context.l10n.libraryShotSemantics(
        formatLabel(context, shot.format),
        shot.primary.name,
      ),
      builder: (context, press) => Opacity(
        opacity: current || press.hovered ? 1 : .72,
        child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: c.s2,
            borderRadius: BorderRadius.circular(5),
          ),
          foregroundDecoration: current
              ? BoxDecoration(
                  borderRadius: BorderRadius.circular(5),
                  border: Border.all(color: c.accent, width: 2),
                )
              : null,
          child: CameraImage(
            serial: serial,
            file: shot.primary,
            size: GrImageSize.thumb,
          ),
        ),
      ),
    );
  }
}
