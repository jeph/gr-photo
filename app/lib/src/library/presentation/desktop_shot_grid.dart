import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/services.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/library/domain/library_model.dart';
import 'package:grphoto/src/library/domain/shot.dart';
import 'package:grphoto/src/library/domain/shot_selection.dart';
import 'package:grphoto/src/library/presentation/desktop_shot_marks.dart';
import 'package:grphoto/src/library/presentation/library_context.dart';
import 'package:grphoto/src/library/presentation/library_words.dart';
import 'package:grphoto/src/library/presentation/shot_cell.dart';
import 'package:grphoto/src/library/presentation/shot_format_label.dart';
import 'package:grphoto/src/shared/format/format.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_menu.dart';
import 'package:grphoto/src/shared/widgets/desktop_pressable.dart';
import 'package:grphoto/src/shared/widgets/desktop_shortcuts.dart';
import 'package:material_ui/material_ui.dart';

/// The shots of the desktop Library by day, as thumbnails of one size or, as a
/// [gallery], whole and side by side in lines as wide as the page. A click or
/// an arrow key shows one; the circle in its corner chooses it in [selection],
/// as do Cmd and Shift with a click, and the one beside a day all of that.
class DesktopShotGrid extends StatefulWidget {
  const new({
    required this.serial,
    required this.shots,
    required this.selection,
    required this.size,
    required this.gallery,
    required this.viewing,
    required this.subset,
    required this.onEnlarge,
    required this.onPointer,
    required this.commands,
    super.key,
  });

  final String serial;

  /// Those [selection] follows.
  final List<Shot> shots;
  final ShotSelection selection;

  /// The least width of a thumbnail, where as many as fit beside each other
  /// share the width there is; in a [gallery] about how high a line is.
  final double size;
  final bool gallery;

  /// Shots are shown instead of the grid. The one current after that is on
  /// the screen again, wherever it is by then.
  final bool viewing;

  /// Which of the camera's shots [shots] are. When that changes, the current
  /// one is on the screen again too.
  final Object? subset;

  final ValueChanged<Shot> onEnlarge;

  /// The mouse was pressed on a shot or beside them.
  final VoidCallback onPointer;

  /// What a right click on a shot offers.
  final List<DesktopMenuAction> Function(Shot shot) commands;

  @override
  State<DesktopShotGrid> createState() => _DesktopShotGridState();
}

class _DesktopShotGridState extends State<DesktopShotGrid> {
  static const double _gap = 6;
  static const double _side = 18;
  static const double _bottom = 20;

  /// Over the first line where that is no day's label.
  static const double _top = 16;

  late final LibraryContext _library = Provided.of(context);
  final _scroll = ScrollController();

  _Layout? _layout;

  /// Where the mouse showed a shot nothing moves under it.
  String? _shownKey;

  /// For the shots last right-clicked. Kept as they were then: another choice
  /// must not change the menu under the pointer.
  List<DesktopMenuAction> _commands = const [];
  bool _menuShown = false;

  bool _revealsNext = false;

  @override
  void initState() {
    super.initState();
    _shownKey = widget.selection.current?.key;
    widget.selection.addListener(_onSelection);
  }

  @override
  void didUpdateWidget(DesktopShotGrid old) {
    super.didUpdateWidget(old);
    if (old.subset != widget.subset || (old.viewing && !widget.viewing)) {
      _revealAfterLayout();
    }
  }

  @override
  void dispose() {
    widget.selection.removeListener(_onSelection);
    _scroll.dispose();
    super.dispose();
  }

  void _onSelection() {
    final before = _shownKey;
    final current = widget.selection.current;
    if (current?.key == before) return;
    _shownKey = current?.key;
    // In place of one that is gone, wherever the user looks meanwhile.
    final replaced = before != null && !widget.selection.follows(before);
    if (current != null && !replaced) _revealAfterLayout();
  }

