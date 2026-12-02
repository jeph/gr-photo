import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

/// Chooses shots by dragging across them, over a scrolling grid whose
/// shots are each in a [DragSelectSlot].
///
/// A long press on a shot starts a drag there; while [selecting], so does
/// a sideways drag that starts on a shot, leaving drags up and down to
/// scroll the grid \[design\]. The finger then names the shot it is over
/// ([onUpdate]) until it lifts ([onEnd]); between shots, it still names
/// the last. Held near the top or the bottom of the grid's [scrollable],
/// clear of the bars that cover its edges ([coveredEdges]), it scrolls
/// the grid on, faster the nearer the edge.
///
/// The recognizers are the region's, not the cells': a cell scrolled far
/// enough away is no longer built, and would end a drag that began on it.
class DragSelect extends StatefulWidget {
  const new({
    required this.selecting,
    required this.scrollable,
    required this.coveredEdges,
    required this.onStart,
    required this.onUpdate,
    required this.onEnd,
    required this.child,
    super.key,
  });

  /// Whether shots are being chosen, so that a sideways drag chooses them.
  final bool selecting;

  /// The grid's scrollable, once it is built.
  final ScrollableState? Function() scrollable;

  /// How much of the top and the bottom of [scrollable] bars cover.
  final EdgeInsets Function() coveredEdges;

  /// A drag began on the shot with [DragSelectSlot.id] `id`.
  final ValueChanged<String> onStart;

  /// The finger moved on to the shot with this [DragSelectSlot.id].
  final ValueChanged<String> onUpdate;

  /// The finger lifted, or the drag was cancelled.
  final VoidCallback onEnd;

  final Widget child;

  @override
  State<DragSelect> createState() => _DragSelectState();
}

/// Marks [child] as the shot [id] for [DragSelect].
class DragSelectSlot extends StatelessWidget {
  const new({required this.id, required this.child, super.key});

  final String id;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      MetaData(metaData: _Slot(id), child: child);
}

/// What a [DragSelectSlot] leaves in the render tree, for a hit test to
/// find.
final class _Slot {
  const new(this.id);

  final String id;
}

/// How far into the grid from a covered edge a finger scrolls it
/// \[design\].
const double _edgeZone = 56;

/// How fast, in logical pixels a second, the grid scrolls with a finger
/// at its very edge \[design\].
const double _edgeSpeed = 1600;

