import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:grphoto/src/library/domain/library_model.dart';
import 'package:grphoto/src/library/domain/shot.dart';

/// What the phone's selection bar does next to the shots shown.
enum BulkSelect { notDownloaded, all, none }

/// Which shots of the Library are chosen, by [Shot.key].
///
/// On a phone, choosing is a mode ([selecting]): [start] or a drag begins it,
/// and taps, further drags and [bulkSelect] go on with it. The shots chosen
/// stay chosen while a filter hides them.
///
/// With a mouse and a keyboard there is no mode. The grid passes its shots to
/// [follow], and [select], [toggle], [extendTo], [selectAll] and the two moves
/// choose among those only. Where one shot is looked at, [showBy] and [show] go
/// through them, and [pick] puts together those to keep ([picked]).
final class ShotSelection extends ChangeNotifier {
  Set<String> _chosen = {};
  bool _selecting = false;
  bool _picked = false;
  _Drag? _drag;

  /// The shots last given to [follow], and the place of each by key.
  List<Shot> _shots = const [];
  Map<String, int> _places = const {};

  /// The place in [_shots] a range starts from: the shot last clicked, or
  /// moved to without extending.
  int? _anchor;

  /// The place in [_shots] of [current].
  int? _current;

  /// What was chosen before a range from [_anchor] was laid over it.
  Set<String> _beforeRange = const {};

  /// The phone is choosing shots, possibly with none chosen yet.
  bool get selecting => _selecting;

  /// The shots chosen were put together by the user, rather than being the one
  /// clicked or shown last. Showing another shot leaves them as they are.
  bool get picked => _picked;

  /// The followed shot last clicked or moved to, chosen or not. After it left
  /// the grid, the one that took its place.
  Shot? get current => switch (_current) {
    final place? => _shots[place],
    null => null,
  };

  /// The shots last given to [follow].
  List<Shot> get shots => _shots;

  /// The place of [current] in [shots].
  int? get currentPlace => _current;

  bool contains(Shot shot) => _chosen.contains(shot.key);

  /// The chosen ones of [shots], in their order.
  List<Shot> chosenOf(List<Shot> shots) => [
    for (final s in shots)
      if (contains(s)) s,
  ];

  /// Begins the phone's choosing with the shot [key].
  void start(String key) {
    _selecting = true;
    _chosen.add(key);
    notifyListeners();
  }

  /// Chooses the shot [key], or leaves it out. With none left the phone stops
  /// choosing.
  void toggle(String key) {
    if (!_chosen.remove(key)) _chosen.add(key);
    if (_chosen.isEmpty) _selecting = false;
    _picked = _chosen.isNotEmpty;
    if (_places[key] case final place?) {
      _anchor = _current = place;
      _beforeRange = {..._chosen};
    }
    notifyListeners();
  }

  /// Leaves every shot out, which ends the phone's choosing.
  void clear() {
    _selecting = false;
    _picked = false;
    _chosen = {};
    _drag = null;
    notifyListeners();
  }

  /// The next [bulkSelect] step for the shots [shown]: chooses those not
  /// downloaded yet, then all, then none. Not downloaded is a step only while
  /// it is some of the shots shown, not all or none of them.
  BulkSelect nextBulkSelect(
    List<Shot> shown, {
    required bool Function(Shot) isDownloaded,
  }) {
    if (shown.every(contains)) return BulkSelect.none;
    final notDownloaded = shown.where((s) => !isDownloaded(s)).toList();
    if (notDownloaded.isEmpty || notDownloaded.length == shown.length) {
      return BulkSelect.all;
    }
    return notDownloaded.every(contains)
        ? BulkSelect.all
        : BulkSelect.notDownloaded;
  }

  /// Adds to the shots chosen, except that none leaves every shot out, with
  /// the phone still choosing \[design\]: the bar's close button stops that.
  void bulkSelect(
    BulkSelect step,
    List<Shot> shown, {
    required bool Function(Shot) isDownloaded,
  }) {
    switch (step) {
      case BulkSelect.notDownloaded:
        _chosen.addAll([
          for (final s in shown)
            if (!isDownloaded(s)) s.key,
        ]);
      case BulkSelect.all:
        _chosen.addAll(shown.map((s) => s.key));
      case BulkSelect.none:
        _chosen.clear();
    }
    notifyListeners();
  }

  /// A finger's drag across [shots] began on the shot [key]. The drag chooses
  /// the shots it passes over, or leaves them out when that one was chosen.
  /// It keeps to [shots] when the listing changes under it.
  void startDrag(List<Shot> shots, String key) {
    final places = placesByKey(shots);
    final anchor = places[key];
    if (anchor == null) return;
    _selecting = true;
    _drag = (
      shots: shots,
      places: places,
      anchor: anchor,
      chooses: !_chosen.contains(key),
      before: _chosen,
    );
    updateDrag(key);
  }

  /// Every shot from the one the drag began on to [key] is chosen, or left
  /// out, and every other shot is as it was before the drag.
  void updateDrag(String key) {
    final drag = _drag;
    final to = drag?.places[key];
    if (drag == null || to == null) return;
    final passed = _keysBetween(drag.shots, drag.anchor, to);
    _chosen = drag.chooses
        ? {...drag.before, ...passed}
        : drag.before.difference(passed);
    notifyListeners();
  }