  /// Once the lines are those of the shots followed now.
  void _revealAfterLayout() {
    if (_revealsNext) return;
    _revealsNext = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _revealsNext = false;
      _reveal();
    });
  }

  /// Scrolls no further than needed for the current shot, with its day's
  /// label over the first line of a day.
  void _reveal() {
    final layout = _layout;
    final place = widget.selection.currentPlace;
    if (!mounted || layout == null || place == null || !_scroll.hasClients) {
      return;
    }
    final line = layout.lineOf(place);
    if (line == null) return;
    final position = _scroll.position;
    final startsDay = line > 0 && layout.lines[line - 1] is GridDayLine;
    final top = startsDay
        ? layout.offsets[line - 1]
        : layout.offsets[line] - layout.dayHeight;
    final bottom = layout.offsets[line + 1] - position.viewportDimension + _gap;
    final target = position.pixels > top
        ? top
        : position.pixels < bottom
        ? bottom
        : null;
    if (target == null) return;
    position.jumpTo(
      target.clamp(position.minScrollExtent, position.maxScrollExtent),
    );
  }

  /// Another size of the thumbnails, or of the page, keeps the first line
  /// there is to see. A gallery's lines also change when a photo above turns
  /// out to be upright: that line then stays exactly where it is.
  void _keepPlace(_Layout old, _Layout now) {
    if (_revealsNext || !_scroll.hasClients) return;
    final pixels = _scroll.position.pixels;
    if (pixels <= 0) return;
    final before = old.lineAt(pixels + old.dayHeight);
    if (before == null) return;
    final line = now.lineOf((old.lines[before] as GridShotsLine).first);
    if (line == null) return;
    final target = old.sameShape(now)
        ? pixels + now.offsets[line] - old.offsets[before]
        : now.offsets[line] - now.dayHeight;
    if (target == pixels) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final position = _scroll.position;
      position.jumpTo(
        target.clamp(position.minScrollExtent, position.maxScrollExtent),
      );
    });
  }

  _Layout _layOut(double width) {
    final inner = width - 2 * _side;
    final dayHeight = MediaQuery.textScalerOf(context).scale(19) + 24;
    final size = widget.size;
    final double thumbnail;
    final GridLines grid;
    if (widget.gallery) {
      thumbnail = size;
      grid = _library.grid.linesOfGallery(widget.shots, inner / size);
    } else {
      final columns = ((inner + _gap) / (size + _gap)).floor().clamp(1, 100);
      thumbnail = (inner - (columns - 1) * _gap) / columns;
      grid = _library.grid.lines(widget.shots, columns);
    }
    final now = _Layout(
      shots: widget.shots,
      grid: grid,
      width: inner,
      thumbnail: thumbnail,
      dayHeight: dayHeight,
      ratioOf: widget.gallery ? _library.grid.ratioOf : null,
    );
    final old = _layout;
    if (old != null && old.sameShape(now) && identical(old.lines, now.lines)) {
      return old;
    }
    if (old != null &&
        identical(old.shots, now.shots) &&
        (now.gallery || !old.sameShape(now))) {
      _keepPlace(old, now);
    }
    return _layout = now;
  }

  void _press(Shot shot) {
    // The click only closes the menu.
    if (_menuShown) return;
    widget.onPointer();
    _shownKey = shot.key;
    final keys = HardwareKeyboard.instance;
    if (keys.isShiftPressed) return widget.selection.extendTo(shot.key);
    widget.selection.show(shot.key);
    if (keys.isMetaPressed) widget.selection.toggle(shot.key);
  }

  void _pick(Shot shot) {
    if (_menuShown) return;
    widget.onPointer();
    widget.selection.toggle(shot.key);
  }

  void _enlarge(Shot shot) {
    if (!_menuShown) widget.onEnlarge(shot);
  }

  void _pressAgain(Shot shot) {
    final keys = HardwareKeyboard.instance;
    if (keys.isShiftPressed || keys.isMetaPressed) return _press(shot);
    widget.onEnlarge(shot);
  }

  void _openMenu(Shot shot, Offset at, DesktopMenuOpener open) {
    widget.onPointer();
    _shownKey = shot.key;
    widget.selection.show(shot.key);
    setState(() => _commands = widget.commands(shot));
    // With those commands.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) open(at: at);
    });
  }

  @override
  Widget build(BuildContext context) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    void line({required bool down, required bool extend}) {
      final layout = _layout;
      if (layout == null) return;
      widget.selection.moveLine(
        layout.lines,
        spanOf: layout.spanOf,
        down: down,
        extend: extend,
      );
    }

    return DesktopShortcuts(
      bindings: {
        for (final extend in const [false, true]) ...{
          SingleActivator(LogicalKeyboardKey.arrowLeft, shift: extend): () =>
              widget.selection.moveBy(rtl ? 1 : -1, extend: extend),
          SingleActivator(LogicalKeyboardKey.arrowRight, shift: extend): () =>
              widget.selection.moveBy(rtl ? -1 : 1, extend: extend),
          SingleActivator(LogicalKeyboardKey.arrowUp, shift: extend): () =>
              line(down: false, extend: extend),
          SingleActivator(LogicalKeyboardKey.arrowDown, shift: extend): () =>
              line(down: true, extend: extend),
        },
      },
      child: DesktopActionMenu(
        actions: _commands,
        onShown: (shown) => setState(() => _menuShown = shown),
        builder: (context, open) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTap: widget.onPointer,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final layout = _layOut(constraints.maxWidth);
              return Stack(
                children: [
                  Positioned.fill(
                    child: ListenableBuilder(
                      listenable: widget.selection,
                      builder: (context, _) => _list(layout, open),
                    ),
                  ),
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: _StickyDay(
                      layout: layout,
                      scroll: _scroll,
                      selection: widget.selection,
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _list(_Layout layout, DesktopMenuOpener open) {
    final lines = layout.lines;
    return ListView.builder(
      controller: _scroll,
      // The menu stays beside the shot it is for, as in other Mac apps.
      physics: _menuShown ? const NeverScrollableScrollPhysics() : null,
      padding: EdgeInsets.only(top: layout.offsets.first, bottom: _bottom),
      itemCount: lines.length,
      itemExtentBuilder: (i, _) =>
          i < lines.length ? layout.offsets[i + 1] - layout.offsets[i] : null,
      findChildIndexCallback: (key) =>
          layout.indexOf[(key as ValueKey<String>).value],
      itemBuilder: (context, i) => KeyedSubtree(
        key: ValueKey(lines[i].id),
        child: switch (lines[i]) {
          GridDayLine(:final section) =>
            section.day == null
                ? const SizedBox.shrink()
                : _DayLabel(section: section, selection: widget.selection),
          GridShotsLine(:final shots) => Padding(
            padding: const EdgeInsets.symmetric(horizontal: _side),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: _gap,
              children: [
                for (final shot in shots)
                  SizedBox.fromSize(
                    size: layout.sizeOf(shot, i),
                    child: _cell(layout, shot, i, open),
                  ),
              ],
            ),
          ),
        },
      ),
    );
  }

  Widget _cell(_Layout layout, Shot shot, int line, DesktopMenuOpener open) =>
      DesktopShotCell(
        key: ValueKey(shot.key),
        serial: widget.serial,
        shot: shot,
        decodeSize: layout.decodeSizeOf(shot, line),
        whole: layout.gallery,
        mark: downloadMark(_library.engine, widget.serial, shot),
        duration: shot.isVideo
            ? _library.model.info(shot.primary)?.duration
            : null,
        active: shot.key == widget.selection.current?.key,
        selected: widget.selection.contains(shot),
        onPress: () => _press(shot),
        onPressAgain: () => _pressAgain(shot),
        onPick: () => _pick(shot),
        onEnlarge: () => _enlarge(shot),
        onMenu: (at) => _openMenu(shot, at, open),
      );
}

/// The grid's lines, where each starts and how large its shots are.
final class _Layout {
  new({
    required this.shots,
    required GridLines grid,
    required this.width,
    required this.thumbnail,
    required this.dayHeight,
    required this._ratioOf,
  }) : lines = grid.lines,
       indexOf = grid.indexOf {
    var at = lines.firstOrNull is GridShotsLine
        ? _DesktopShotGridState._top
        : 0.0;
    offsets = [at];
    for (final line in lines) {
      at += switch (line) {
        GridDayLine(:final section) =>
          section.day == null ? _DesktopShotGridState._top : dayHeight,
        GridShotsLine(:final shots) =>
          _heightOf(shots) + _DesktopShotGridState._gap,
      };
      offsets.add(at);
    }
  }

  /// How much higher than asked for a gallery's line may be: one with too few
  /// photos to fill it stays short \[design\].
  static const _highest = 1.6;

  final List<Shot> shots;
  final List<GridLine> lines;
  final Map<String, int> indexOf;

  /// What a line has for its shots.
  final double width;

  /// The width of a thumbnail; in a gallery the height asked for.
  final double thumbnail;
  final double dayHeight;

  /// Null for thumbnails, which all are 3:2.
  final double Function(Shot shot)? _ratioOf;

  /// One more than [lines]: the last is where they end.
  late final List<double> offsets;

  bool get gallery => _ratioOf != null;

  bool sameShape(_Layout other) =>
      gallery == other.gallery &&
      width == other.width &&
      thumbnail == other.thumbnail &&
      dayHeight == other.dayHeight;

  double _heightOf(List<Shot> shots) {
    final ratioOf = _ratioOf;
    if (ratioOf == null) return thumbnail * 2 / 3;
    final across = shots.fold<double>(0, (sum, shot) => sum + ratioOf(shot));
    final room = width - (shots.length - 1) * _DesktopShotGridState._gap;
    return math.min(room / across, thumbnail * _highest);
  }

  /// Of [shot] on [line].
  Size sizeOf(Shot shot, int line) {
    final height =
        offsets[line + 1] - offsets[line] - _DesktopShotGridState._gap;
    // A line's shots together must not be wider than it by a rounding error.
    final width = height * _ratio(shot);
    return Size((width * 100).floorToDouble() / 100, height);
  }

  double _ratio(Shot shot) => _ratioOf?.call(shot) ?? 3 / 2;

  /// Of the shot at [place], as parts of the width there is.
  ShotSpan spanOf(int place) {
    final i = lineOf(place)!;
    final line = lines[i] as GridShotsLine;
    var start = 0.0;
    for (final shot in line.shots.take(place - line.first)) {
      start += sizeOf(shot, i).width + _DesktopShotGridState._gap;
    }
    final end = start + sizeOf(shots[place], i).width;
    return (start: start / width, end: end / width);
  }

  /// In coarse steps, so that resizing the window doesn't decode every
  /// picture again at each width \[design\].
  Size decodeSizeOf(Shot shot, int line) {
    const step = 120.0;
    final width = (sizeOf(shot, line).width / step).ceil() * step;
    return Size(width, width / _ratio(shot));
  }

  /// The line of the shot at [place].
  int? lineOf(int place) {
    for (final (i, line) in lines.indexed) {
      if (line is GridShotsLine && place < line.first + line.shots.length) {
        return i;
      }
    }
    return null;
  }

  /// The line of shots at [offset], or the next.
  int? lineAt(double offset) {
    for (final (i, line) in lines.indexed) {
      if (line is GridShotsLine && offsets[i + 1] > offset) return i;
    }
    return null;
  }

  /// The last label at or above [offset].
  int? dayAt(double offset) {
    int? day;
    for (final (i, line) in lines.indexed) {
      if (offsets[i] > offset) break;
      if (line is GridDayLine) day = i;
    }
    return day;
  }

  /// Where the label after the one at [day] starts.
  double? dayAfter(int day) {
    for (var i = day + 1; i < lines.length; i++) {
      if (lines[i] is GridDayLine) return offsets[i];
    }
    return null;
  }
}

/// A day's name and how many shots it has, with a circle that chooses them all
/// or leaves them out. What is not the circle lets the pointer through to the
/// shots under it.
class _DayLabel extends StatelessWidget {
  const new({required this.section, required this.selection});

  static const double _side = 18;
  static const double _circle = 18;
  static const double _gap = 9;

  final DaySection section;
  final ShotSelection selection;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    final day = section.day;
    final name = day == null ? '' : formatDay(context, day, DateTime.now());
    final chosen = section.shots.where(selection.contains).length;
    return Stack(
      fit: StackFit.passthrough,
      alignment: AlignmentDirectional.centerStart,
      children: [
        IgnorePointer(
          child: Container(
            color: c.bg,
            padding: const EdgeInsetsDirectional.fromSTEB(
              _side + _circle + _gap,
              16,
              _side,
              8,
            ),
            child: _text(context, name, chosen),
          ),
        ),
        PositionedDirectional(
          start: _side,
          top: 16,
          bottom: 8,
          child: Center(
            child: _DayCircle(
              label: '$name, ${l10n.librarySelectAll}',
              chosen: chosen,
              of: section.shots.length,
              onPressed: () => selection.toggleAll(section.shots),
            ),
          ),
        ),
      ],
    );
  }

  Widget _text(BuildContext context, String name, int chosen) {
    final c = GrColors.of(context);
    final day = Text.rich(
      TextSpan(
        text: name,
        style: const TextStyle(fontWeight: FontWeight.w600),
        children: [
          if (chosen > 0)
            TextSpan(
              text: '   ${context.l10n.librarySelectedCount(chosen)}',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w400,
                color: c.accent,
              ),
            ),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      spacing: 9,
      children: [
        Expanded(child: day),
        Text(
          daySummary(context, section.shots),
          maxLines: 1,
          style: GrFonts.monoStyle(context, size: 11.5, color: c.t3),
        ),
      ],
    );
  }
}

/// Empty, filled with a tick when all of a day's shots are chosen, or with a
/// line when some are.
class _DayCircle extends StatelessWidget {
  const new({
    required this.label,
    required this.chosen,
    required this.of,
    required this.onPressed,
  });

  final String label;
  final int chosen;
  final int of;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final all = chosen == of;
    return DesktopPressable(
      key: const Key('day-pick'),
      onPressed: onPressed,
      label: label,
      tooltip: context.l10n.librarySelectAll,
      selected: all,
      builder: (context, press) => Container(
        width: _DayLabel._circle,
        height: _DayLabel._circle,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: all ? c.accent : null,
          border: Border.all(
            color: chosen > 0
                ? c.accent
                : press.hovered
                ? c.t1
                : c.t3,
            width: 1.5,
          ),
        ),
        child: chosen == 0
            ? null
            : Icon(
                all ? Icons.check_rounded : Icons.remove_rounded,
                size: 12,
                color: all ? c.accentInk : c.accent,
              ),
      ),
    );
  }
}

/// The label of the day at the top of the page, over its shots, until the
/// next day's pushes it away.
class _StickyDay extends StatelessWidget {
  const new({
    required this.layout,
    required this.scroll,
    required this.selection,
  });

  final _Layout layout;
  final ScrollController scroll;
  final ShotSelection selection;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: ExcludeFocus(
      child: ListenableBuilder(
        listenable: Listenable.merge([scroll, selection]),
        builder: (context, _) {
          final pixels = scroll.hasClients ? scroll.position.pixels : 0.0;
          final day = pixels <= 0 ? null : layout.dayAt(pixels);
          final section = day == null
              ? null
              : (layout.lines[day] as GridDayLine).section;
          if (day == null || section?.day == null) {
            return const SizedBox.shrink();
          }
          final next = layout.dayAfter(day);
          final pushed = next == null
              ? 0.0
              : (next - pixels - layout.dayHeight).clamp(
                  -layout.dayHeight,
                  0.0,
                );
          return ClipRect(
            child: SizedBox(
              height: layout.dayHeight + pushed,
              child: OverflowBox(
                alignment: Alignment.bottomCenter,
                minHeight: layout.dayHeight,
                maxHeight: layout.dayHeight,
                child: _DayLabel(section: section!, selection: selection),
              ),
            ),
          );
        },
      ),
    ),
  );
}