class _DragSelectState extends State<DragSelect>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_onTick);

  /// Where the finger is, while it drags.
  Offset? _finger;

  /// The shot last named to [DragSelect.onUpdate].
  String? _over;

  /// When [_ticker] last scrolled the grid.
  Duration _lastTick = Duration.zero;

  @override
  void didUpdateWidget(DragSelect oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Choosing ended under the finger, with Back say: so does the drag.
    if (oldWidget.selecting && !widget.selecting) _end();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  /// The shot under [global], if a cell is there.
  String? _slotAt(Offset global) {
    final result = HitTestResult();
    WidgetsBinding.instance.hitTestInView(
      result,
      global,
      View.of(context).viewId,
    );
    for (final entry in result.path) {
      if (entry.target case RenderMetaData(metaData: _Slot(:final id))) {
        return id;
      }
    }
    return null;
  }

  bool _startsOnSlot(Offset global) => _slotAt(global) != null;

  void _start(Offset global) {
    final id = _slotAt(global);
    if (id == null) return;
    _finger = global;
    _over = id;
    widget.onStart(id);
    _scrollNearEdge();
  }

  void _move(Offset global) {
    if (_finger == null) return;
    _finger = global;
    _follow();
    _scrollNearEdge();
  }

  /// Starts scrolling the grid when the finger is near one of its edges:
  /// [_onTick] stops once it is not.
  void _scrollNearEdge() {
    if (_ticker.isActive || _edgeDepth() == 0) return;
    _lastTick = Duration.zero;
    _ticker.start();
  }

  void _end() {
    if (_finger == null) return;
    _finger = null;
    _over = null;
    _ticker.stop();
    widget.onEnd();
  }

  /// Names the shot under the finger, when it is another.
  void _follow() {
    final finger = _finger;
    if (finger == null) return;
    final id = _slotAt(finger);
    if (id == null || id == _over) return;
    _over = id;
    widget.onUpdate(id);
  }

  /// How near the finger is to the top (from 0 to -1) or the bottom (0 to
  /// 1) of the grid's uncovered part, within [_edgeZone] of it; 0 further
  /// in, or with no finger or grid.
  double _edgeDepth() {
    final finger = _finger;
    final box = widget.scrollable()?.context.findRenderObject();
    if (finger == null || box is! RenderBox || !box.hasSize) return 0;
    final covered = widget.coveredEdges();
    final top = box.localToGlobal(Offset.zero).dy + covered.top;
    final bottom =
        box.localToGlobal(Offset(0, box.size.height)).dy - covered.bottom;
    if (finger.dy < top + _edgeZone) {
      return -(top + _edgeZone - finger.dy).clamp(0, _edgeZone) / _edgeZone;
    }
    if (finger.dy > bottom - _edgeZone) {
      return (finger.dy - bottom + _edgeZone).clamp(0, _edgeZone) / _edgeZone;
    }
    return 0;
  }

  /// Scrolls the grid while the finger is near one of its edges, and
  /// follows the shots that pass under it.
  void _onTick(Duration elapsed) {
    final seconds = (elapsed - _lastTick).inMicroseconds / 1e6;
    _lastTick = elapsed;
    final depth = _edgeDepth();
    final scrollable = widget.scrollable();
    if (depth == 0 || scrollable == null) {
      _ticker.stop();
      return;
    }
    final position = scrollable.position;
    final to = (position.pixels + depth * _edgeSpeed * seconds).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if (to == position.pixels) return;
    position.jumpTo(to);
    // The cells move under a finger that holds still.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _follow();
    });
  }

  @override
  Widget build(BuildContext context) => RawGestureDetector(
    // Each cell offers a long press of its own to assistive technologies.
    excludeFromSemantics: true,
    gestures: {
      _SlotLongPress: GestureRecognizerFactoryWithHandlers<_SlotLongPress>(
        () => _SlotLongPress(startsAt: _startsOnSlot, debugOwner: this),
        (r) => r
          ..onLongPressStart = ((d) => _start(d.globalPosition))
          ..onLongPressMoveUpdate = ((d) => _move(d.globalPosition))
          ..onLongPressEnd = ((_) => _end())
          ..onLongPressCancel = _end,
      ),
      if (widget.selecting)
        _SlotSidewaysDrag:
            GestureRecognizerFactoryWithHandlers<_SlotSidewaysDrag>(
              () =>
                  _SlotSidewaysDrag(startsAt: _startsOnSlot, debugOwner: this),
              (r) => r
                // Starts on the shot the finger went down on.
                ..dragStartBehavior = DragStartBehavior.down
                ..onStart = ((d) => _start(d.globalPosition))
                ..onUpdate = ((d) => _move(d.globalPosition))
                ..onEnd = ((_) => _end())
                ..onCancel = _end,
            ),
    },
    child: widget.child,
  );
}

/// A long press that only a finger put down on a shot can start.
class _SlotLongPress extends LongPressGestureRecognizer {
  new({required this.startsAt, super.debugOwner});

  final bool Function(Offset global) startsAt;

  @override
  bool isPointerAllowed(PointerDownEvent event) =>
      super.isPointerAllowed(event) && startsAt(event.position);
}

/// A sideways drag that only a finger put down on a shot can start.
class _SlotSidewaysDrag extends HorizontalDragGestureRecognizer {
  new({required this.startsAt, super.debugOwner});

  final bool Function(Offset global) startsAt;

  @override
  bool isPointerAllowed(PointerEvent event) =>
      super.isPointerAllowed(event) && startsAt(event.position);
}
