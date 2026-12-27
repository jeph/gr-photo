import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:gr_camera/gr_camera.dart';

import 'package:grphoto/src/cameras/domain/camera_store.dart';
import 'package:grphoto/src/library/domain/listing_repository.dart';
import 'package:grphoto/src/library/domain/shot.dart';

enum LibraryFilter { all, jpeg, raw, video, notDownloaded }

/// What keeps copies of camera files (images, movies, download records),
/// told what [LibraryModel] finds out about the file at each path.
abstract interface class FileCopies {
  /// Something besides the library's cached info, such as a download,
  /// depends on which file [serial]'s [f] is, so its path is checked on
  /// each link even without cached info.
  bool isRecorded(String serial, CameraFile f);

  /// [serial]'s [f] now holds another file than the library's cached info
  /// describes.
  void stale(String serial, CameraFile f);

  /// [serial]'s [f] left the listing: deleted on the camera, or its card
  /// taken out. What is kept of it is stale too.
  void gone(String serial, CameraFile f);

  /// The camera of [current] gave the first info the library has of [f]:
  /// copies made on an earlier link may be of another file that was at
  /// its path then, so those go. True when one did. Download records are
  /// left to [checked].
  bool dropUnchecked(CameraLibrary current, CameraFile f);

  /// [serial]'s camera reports [now] for [f]. [vouched] when the library's
  /// info of the path, cached before, matches it.
  void checked(
    String serial,
    CameraFile f,
    FileInfo now, {
    required bool vouched,
  });
}

/// The current camera's ([CameraStore.current]) photos as shots, kept per
/// camera serial in [listings] so the grid appears at once and offline.
///
/// A camera path can come back with another file (a card swapped, a shot
/// deleted and taken again), and the listing gives names only. So on each
/// link, and again on a refresh the user asks for, the camera's `/info` of
/// every listed file with cached info or a record in [copies] is read again
/// in the background. When the answer differs from the cached info
/// ([FileInfo.sameContent]), or the file left the listing, [copies] drops what
/// it keeps of the file and [revision] changes; until then, and offline, what
/// is cached shows. When the first info of a file arrives, copies of it made
/// on an earlier link go, as nothing told what they were of. \[design\]
/// Not checked: a path reused while one link lasts (until the user refreshes).
final class LibraryModel extends ChangeNotifier {
  new({
    required this.listings,
    required this.cameras,
    required this.link,
    required this.queue,
    this.copies,
    this.changeDebounce = const Duration(milliseconds: 800),
    this.saveDelay = const Duration(seconds: 2),
    this.infoTimeout = const Duration(seconds: 10),
  }) : _infoRequests = SharedRequests(queue) {
    link.addListener(_onLink);
    cameras.addListener(_followCurrent);
    _followCurrent();
  }

  final FileCopies? copies;

  final ListingRepository listings;

  final CameraStore cameras;
  final ValueListenable<CameraLibrary?> link;

  /// Shared with the image loader so the camera sees at most its
  /// concurrency in requests from the library.
  final RequestQueue queue;
  final Duration changeDebounce;
  final Duration saveDelay;

  /// Deadline of one `/info` request, so a camera that stops answering
  /// frees its queue slot and the grid can retry.
  final Duration infoTimeout;
  final SharedRequests<FileInfo> _infoRequests;

  /// [CameraStore.current]'s serial when last seen. [serial] becomes it
  /// once the previous camera's listing is saved.
  String? _current;
  Future<void> _switched = Future.value();

  String? _serial;
  List<Shot>? _shots;
  List<CameraFile> _files = const [];
  final Map<String, FileInfo> _info = {};
  DateTime? _listedAt;
  bool _refreshing = false;
  bool _refreshAgain = false;
  bool _loadingCache = false;
  Object? _error;
  CameraLibrary? _subscribedLink;
  StreamSubscription<void>? _changes;
  Timer? _changeTimer;
  Timer? _saveTimer;
  Future<void> _saving = Future.value();
  int _generation = 0;
  bool _disposed = false;

  /// Keys of the files whose cached copies the camera confirmed on
  /// [_confirmedOn], the link they were checked on.
  final Set<String> _confirmed = {};
  CameraLibrary? _confirmedOn;