  /// With no shot left chosen, choosing ends, as when the last chosen shot is
  /// tapped.
  void endDrag() {
    if (_drag == null) return;
    _drag = null;
    if (_chosen.isEmpty) _selecting = false;
    notifyListeners();
  }

  /// Keeps to [shots], those the grid shows now. Chosen shots that left are
  /// no longer chosen, and nothing is chosen in their place; [current] and the
  /// start of a range pass to the nearest shot that stayed.
  void follow(List<Shot> shots) {
    if (identical(shots, _shots)) return;
    final places = placesByKey(shots);
    int? now(int? place) =>
        place == null ? null : nearestPlace(_shots, place, places);
    _anchor = now(_anchor);
    _current = now(_current);
    _chosen = _chosen.where(places.containsKey).toSet();
    _beforeRange = _beforeRange.where(places.containsKey).toSet();
    _picked = _picked && _chosen.isNotEmpty;
    _shots = shots;
    _places = places;
    notifyListeners();
  }

  /// Chooses the shot [key] and no other.
  void select(String key) {
    if (_places[key] case final place?) _selectOnly(place);
  }

  /// Chooses every shot from the one last clicked to [key]. This replaces the
  /// last range from there; other chosen shots stay. With nothing chosen it
  /// is a [select].
  void extendTo(String key) {
    if (_places[key] case final place?) _extendTo(place);
  }

  /// Chooses every followed shot.
  void selectAll() {
    if (_shots.isEmpty) return;
    _chosen = {..._places.keys};
    _picked = true;
    _beforeRange = {..._chosen};
    _anchor ??= 0;
    _current ??= 0;
    notifyListeners();
  }

  /// Moves [by] shots from [current], back when negative, and stops at the
  /// first and the last. Chooses the shot reached, or with [extend] the range
  /// to it. With nothing chosen it chooses [current], or the first shot.
  void moveBy(int by, {bool extend = false}) =>
      _move((from) => (from + by).clamp(0, _shots.length - 1), extend: extend);

  /// As [moveBy], to the shot in the same column of the line of shots above
  /// ([down] unset) or below, or the last of a shorter line. [lines] are of
  /// the followed shots.
  void moveLine(
    List<GridLine> lines, {
    required bool down,
    bool extend = false,
  }) => _move((from) {
    final rows = lines.whereType<GridShotsLine>().toList();
    final row = rows.lastIndexWhere((r) => r.first <= from);
    final to = row < 0 ? null : row + (down ? 1 : -1);
    if (to == null || to < 0 || to == rows.length) return from;
    final column = from - rows[row].first;
    return rows[to].first + min(column, rows[to].shots.length - 1);
  }, extend: extend);

  /// Makes the shot [key] the [current] one, and the only one chosen unless
  /// others were [picked].
  void show(String key) {
    if (_places[key] case final place?) _show(place);
  }

  /// As [show], for the shot [by] places from [current], as far as there are
  /// any; without a current one, for the first.
  void showBy(int by) {
    if (_shots.isEmpty) return;
    final current = _current;
    _show(current == null ? 0 : (current + by).clamp(0, _shots.length - 1));
  }

  void _show(int place) {
    if (!_picked) return _selectOnly(place);
    _anchor = _current = place;
    _beforeRange = {..._chosen};
    notifyListeners();
  }

  /// Adds [current] to the shots [picked], or leaves it out. The first pick
  /// begins them, and without the last one [current] is only shown again.
  void pick() {
    final place = _current;
    if (place == null) return;
    final key = _shots[place].key;
    if (!_picked) {
      _selectOnly(place, picked: true);
    } else if (_chosen.length == 1 && _chosen.contains(key)) {
      _selectOnly(place);
    } else {
      toggle(key);
    }
  }

  /// Ends [picked]: only [current] is chosen.
  void dropPicks() {
    if (_current case final place?) {
      _selectOnly(place);
    } else {
      clear();
    }
  }

  void _move(int Function(int from) step, {required bool extend}) {
    if (_shots.isEmpty) return;
    final from = _current;
    if (from == null || _chosen.isEmpty) return _selectOnly(from ?? 0);
    final to = step(from);
    if (extend) {
      _extendTo(to);
    } else {
      _selectOnly(to);
    }
  }

  void _selectOnly(int place, {bool picked = false}) {
    _chosen = {_shots[place].key};
    _picked = picked;
    _beforeRange = const {};
    _anchor = _current = place;
    notifyListeners();
  }

  void _extendTo(int place) {
    final anchor = _anchor;
    if (anchor == null || _chosen.isEmpty) return _selectOnly(place);
    _chosen = {..._beforeRange, ..._keysBetween(_shots, anchor, place)};
    _picked = _chosen.length > 1;
    _current = place;
    notifyListeners();
  }
}

/// A drag under way: the grid's shots when it began and the place of each by
/// key, where it began, and what was chosen before.
typedef _Drag = ({
  List<Shot> shots,
  Map<String, int> places,
  int anchor,
  bool chooses,
  Set<String> before,
});

/// The keys of [shots] from one place to the other, both included.
Set<String> _keysBetween(List<Shot> shots, int a, int b) => {
  for (var i = min(a, b); i <= max(a, b); i++) shots[i].key,
};
