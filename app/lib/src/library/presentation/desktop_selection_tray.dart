import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:gr_camera/gr_camera.dart' show GrImageSize;
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/library/domain/shot.dart';
import 'package:grphoto/src/library/presentation/desktop_shot_download.dart';
import 'package:grphoto/src/library/presentation/desktop_shot_marks.dart';
import 'package:grphoto/src/library/presentation/library_context.dart';
import 'package:grphoto/src/library/presentation/shot_cell.dart';
import 'package:grphoto/src/library/presentation/shot_format_label.dart';
import 'package:grphoto/src/shared/format/format.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_button.dart';
import 'package:grphoto/src/shared/widgets/desktop_pressable.dart';
import 'package:grphoto/src/shared/widgets/desktop_segmented.dart';
import 'package:material_ui/material_ui.dart';

/// Along the lower edge of the desktop Library in each of its views: the shots
/// chosen, wherever they are in the listing, and what can be done with them.
class DesktopSelectionTray extends StatefulWidget {
  const new({
    required this.serial,
    required this.shots,
    required this.current,
    required this.files,
    required this.onlySelected,
    required this.onFiles,
    required this.onOnlySelected,
    required this.onShow,
    required this.onRemove,
    required this.onCompare,
    required this.onClear,
    super.key,
  });

  static const double _height = 66;

  final String serial;

  /// Those chosen, at least one.
  final List<Shot> shots;

  /// The shot looked at, which need not be chosen.
  final Shot? current;

  /// Which files of them to download.
  final ShotFiles files;

  /// The page shows no others.
  final bool onlySelected;

  final ValueChanged<ShotFiles> onFiles;

  /// The count was pressed, which starts and ends [onlySelected].
  final VoidCallback onOnlySelected;
  final ValueChanged<Shot> onShow;
  final ValueChanged<Shot> onRemove;

  /// Null while these shots can't be compared.
  final VoidCallback? onCompare;
  final VoidCallback onClear;

  @override
  State<DesktopSelectionTray> createState() => _DesktopSelectionTrayState();
}

class _DesktopSelectionTrayState extends State<DesktopSelectionTray> {
  /// Up to this many files the camera is asked for sizes it has not told yet;
  /// for more the tray leaves the size out rather than keep it busy
  /// \[design\].
  static const _mostAsked = 200;

  /// How long the choice stays as it is before the camera is asked.
  static const _pause = Duration(milliseconds: 250);