  /// Background `/info` checks on [_confirmedOn].
  final List<RequestTicket<FileInfo>> _checks = [];
  final Map<String, int> _revisions = {};
  int _gridRevision = 0;

  /// The camera whose listing this is. Lags behind [CameraStore.current]
  /// while the previous camera's listing is saved.
  String? get serial => _serial;

  /// Shots newest first; null until a listing or the cache is read.
  List<Shot>? get shots => _shots;

  /// When the shown listing was read from the camera.
  DateTime? get listedAt => _listedAt;

  bool get connected => _ownLink != null;

  bool get refreshing => _refreshing;
  bool get loadingCache => _loadingCache;

  /// The last refresh failed; [shots] keeps the previous listing.
  Object? get error => _error;

  FileInfo? info(CameraFile f) => _info[f.key];

  /// The size of [files] together in bytes; null until it is known of each.
  int? sizeOf(Iterable<CameraFile> files) {
    var bytes = 0;
    for (final f in files) {
      final size = info(f)?.size;
      if (size == null) return null;
      bytes += size;
    }
    return bytes;
  }

  /// Changes each time [f]'s path turns out to hold another file than the
  /// one cached, so an image of it shown is loaded again.
  int revision(CameraFile f) => _revisions[f.key] ?? 0;

  /// Changes each time the capture date or the orientation known for a file of
  /// [shots] ([FileInfo.taken], [FileInfo.orientation]) does, so the grid's
  /// lines are worked out again only then. A new listing is another [shots]
  /// and leaves this as it is.
  int get gridRevision => _gridRevision;

  /// Completes when the model has switched to the current camera's
  /// library: its cached listing is read and, when it is connected, its
  /// refresh has started.
  Future<void> get switched => _switched;

  /// The link when it belongs to the camera of the listing ([serial]), else
  /// null. [serial] can lag behind the connected camera while a switch saves
  /// and reads listings, so everything that asks the camera goes through here:
  /// nothing for one camera then reaches another's listing.
  CameraLibrary? get _ownLink {
    final current = link.value;
    return current != null && current.serial == _serial ? current : null;
  }

  /// [_ownLink], after dropping the confirmations and checks of a previous
  /// link: a new link may reach another card.
  CameraLibrary? _confirming() {
    final current = _ownLink;
    if (identical(current, _confirmedOn)) return current;
    _confirmedOn = current;
    _confirmed.clear();
    for (final check in _checks) {
      check.cancel();
    }
    _checks.clear();
    return current;
  }

  void _followCurrent() {
    final serial = cameras.current?.serial;
    if (serial == _current) return;
    _current = serial;
    _switched = _switchTo(serial);
  }

  /// A switch superseded while it saves the previous listing stops there.
  Future<void> _switchTo(String? serial) async {
    if (serial == _serial) return;
    await _flushSave();
    if (_disposed || serial != _current) return;
    final generation = ++_generation;
    _serial = serial;
    _shots = null;
    _files = const [];
    _info.clear();
    _revisions.clear();
    _listedAt = null;
    _error = null;
    // A refresh or cache read for the previous camera may still be pending;
    // it no longer owns these flags (its generation check skips them), so
    // they restart here.
    _refreshing = false;
    _refreshAgain = false;
    _loadingCache = false;
    queue.clear();
    _subscribeChanges(null);
    if (serial == null) {
      _notify();
      return;
    }
    _loadingCache = true;
    _notify();
    await _readCache(serial, generation);
    if (generation != _generation) return;
    _loadingCache = false;
    _notify();
    _onLink();
  }

  /// Reads the camera's listing again and checks every cached file against
  /// it once more. Does nothing while offline; a refresh requested during
  /// one runs once more afterwards.
  Future<void> refresh() {
    _confirmed.clear();
    return _refresh('user');
  }