/// One shot of the desktop grid. Not a stop for Tab: the arrow keys move
/// between shots.
class DesktopShotCell extends StatefulWidget {
  const new({
    required this.serial,
    required this.shot,
    required this.decodeSize,
    required this.mark,
    required this.active,
    required this.selected,
    required this.onPress,
    required this.onPressAgain,
    required this.onPick,
    required this.onEnlarge,
    required this.onMenu,
    super.key,
    this.duration,
    this.whole = false,
  });

  final String serial;
  final Shot shot;

  /// [CameraImage.decodeSize].
  final Size decodeSize;
  final CellMark mark;
  final Duration? duration;

  /// This is the shot looked at, whose place in the window is marked with a
  /// ring. Whether it is [selected], and has a tick, is another matter.
  final bool active;
  final bool selected;

  /// The mouse button went down, and down once more in a double click.
  final VoidCallback onPress;
  final VoidCallback onPressAgain;

  /// The mouse button went down on the circle that adds the shot to those
  /// chosen, or leaves it out.
  final VoidCallback onPick;

  /// The mouse button went down on [EnlargeMark].
  final VoidCallback onEnlarge;

  /// A right click or one with Ctrl, at the pointer's place in the window.
  final ValueChanged<Offset> onMenu;

  /// Shows the whole photo, without its format.
  final bool whole;

