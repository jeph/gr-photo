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
/// With a mouse and a keyboard there is no mode, and the shot looked at
/// ([current]) is something else than those chosen: [show], [moveBy] and
/// [moveLine] go through the shots given to [follow] and leave the choice
/// as it is, which [toggle], [toggleAll], [extendTo] and [selectAll] change.
final class ShotSelection extends ChangeNotifier {
  Set<String> _chosen = {};
  bool _selecting = false;
  _Drag? _drag;

  /// The shots last given to [follow], and the place of each by key.
  List<Shot> _shots = const [];
  Map<String, int> _places = const {};

  /// All the shots there are, last given to [follow].
  List<Shot> _listing = const [];

  /// The place in [_shots] a range starts from: the shot last shown, chosen or
  /// left out by itself.
  int? _anchor;

  /// The place in [_shots] of [current].
  int? _current;

  /// The last change was a range from [_anchor], which an arrow key goes on
  /// with. Otherwise one begins at [current].
  bool _ranging = false;

  /// What was chosen before a range from [_anchor] was laid over it.
  Set<String> _beforeRange = const {};

  /// Where across the lines [moveLine] goes up and down, until [current]
  /// changes in another way.
  double? _across;

  /// The phone is choosing shots, possibly with none chosen yet.
  bool get selecting => _selecting;

  /// The followed shot looked at, chosen or not. After it left the grid, the
  /// one that took its place.
  Shot? get current => switch (_current) {
    final place? => _shots[place],
    null => null,
  };

  /// The shots last given to [follow].
  List<Shot> get shots => _shots;

  /// The place of [current] in [shots].
  int? get currentPlace => _current;

  bool get isEmpty => _chosen.isEmpty;

  /// How many shots are chosen, those a filter hides included.
  int get count => _chosen.length;

  bool contains(Shot shot) => _chosen.contains(shot.key);

  /// Whether the shot [key] is among [shots].
  bool follows(String key) => _places.containsKey(key);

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

  /// Chooses the shot [key], or leaves it out. [current] stays. With none left
  /// the phone stops choosing.
  void toggle(String key) {
    if (!_chosen.remove(key)) _chosen.add(key);
    if (_chosen.isEmpty) _selecting = false;
    if (_places[key] case final place?) _anchor = place;
    _endRange();
    notifyListeners();
  }

  /// Chooses every one of [shots], or leaves them out when all are chosen.
  void toggleAll(List<Shot> shots) {
    final keys = shots.map((s) => s.key);
    if (shots.every(contains)) {
      _chosen.removeAll(keys);
    } else {
      _chosen.addAll(keys);
    }
    _endRange();
    notifyListeners();
  }

  /// Leaves every shot out, which ends the phone's choosing.
  void clear() {
    _selecting = false;
    _chosen = {};
    _endRange();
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

  /// Keeps to [shots], those the grid shows now. Chosen shots that are not in
  /// [listing], which are all there are, are no longer chosen. [current] and
  /// the start of a range pass to the nearest shot that stayed.
  void follow(List<Shot> shots, {List<Shot>? listing}) {
    final all = listing ?? shots;
    if (identical(shots, _shots) && identical(all, _listing)) return;
    final places = placesByKey(shots);
    int? now(int? place) =>
        place == null ? null : nearestPlace(_shots, place, places);
    _anchor = now(_anchor);
    _current = now(_current);
    final there = identical(all, shots) ? places : placesByKey(all);
    _chosen = _chosen.where(there.containsKey).toSet();
    // A range is of shots shown, so it can't leave out one that no longer is.
    _beforeRange = {
      ..._beforeRange.where(there.containsKey),
      ..._chosen.where((key) => !places.containsKey(key)),
    };
    _shots = shots;
    _listing = all;
    _places = places;
    notifyListeners();
  }

  /// Chooses every shot from the one last shown, chosen or left out to [key],
  /// which becomes the [current] one. This replaces the last range from there;
  /// other chosen shots stay.
  void extendTo(String key) {
    if (_places[key] case final place?) _extendTo(place);
  }

  /// Chooses every followed shot, besides those chosen that a filter hides.
  void selectAll() {
    if (_shots.isEmpty) return;
    _chosen = {..._chosen, ..._places.keys};
    _endRange();
    _anchor ??= 0;
    _current ??= 0;
    notifyListeners();
  }

  /// Makes the shot [key] the [current] one.
  void show(String key) {
    if (_places[key] case final place?) _show(place);
  }

  /// Makes the shot [by] places from [current] the current one, back when
  /// negative, as far as there are any; without a current one, the first. With
  /// [extend] it also chooses the range to that shot.
  void moveBy(int by, {bool extend = false}) =>
      _move((from) => (from + by).clamp(0, _shots.length - 1), extend: extend);

  /// As [moveBy], to the shot above ([down] unset) or below: the one that lies
  /// where the first of several such moves began, or nearest to it. [lines]
  /// are of the followed shots, and [spanOf] tells where the shot at a place
  /// starts and ends across its line, on one scale for all lines.
  void moveLine(
    List<GridLine> lines, {
    required ShotSpan Function(int place) spanOf,
    required bool down,
    bool extend = false,
  }) {
    double? across;
    _move((from) {
      final rows = lines.whereType<GridShotsLine>().toList();
      final row = rows.lastIndexWhere((r) => r.first <= from);
      if (row < 0) return from;
      final (:start, :end) = spanOf(from);
      final at = across = _across ?? (start + end) / 2;
      final to = row + (down ? 1 : -1);
      if (to < 0 || to == rows.length) return from;
      return _nearest(rows[to], at, spanOf);
    }, extend: extend);
    _across = across;
  }

  /// The place of the shot on [line] that lies at [across], or else ends
  /// nearest to it.
  static int _nearest(
    GridShotsLine line,
    double across,
    ShotSpan Function(int place) spanOf,
  ) {
    var nearest = line.first;
    var least = double.infinity;
    for (var i = line.first; i < line.first + line.shots.length; i++) {
      final (:start, :end) = spanOf(i);
      final away = max(0, max(start - across, across - end)).toDouble();
      if (away >= least) continue;
      nearest = i;
      least = away;
    }
    return nearest;
  }

  void _show(int place) {
    _anchor = _current = place;
    _across = null;
    _endRange();
    notifyListeners();
  }

  void _endRange() {
    _ranging = false;
    _beforeRange = {..._chosen};
  }

  void _move(int Function(int from) step, {required bool extend}) {
    if (_shots.isEmpty) return;
    final from = _current;
    final to = from == null ? 0 : step(from);
    if (!extend) return _show(to);
    if (!_ranging) {
      _anchor = from;
      _beforeRange = {..._chosen};
    }
    _extendTo(to);
  }

  void _extendTo(int place) {
    final anchor = _anchor ??= place;
    _chosen = {..._beforeRange, ..._keysBetween(_shots, anchor, place)};
    _current = place;
    _across = null;
    _ranging = true;
    notifyListeners();
  }
}

/// Where a shot starts and ends across its line.
typedef ShotSpan = ({double start, double end});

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