  /// [reason] says why the listing is read, for the trace.
  Future<void> _refresh(String reason) async {
    final current = _ownLink;
    if (current == null) return;
    if (_refreshing) {
      _refreshAgain = true;
      return;
    }
    final generation = _generation;
    _refreshing = true;
    _notify();
    try {
      final listing = await current.listFiles(reason: reason);
      if (generation != _generation) return;
      // A storage that answered with an error keeps the files it had: they
      // are unknown, not gone.
      final files = [
        ...listing.files,
        for (final f in _files)
          if (listing.failed.contains(f.storage)) f,
      ];
      final keys = {for (final f in files) f.key};
      final gone = [
        for (final f in _files)
          if (!keys.contains(f.key)) f,
      ];
      _files = files;
      _shots = groupShots(files);
      _listedAt = DateTime.now();
      _error = null;
      _info.removeWhere((k, _) => !keys.contains(k));
      for (final f in gone) {
        _stale(f, gone: true);
      }
      _revalidate(current);
      _scheduleSave(immediately: true);
    } on Object catch (e) {
      if (generation != _generation) return;
      // A failed listing usually means the Wi-Fi went; the app then
      // returns to the Cameras screen, so the error is kept only while the
      // camera still answers.
      final answers = await current.checkWifi(after: 'listing');
      if (generation != _generation || !answers) return;
      _error = e;
    } finally {
      if (generation == _generation) {
        _refreshing = false;
        _notify();
        if (_refreshAgain) {
          _refreshAgain = false;
          unawaited(_refresh('again'));
        }
      }
    }
  }

  /// As [requestInfo], but gives the cached info, or null without it, when the
  /// request fails.
  Future<FileInfo?> ensureInfo(CameraFile f) {
    final known = _info[f.key];
    final ticket = requestInfo(f);
    if (ticket == null) return Future.syncValue(known);
    return ticket.future.then<FileInfo?>(
      (i) => i,
      onError: (Object _) => known,
    );
  }

  /// Fetches a file's info from the camera, shared with every other caller
  /// asking for it; cancelling the ticket drops the request if nobody else
  /// waits. The cached info when offline or already confirmed on this link;
  /// null when offline without it. The ticket fails when the request did.
  RequestTicket<FileInfo>? requestInfo(CameraFile f) {
    final known = _info[f.key];
    final current = _confirming();
    if (known != null && (current == null || _confirmed.contains(f.key))) {
      return RequestTicket.done(known);
    }
    if (current == null) return null;
    return _requestInfo(f, current);
  }

  RequestTicket<FileInfo> _requestInfo(
    CameraFile f,
    CameraLibrary current, {
    bool background = false,
  }) {
    final generation = _generation;
    final key = '${current.serial}|$generation|${f.key}';
    return _infoRequests.join(
      key,
      current,
      (signal) async {
        // Past the deadline the request closes at once, freeing its slot.
        final info = await current.fileInfo(f, abort: signal.aborted);
        if (generation == _generation) _accept(f, info, current);
        return info;
      },
      timeout: infoTimeout,
      background: background,
    );
  }

  /// [info] is what [from]'s camera says of [f] now. An answer that only
  /// confirms the info cached (every file's, after each join) changes
  /// nothing a listener shows, so it is neither announced nor saved.
  void _accept(CameraFile f, FileInfo info, CameraLibrary from) {
    final known = _info[f.key];
    _info[f.key] = info;
    final same = known != null && known.sameContent(info);
    if (known == null) {
      // Nothing told what copies from an earlier link were of.
      if (copies?.dropUnchecked(from, f) ?? false) {
        _revisions[f.key] = revision(f) + 1;
      }
    } else if (!same) {
      _stale(f);
    }
    if (identical(_confirming(), from)) _confirmed.add(f.key);
    copies?.checked(from.serial, f, info, vouched: same);
    if (known == info) return;
    if (known?.taken != info.taken || known?.orientation != info.orientation) {
      _gridRevision++;
    }
    _scheduleSave();
    _notify();
  }

  /// Reads again, in the background, the info of every listed file not
  /// confirmed on [current] yet, except one without cached info or a record in
  /// [copies]: there is nothing the answer could disprove.
  void _revalidate(CameraLibrary current) {
    if (!identical(_confirming(), current)) return;
    for (final f in _files) {
      if (_confirmed.contains(f.key)) continue;
      if (!_info.containsKey(f.key) &&
          !(copies?.isRecorded(current.serial, f) ?? false)) {
        continue;
      }
      final check = _requestInfo(f, current, background: true);
      _checks.add(check);
      // A check that fails leaves the file unconfirmed: the next link, or
      // a cell showing it, asks again.
      unawaited(
        check.future
            .then<void>((_) {}, onError: (Object _) {})
            .whenComplete(() => _checks.remove(check)),
      );
    }
  }