  late final LibraryContext _library = Provided.of(context);
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _askSoon();
  }

  @override
  void didUpdateWidget(DesktopSelectionTray old) {
    super.didUpdateWidget(old);
    if (old.shots.length != widget.shots.length ||
        old.shots.first != widget.shots.first ||
        old.files != widget.files) {
      _askSoon();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _askSoon() {
    _timer?.cancel();
    _timer = Timer(_pause, () {
      final files = widget.files.of(widget.shots);
      if (files.length > _mostAsked) return;
      for (final f in files) {
        if (_library.model.info(f) == null) {
          unawaited(_library.model.ensureInfo(f));
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    return Container(
      height: DesktopSelectionTray._height,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: Color.alphaBlend(c.accent.withValues(alpha: .1), c.s1),
        border: Border(top: BorderSide(color: c.accent.withValues(alpha: .4))),
      ),
      child: Row(
        spacing: 10,
        children: [
          _count(context),
          Expanded(
            child: _Shots(
              serial: widget.serial,
              shots: widget.shots,
              current: widget.current,
              onShow: widget.onShow,
              onRemove: widget.onRemove,
            ),
          ),
          if (hasBothKinds(widget.shots))
            DesktopSegmented<ShotFiles>(
              key: const Key('tray-files'),
              segments: [
                DesktopSegment(ShotFiles.jpeg, label: l10n.libraryFormatJpeg),
                DesktopSegment(ShotFiles.raw, label: l10n.libraryFormatRaw),
                DesktopSegment(ShotFiles.both, label: l10n.libraryDesktopBoth),
              ],
              selected: widget.files,
              onSelect: widget.onFiles,
            ),
          if (widget.onCompare case final onCompare?)
            DesktopButton(
              key: const Key('tray-compare'),
              size: DesktopButtonSize.small,
              label: l10n.libraryDesktopCompare,
              onPressed: onCompare,
            ),
          DesktopButton(
            key: const Key('tray-clear'),
            size: DesktopButtonSize.small,
            label: l10n.libraryDesktopClear,
            semanticsLabel: l10n.libraryCancelSelection,
            onPressed: widget.onClear,
          ),
        ],
      ),
    );
  }

  Widget _count(BuildContext context) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    final only = widget.onlySelected;
    final hint = only
        ? l10n.libraryDesktopShowAll
        : l10n.libraryDesktopOnlySelected;
    final count = l10n.librarySelectedCount(widget.shots.length);
    return DesktopPressable(
      key: const Key('tray-only'),
      onPressed: widget.onOnlySelected,
      label: '$count, $hint',
      tooltip: hint,
      selected: only,
      builder: (context, press) => Container(
        padding: const EdgeInsetsDirectional.fromSTEB(10, 5, 6, 5),
        decoration: BoxDecoration(
          color: only || press.hovered ? c.accentSoft : null,
          borderRadius: BorderRadius.circular(9),
        ),
        child: Row(
          spacing: 6,
          children: [
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  count,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                if (only)
                  Text(
                    l10n.libraryDesktopShowAll,
                    style: TextStyle(fontSize: 11.5, color: c.t2),
                  )
                else
                  _size(context),
              ],
            ),
            Icon(
              only ? Icons.close_rounded : Icons.filter_list_rounded,
              size: 16,
              color: c.t2,
            ),
          ],
        ),
      ),
    );
  }

  Widget _size(BuildContext context) => ListenableBuilder(
    listenable: _library.model,
    builder: (context, _) {
      final files = widget.files.of(widget.shots);
      final bytes = _library.model.sizeOf(files);
      return Text(
        [
          context.l10n.libraryFileCount(files.length),
          if (bytes != null && files.isNotEmpty) formatBytes(context, bytes),
        ].join(' · '),
        style: TextStyle(fontSize: 11.5, color: GrColors.of(context).t2),
      );
    },
  );
}

/// One line of the shots, which scrolls sideways when it is longer than the
/// room there is: with the mouse wheel, or with an arrow at each end that has
/// more.
class _Shots extends StatefulWidget {
  const new({
    required this.serial,
    required this.shots,
    required this.current,
    required this.onShow,
    required this.onRemove,
  });

  final String serial;
  final List<Shot> shots;
  final Shot? current;
  final ValueChanged<Shot> onShow;
  final ValueChanged<Shot> onRemove;

  @override
  State<_Shots> createState() => _ShotsState();
}

class _ShotsState extends State<_Shots> {
  static const _thumb = Size(66, 44);
  static const double _step = 72;

  /// An arrow lies over this much of the line, which fades out under it.
  static const double _arrowRoom = 40;
  static const _duration = Duration(milliseconds: 260);

  final _scroll = ScrollController();

  @override
  void didUpdateWidget(_Shots old) {
    super.didUpdateWidget(old);
    final shown =
        _onlyAdded(old.shots) ??
        (widget.current?.key == old.current?.key
            ? null
            : widget.shots.indexWhere((s) => s.key == widget.current?.key));
    if (shown == null || shown < 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(shown));
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// The place of the shot that came to those [before]; null when it is not
  /// just one.
  int? _onlyAdded(List<Shot> before) {
    final now = widget.shots;
    if (now.length != before.length + 1) return null;
    for (final (i, shot) in before.indexed) {
      if (shot.key != now[i].key) return i;
    }
    return before.length;
  }

  void _reveal(int place) {
    if (!mounted || !_scroll.hasClients) return;
    final position = _scroll.position;
    final start = place * _step - _arrowRoom;
    final end = (place + 1) * _step + _arrowRoom - position.viewportDimension;
    if (position.pixels > start) {
      _scrollTo(start);
    } else if (position.pixels < end) {
      _scrollTo(end);
    }
  }

  void _scrollTo(double to) {
    final position = _scroll.position;
    unawaited(
      position.animateTo(
        to.clamp(position.minScrollExtent, position.maxScrollExtent),
        duration: _duration,
        curve: Curves.easeOut,
      ),
    );
  }

  /// By what is on the screen, less one shot to go on from.
  void _page({required bool on}) {
    final position = _scroll.position;
    final by = math.max(
      _step,
      position.viewportDimension - 2 * _arrowRoom - _step,
    );
    _scrollTo(position.pixels + (on ? by : -by));
  }

  /// A wheel that only turns up and down goes sideways here.
  void _onSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || event.scrollDelta.dx != 0) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (event) {
      if (!_scroll.hasClients) return;
      _scroll.position.pointerScroll(
        (event as PointerScrollEvent).scrollDelta.dy,
      );
    });
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerSignal: _onSignal,
    // What it can scroll also changes with the shots and the window.
    child: NotificationListener<ScrollMetricsNotification>(
      onNotification: (_) {
        setState(() {});
        return false;
      },
      child: ListenableBuilder(
        listenable: _scroll,
        builder: (context, line) => _withArrows(context, line!),
        child: _line(),
      ),
    ),
  );

  Widget _withArrows(BuildContext context, Widget line) {
    final position = _scroll.hasClients ? _scroll.position : null;
    final measured = position != null && position.hasContentDimensions;
    final before = measured && position.extentBefore > 1;
    final after = measured && position.extentAfter > 1;
    final words = MaterialLocalizations.of(context);
    return Stack(
      alignment: Alignment.center,
      children: [
        _Faded(start: before, end: after, child: line),
        if (before)
          PositionedDirectional(
            start: 0,
            child: _Arrow(
              key: const Key('tray-back'),
              icon: Icons.chevron_left_rounded,
              label: words.previousPageTooltip,
              onPressed: () => _page(on: false),
            ),
          ),
        if (after)
          PositionedDirectional(
            end: 0,
            child: _Arrow(
              key: const Key('tray-on'),
              icon: Icons.chevron_right_rounded,
              label: words.nextPageTooltip,
              onPressed: () => _page(on: true),
            ),
          ),
      ],
    );
  }

  Widget _line() => ScrollConfiguration(
    behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
    child: ListView.builder(
      controller: _scroll,
      scrollDirection: Axis.horizontal,
      itemExtent: _step,
      itemCount: widget.shots.length,
      itemBuilder: (context, i) => _shot(widget.shots[i]),
    ),
  );

  Widget _shot(Shot shot) => Center(
    key: ValueKey(shot.key),
    child: SizedBox.fromSize(
      size: _thumb,
      child: _TrayShot(
        serial: widget.serial,
        shot: shot,
        active: shot.key == widget.current?.key,
        onShow: () => widget.onShow(shot),
        onRemove: () => widget.onRemove(shot),
      ),
    ),
  );
}