  @override
  State<DesktopShotCell> createState() => _DesktopShotCellState();
}

class _DesktopShotCellState extends State<DesktopShotCell> {
  static const double _markInset = 6;

  /// Of a corner in which a click is one on the mark there, which is smaller.
  static const double _markArea = 32;

  bool _hovered = false;

  /// The corner [at] is in, if any, at the start or the end of the upper edge.
  /// Told from where the button goes down: a control of its own would leave
  /// the shot waiting to see whose click it is.
  AlignmentDirectional? _cornerAt(Offset at) {
    if (at.dy >= _markArea) return null;
    final width = context.size!.width;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final x = rtl ? width - at.dx : at.dx;
    if (x < _markArea) return AlignmentDirectional.topStart;
    if (x >= width - _markArea) return AlignmentDirectional.topEnd;
    return null;
  }

  void _onDown(SerialTapDownDetails details) {
    if (details.buttons == kSecondaryButton ||
        HardwareKeyboard.instance.isControlPressed) {
      if (details.count == 1) widget.onMenu(details.globalPosition);
      return;
    }
    switch (_cornerAt(details.localPosition)) {
      case AlignmentDirectional.topStart:
        widget.onPick();
      case AlignmentDirectional.topEnd:
        widget.onEnlarge();
      default:
        details.count == 2 ? widget.onPressAgain() : widget.onPress();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    final shot = widget.shot;
    final radius = BorderRadius.circular(widget.whole ? 3 : 6);
    final pick = widget.selected
        ? CellMark.selected
        : _hovered
        ? CellMark.unselected
        : CellMark.none;
    return Semantics(
      label: l10n.libraryShotSemantics(
        formatLabel(context, shot.format),
        shot.primary.name,
      ),
      value: switch (widget.mark) {
        CellMark.downloaded => l10n.libraryDesktopDownloaded,
        CellMark.queued => l10n.viewerQueued,
        _ => null,
      },
      selected: widget.selected,
      button: true,
      onTap: widget.onPress,
      customSemanticsActions: {
        CustomSemanticsAction(label: l10n.libraryDesktopEnlarge):
            widget.onEnlarge,
        CustomSemanticsAction(
          label: widget.selected
              ? l10n.libraryDesktopDeselect
              : l10n.libraryDesktopSelect,
        ): widget.onPick,
      },
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: RawGestureDetector(
          excludeFromSemantics: true,
          behavior: HitTestBehavior.opaque,
          gestures: {
            SerialTapGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<
                  SerialTapGestureRecognizer
                >(
                  () => SerialTapGestureRecognizer(
                    allowedButtonsFilter: (buttons) =>
                        buttons == kPrimaryButton ||
                        buttons == kSecondaryButton,
                  ),
                  (r) => r.onSerialTapDown = _onDown,
                ),
          },
          child: ClipRRect(
            borderRadius: radius,
            child: Stack(
              fit: StackFit.expand,
              children: [
                ColoredBox(
                  color: c.s2,
                  child: CameraImage(
                    serial: widget.serial,
                    file: shot.primary,
                    size: shot.gridSize,
                    decodeSize: widget.decodeSize,
                    // A movie's still has another shape than its line gives it.
                    fit: widget.whole && !shot.isVideo
                        ? BoxFit.contain
                        : BoxFit.cover,
                    placeholder: Center(
                      child: Icon(
                        shot.isVideo
                            ? Icons.videocam_outlined
                            : Icons.photo_outlined,
                        color: c.t3,
                        size: 22,
                      ),
                    ),
                  ),
                ),
                if (_hovered && !widget.selected)
                  ColoredBox(color: Colors.white.withValues(alpha: .08)),
                if (widget.selected) const SelectedShotTint(),
                if (!widget.whole || shot.isVideo)
                  PositionedDirectional(
                    start: 6,
                    bottom: 6,
                    child: PhotoTag(shotTag(context, shot, widget.duration)),
                  ),
                if (cellBadge(c, widget.mark) case final badge?)
                  PositionedDirectional(end: 6, bottom: 6, child: badge),
                if (widget.active) ActiveShotRing(radius: radius),
                if (_hovered)
                  const PositionedDirectional(
                    end: _markInset,
                    top: _markInset,
                    child: EnlargeMark(size: 24),
                  ),
                if (cellBadge(c, pick) case final circle?)
                  PositionedDirectional(
                    start: _markInset,
                    top: _markInset,
                    child: circle,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