  /// [f]'s cached copies no longer show what is at its path; [gone] when
  /// it left the listing.
  void _stale(CameraFile f, {bool gone = false}) {
    _revisions[f.key] = revision(f) + 1;
    _confirmed.remove(f.key);
    final serial = _serial;
    if (serial == null) return;
    if (gone) {
      copies?.gone(serial, f);
    } else {
      copies?.stale(serial, f);
    }
  }

  void _onLink() {
    if (_loadingCache) return;
    final current = _confirming();
    if (current == null) {
      _subscribeChanges(null);
      _notify();
      return;
    }
    if (identical(current, _subscribedLink)) return;
    _subscribeChanges(current);
    _notify();
    unawaited(_refresh('connected'));
  }

  void _subscribeChanges(CameraLibrary? current) {
    _subscribedLink = current;
    _changeTimer?.cancel();
    unawaited(_changes?.cancel());
    _changes = current?.listingChanges.listen((_) {
      _changeTimer?.cancel();
      _changeTimer = Timer(
        changeDebounce,
        () => unawaited(_refresh('listingChange')),
      );
    });
  }

  Future<void> _readCache(String serial, int generation) async {
    final cached = await listings.read(serial);
    if (cached == null || generation != _generation) return;
    _info.addAll(cached.info);
    _files = cached.files;
    _shots = groupShots(cached.files);
    _listedAt = cached.listedAt;
  }

  void _scheduleSave({bool immediately = false}) {
    _saveTimer?.cancel();
    if (immediately) {
      _save();
    } else {
      _saveTimer = Timer(saveDelay, _save);
    }
  }

  void _save() {
    _saveTimer = null;
    final serial = _serial;
    final shots = _shots;
    if (serial == null || shots == null) return;
    // Copies: the collections change while the write waits its turn.
    final listing = (
      files: List.of(_files),
      info: Map.of(_info),
      listedAt: _listedAt,
    );
    _saving = _saving
        .then((_) => listings.write(serial, listing))
        .catchError((_) {});
  }

  Future<void> _flushSave() async {
    if (_saveTimer != null) {
      _saveTimer!.cancel();
      _save();
    }
    await _saving;
  }

  /// Completes when the listing and info known so far are on disk.
  Future<void> flush() => _flushSave();

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    // A refresh or info request still in flight must not write afterwards.
    _generation++;
    link.removeListener(_onLink);
    cameras.removeListener(_followCurrent);
    _changeTimer?.cancel();
    unawaited(_changes?.cancel());
    for (final check in _checks) {
      check.cancel();
    }
    if (_saveTimer != null) {
      _saveTimer!.cancel();
      _save();
    }
    super.dispose();
  }
}

@immutable
final class FilteredShots {
  const new(this.shots, this.counts);

  factory of(
    List<Shot> all,
    LibraryFilter filter,
    bool Function(Shot) downloaded,
  ) {
    bool matches(Shot s, LibraryFilter f) => switch (f) {
      LibraryFilter.all => true,
      LibraryFilter.jpeg => s.hasJpeg,
      LibraryFilter.raw => s.hasRaw,
      LibraryFilter.video => s.isVideo,
      LibraryFilter.notDownloaded => !downloaded(s),
    };
    final counts = {
      for (final f in LibraryFilter.values)
        f: f == LibraryFilter.all
            ? all.length
            : all.where((s) => matches(s, f)).length,
    };
    return FilteredShots(
      filter == LibraryFilter.all
          ? all
          : [
              for (final s in all)
                if (matches(s, filter)) s,
            ],
      counts,
    );
  }

  final List<Shot> shots;
  final Map<LibraryFilter, int> counts;
}

@immutable
final class DaySection {
  const new(this.day, this.shots);

  /// Midnight of the day, or null for leading shots whose date is not
  /// known yet.
  final DateTime? day;
  final List<Shot> shots;
}

/// Splits [shots] (newest first) into days by capture date. Dates arrive
/// lazily, so a shot without one stays with the shot before it; only shots
/// before the first known date form an undated section.
List<DaySection> daySections(List<Shot> shots, DateTime? Function(Shot) taken) {
  final sections = <DaySection>[];
  DateTime? day;
  var current = <Shot>[];
  for (final s in shots) {
    final t = taken(s);
    final d = t == null ? null : DateTime(t.year, t.month, t.day);
    if (d != null && d != day && (current.isNotEmpty || day != null)) {
      if (current.isNotEmpty) sections.add(DaySection(day, current));
      current = <Shot>[];
    }
    if (d != null) day = d;
    current.add(s);
  }
  if (current.isNotEmpty) sections.add(DaySection(day, current));
  return sections;
}