/// [child] fading out at the ends that have more.
class _Faded extends StatelessWidget {
  const new({required this.start, required this.end, required this.child});

  final bool start;
  final bool end;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    const solid = Colors.black;
    const clear = Colors.transparent;
    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (bounds) {
        final part = math.min(.5, _ShotsState._arrowRoom / bounds.width);
        return LinearGradient(
          begin: AlignmentDirectional.centerStart,
          end: AlignmentDirectional.centerEnd,
          colors: [
            if (start) clear else solid,
            solid,
            solid,
            if (end) clear else solid,
          ],
          stops: [0, part, 1 - part, 1],
        ).createShader(bounds, textDirection: Directionality.of(context));
      },
      child: child,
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

  static const double _size = 28;

  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    return DesktopPressable(
      onPressed: onPressed,
      label: label,
      tooltip: label,
      radius: _size / 2,
      builder: (context, press) => Container(
        width: _size,
        height: _size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: press.hovered ? c.s4 : c.s3,
          border: Border.all(color: c.line2),
        ),
        // These two icons turn around by themselves from right to left.
        child: Icon(icon, size: 20, color: c.t1),
      ),
    );
  }
}

/// Not a stop for Tab, as in the grid.
class _TrayShot extends StatefulWidget {
  const new({
    required this.serial,
    required this.shot,
    required this.active,
    required this.onShow,
    required this.onRemove,
  });

  final String serial;
  final Shot shot;
  final bool active;
  final VoidCallback onShow;
  final VoidCallback onRemove;

  @override
  State<_TrayShot> createState() => _TrayShotState();
}

class _TrayShotState extends State<_TrayShot> {
  static final _radius = BorderRadius.circular(5);

  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    final shot = widget.shot;
    return ExcludeFocus(
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: Stack(
          fit: StackFit.expand,
          children: [
            DesktopPressable(
              onPressed: widget.onShow,
              radius: 5,
              selected: widget.active,
              label: l10n.libraryShotSemantics(
                formatLabel(context, shot.format),
                shot.primary.name,
              ),
              builder: (context, press) => ClipRRect(
                borderRadius: _radius,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ColoredBox(
                      color: c.s2,
                      child: CameraImage(
                        serial: widget.serial,
                        file: shot.primary,
                        size: GrImageSize.thumb,
                      ),
                    ),
                    if (widget.active)
                      ActiveShotRing(radius: _radius, width: 2),
                  ],
                ),
              ),
            ),
            if (_hovered)
              PositionedDirectional(
                top: 3,
                end: 3,
                child: _RemoveButton(onPressed: widget.onRemove),
              ),
          ],
        ),
      ),
    );
  }
}

class _RemoveButton extends StatelessWidget {
  const new({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final label = context.l10n.libraryDesktopDeselect;
    return DesktopPressable(
      key: const Key('tray-remove'),
      onPressed: onPressed,
      label: label,
      tooltip: label,
      radius: 9,
      builder: (context, press) => Container(
        width: 18,
        height: 18,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: press.hovered
              ? const Color(0xF2333333)
              : const Color(0xB3000000),
        ),
        child: const Icon(Icons.close_rounded, size: 13, color: Colors.white),
      ),
    );
  }
}