/// One line of the grid. The grid is a list of these so it builds only the
/// lines near the screen: a grid per day would build each day's first cell,
/// and ask the camera for its picture, wherever the day is.
@immutable
sealed class GridLine {
  const new();

  /// Unique in the grid, and the same while lines above it come and go, so
  /// what the line shows is kept through that.
  String get id;
}

/// The label over [section]'s shots, or the space over leading shots
/// without a date when dated days follow them.
final class GridDayLine extends GridLine {
  const new(this.section);

  final DaySection section;

  @override
  String get id => 'day|${section.shots.first.key}';
}

final class GridShotsLine extends GridLine {
  const new(this.first, this.shots, {required this.endsDay});

  /// Where [shots] start among the shots of all the sections.
  final int first;
  final List<Shot> shots;

  /// The day's last row: the next line is another day's, or none.
  final bool endsDay;

  @override
  String get id => 'shots|${shots.first.key}';
}

/// [sections] as the lines of a grid [columns] wide. Leading shots without
/// a date get no line over them while they are all there is.
List<GridLine> gridLines(List<DaySection> sections, int columns) =>
    _linesOf(sections, (shots) => _rowsOf(shots, columns));

/// [sections] as the lines of a gallery, which shows whole photos side by
/// side, each line as wide as the page. [ratioOf] is a shot's width over its
/// height, and [perLine] how much of that fits in a line of the height asked
/// for.
List<GridLine> galleryLines(
  List<DaySection> sections, {
  required double Function(Shot shot) ratioOf,
  required double perLine,
}) => _linesOf(sections, (shots) => _galleryRows(shots, ratioOf, perLine));

List<GridLine> _linesOf(
  List<DaySection> sections,
  List<List<Shot>> Function(List<Shot> shots) rowsOf,
) {
  final lines = <GridLine>[];
  var first = 0;
  for (final section in sections) {
    if (section.day != null || sections.length > 1) {
      lines.add(GridDayLine(section));
    }
    final rows = rowsOf(section.shots);
    for (final (i, row) in rows.indexed) {
      lines.add(GridShotsLine(first, row, endsDay: i == rows.length - 1));
      first += row.length;
    }
  }
  return lines;
}

List<List<Shot>> _rowsOf(List<Shot> shots, int columns) => [
  for (var i = 0; i < shots.length; i += columns)
    shots.sublist(i, min(i + columns, shots.length)),
];

/// Fills one row after the other, so that a photo found to be upright moves
/// only those after it.
List<List<Shot>> _galleryRows(
  List<Shot> shots,
  double Function(Shot shot) ratioOf,
  double perLine,
) {
  final rows = <List<Shot>>[];
  var row = <Shot>[];
  var filled = 0.0;
  for (final shot in shots) {
    final ratio = ratioOf(shot);
    // The row ends where it comes closest to being full.
    if (row.isNotEmpty && filled + ratio - perLine > perLine - filled) {
      rows.add(row);
      row = [];
      filled = 0;
    }
    row.add(shot);
    filled += ratio;
  }
  if (row.isEmpty) return rows;
  if (rows.isEmpty || filled >= perLine * _leastFilled) return rows..add(row);
  return rows..addAll(_even(rows.removeLast() + row, ratioOf, perLine));
}

/// A day's last row that is less full than this is shared out with the one
/// above it, instead of being left short or blown up \[design\].
const _leastFilled = .6;

/// [shots] in one row or two, whichever comes closer to full rows.
List<List<Shot>> _even(
  List<Shot> shots,
  double Function(Shot shot) ratioOf,
  double perLine,
) {
  final total = shots.fold<double>(0, (sum, s) => sum + ratioOf(s));
  if (total / perLine < 2 * perLine / total) return [shots];
  double filled = 0;
  var end = 0;
  while (filled + ratioOf(shots[end]) / 2 < total / 2) {
    filled += ratioOf(shots[end++]);
  }
  return [shots.sublist(0, end), shots.sublist(end)];
}
