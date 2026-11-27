import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'package:gr2_emulator/src/camera/options.dart';
import 'package:gr2_emulator/src/camera/property.dart';

/// A file type of a DCF object and its bit in the `imgs` column
/// (`research/protocol/gr2-http-api.md` §6.1: 1 JPEG, 4 DNG, 0x10 MOV).
enum DcfFileKind {
  /// A JPEG still.
  jpeg(1, 'JPG'),

  /// A DNG raw still.
  dng(4, 'DNG'),

  /// A QuickTime movie.
  movie(0x10, 'MOV');

  new(this.bit, this.extension);

  /// The kind's bit in `imgs`.
  final int bit;

  /// The file name extension, upper case as the camera writes it.
  final String extension;
}

/// The bytes of one file. Another module supplies them (generated
/// pictures); the card only hands them on.
abstract interface class DcfByteSource {
  /// Size of the file in bytes.
  int get length;

  /// The bytes from [start] up to [end].
  Uint8List read(int start, int end);
}

/// A file held in memory.
final class MemoryByteSource implements DcfByteSource {
  /// A file with the content [bytes].
  new(this.bytes);

  /// A file without content.
  new empty() : bytes = Uint8List(0);

  /// The content.
  final Uint8List bytes;

  @override
  int get length => bytes.length;

  @override
  Uint8List read(int start, int end) =>
      Uint8List.sublistView(bytes, start, end);
}

/// The exposure facts and position the camera hands its capture
/// recorder to write into a new picture, in the units of the file's own
/// metadata, from which `/v1/photos/…/info` reads them
/// (`research/protocol/gr2-http-api.md` §6.5).
final class DcfMetadata {
  /// Metadata of one picture.
  const new({
    this.fNumber = 2.8,
    this.iso = 100,
    this.exposureT = 600,
    this.exposureBias = 0,
    this.latitude,
    this.longitude,
  });

  /// Aperture as an f-number.
  final double fNumber;

  /// Sensitivity as an ISO number.
  final int iso;

  /// Exposure time as the integer the firmware formats `tv` from
  /// (`imageProp+0x394`, `research/protocol/gr2-http-api.md` §6.5):
  /// positive, ten times the
  /// denominator (2500 is 1/250 s, 13 is 10/13 s); zero or negative,
  /// minus ten times the seconds (−300 is 30 s).
  final int exposureT;

  /// Exposure compensation in EV.
  final double exposureBias;

  /// Latitude in degrees, north positive; null without a position.
  final double? latitude;

  /// Longitude in degrees, east positive; null without a position.
  final double? longitude;
}

/// One row of the firmware's `dcfobjs` table
/// (`research/protocol/gr2-http-api.md` §6.1): a JPEG, a
/// DNG, a JPEG+DNG pair or a movie under one file number.
final class DcfObject {
  /// A row with the given columns.
  new({
    required this.fileId,
    required this.dirSuffix,
    required this.prefix,
    this.imgs = 0,
    Map<DcfFileKind, DcfByteSource> files = const {},
  }) : files = Map.of(files);

  /// Highest id the DCF layer hands out, directory 999, file 9999
  /// (`FUN_a02a3f84`: `0x3e7270f`).
  static const int lastFileId = 999 << 16 | 9999;

  /// Column `fileid`: `directory number << 16 | file number`.
  final int fileId;

  /// Column `suffix`: the five characters after the directory number,
  /// `RICOH`.
  final String dirSuffix;

  /// Column `prefix`: the four characters before the file number,
  /// `R001`.
  final String prefix;

  /// Column `imgs`: the [DcfFileKind.bit]s of the files present.
  int imgs;

  /// The bytes of each file present.
  final Map<DcfFileKind, DcfByteSource> files;

  /// The DCF directory number, 100 to 999.
  int get dirNumber => fileId >> 16;

  /// The DCF file number, 1 to 9999.
  int get fileNumber => fileId & 0xffff;

  /// The directory name, `%03d%s`.
  String get dirName => '${dirNumber.toString().padLeft(3, '0')}$dirSuffix';

  /// The name of the file of [kind], `%s%04d.EXT`.
  String fileName(DcfFileKind kind) =>
      '$prefix${fileNumber.toString().padLeft(4, '0')}.${kind.extension}';

  /// Whether the row has a file of [kind].
  bool has(DcfFileKind kind) => imgs & kind.bit != 0;

  /// The file the `latest` route serves (`FUN_a02be16c`): the movie if
  /// there is one, the DNG when there is no JPEG, otherwise the JPEG.
  /// The DNG of a pair is reachable by name only.
  DcfFileKind get primaryKind {
    if (has(DcfFileKind.movie)) return DcfFileKind.movie;
    if (has(DcfFileKind.dng) && !has(DcfFileKind.jpeg)) return DcfFileKind.dng;
    return DcfFileKind.jpeg;
  }
}

/// Sort direction of the list routes.
enum DcfOrder {
  /// `order=asc`, the default.
  ascending,

  /// `order=desc`.
  descending,
}

/// The DCF database of one medium: the table `dcfobjs` and the queries
/// the web API runs on it (`research/protocol/gr2-http-api.md` §6.1),
/// beside the files the medium holds.
///
/// Here `dcfobjs` always keeps at most [maxRows] rows. Firmware normally
/// applies that cap, but its pending-before-ready flush can exceed it
/// (research/protocol/gr2-http-api.md §6.1). The emulator refuses captures
/// before readiness and does not model that exception \[design\].
/// Once it is full, each file
/// added or registered goes through `FUN_a02a4dc0` (from the mount scan
/// `FUN_a02a37da` and from capture registration `FUN_a02a3da4`): the
/// oldest-inserted row (`ORDER BY ROWID ASC LIMIT 1`) is read; a file
/// numbered below it gets no row, otherwise that row is deleted and the
/// file inserted. A file without a row stays on the medium: the lists
/// and the picture count do not see it, the routes that open a file by
/// name do. The firmware's `dirs` table, which only `/v1/dirs` reads, is
/// not modelled \[design\].
class DcfDatabase {
  final _files = <int, DcfObject>{};
  final _rows = ListQueue<DcfObject>();
  final _rowsById = <int, DcfObject>{};

  /// The suffix of each directory number on the medium, with rows or
  /// not, empty directories included.
  final _mediumDirs = <int, String>{};

  /// The ids of DCF-named files of another kind on the medium: no row and
  /// no route serves them, but the mount scan counts them.
  final _otherFileIds = <int>{};

  /// Emulator row limit, also the normal firmware mount/capture cap
  /// (`DAT_a02a39f0`, `DAT_a02a3e40`, both `0x270f`). Firmware's
  /// pending-before-ready exception is described above.
  static const int maxRows = 9999;

  /// Id of the newest file number known (`db+0x10`): what the mount found
  /// ([scan]), then each number handed out. 0 when the medium has no DCF
  /// directory.
  int latestFileId = 0;

  /// Suffix of the directory new files go to: always `RICOH`
  /// \[design\].
  String get directorySuffix => 'RICOH';

  /// The rows in insertion order (`ROWID`), at most [maxRows].
  List<DcfObject> get objects => List.unmodifiable(_rows);

  /// Number of rows.
  int get count => _rows.length;

  /// The file object with [fileId] on the medium, whether or not it has
  /// a row.
  DcfObject? byFileId(int fileId) => _files[fileId];

  /// Adds [object] as a file already on the medium and inserts its row,
  /// in the order the files are added, by the rule of the class comment
  /// (the mount scan, `FUN_a02a37da`). The emulator's media hold the
  /// database the camera saved (`research/protocol/gr2-emulator.md` §2),
  /// so the add order stands for the order the camera inserted the rows
  /// \[design\].
  void add(DcfObject object) {
    if (_files.containsKey(object.fileId)) {
      throw ArgumentError.value(object.fileId, 'fileId', 'already present');
    }
    _store(object);
    _insert(object);
  }

  void _store(DcfObject object) {
    _files[object.fileId] = object;
    _mediumDirs.putIfAbsent(object.dirNumber, () => object.dirSuffix);
  }

  /// Records a DCF directory on the medium, with files or not.
  void addDirectory(int dirNumber, String suffix) =>
      _mediumDirs.putIfAbsent(dirNumber, () => suffix);

  /// Records a DCF-named file with an extension other than JPG, DNG or
  /// MOV, such as `R0010002.WAV`.
  void addOtherFile(int fileId) => _otherFileIds.add(fileId);

  /// Inserts the row of [object] by the rule of `FUN_a02a4dc0`. False
  /// when the file gets no row.
  bool _insert(DcfObject object) {
    if (_rows.length >= maxRows) {
      final oldest = _rows.first;
      if (object.fileId < oldest.fileId) return false;
      _rows.removeFirst();
      _rowsById.remove(oldest.fileId);
    }
    _rows.add(object);
    _rowsById[object.fileId] = object;
    return true;
  }

  /// What a mount finds (`FUN_a02a32ca`, its folder callback at
  /// `0xa02a35d2` and file callback at `0xa02a3598`): the highest of file
  /// 0 of the highest DCF directory, empty or not, and every DCF file id
  /// on the medium, with a row or not and of any extension, becomes
  /// [latestFileId] (`research/protocol/gr2-http-api.md` §6.2). When that
  /// names no row, `latest` is null and the next number follows it.
  void scan() {
    var latest = 0;
    for (final dirNumber in _mediumDirs.keys) {
      if (dirNumber << 16 > latest) latest = dirNumber << 16;
    }
    for (final fileId in _files.keys.followedBy(_otherFileIds)) {
      if (fileId > latest) latest = fileId;
    }
    latestFileId = latest;
  }

  /// Hands out the next free DCF number \[design\]: [latestFileId] plus
  /// one, 100-0001 on an empty medium. The number moves to the next
  /// directory after file 9999,
  /// and also when the highest directory has another suffix than
  /// [directorySuffix], so new files never share a number with a
  /// directory of another name. Null when no directory is left.
  int? allocate() {
    final next = _next();
    if (next != null) latestFileId = next;
    return next;
  }

  /// Whether [allocate] has no number left to hand out.
  bool get exhausted => _next() == null;

  int? _next() {
    final last = latestFileId;
    if (last >= DcfObject.lastFileId) return null;
    var dir = last >> 16;
    var file = last & 0xffff;
    // An empty highest directory leaves file 0 of it (scan); only no
    // directory at all starts at 100.
    if (dir < 100) {
      dir = 100;
      file = 0;
    } else {
      final suffix = _mediumDirs[dir]?.toUpperCase();
      final foreign = suffix != null && suffix != directorySuffix;
      if (file >= 9999 || foreign) {
        if (dir == 999) return null;
        dir++;
        if (file >= 9999) file = 0;
      }
    }
    return dir << 16 | file + 1;
  }

  /// The rows of `GET /v1/photos`
  /// (`FUN_a02a98b6`; `research/protocol/gr2-http-api.md` §6.1).
  ///
  /// [after] is exclusive. [upperBound] is the firmware's global `U`:
  /// at 0 both orders select `fileid > after`; otherwise ascending adds
  /// `fileid < U`, and descending selects `fileid > U AND fileid <
  /// after`, the bounds as the firmware passes them (asm at
  /// `0xa02a990a`), which lists nothing with the default `after`.
  /// [limit] 0 or above 3000 means 3000.
  List<DcfObject> list({
    DcfOrder order = DcfOrder.ascending,
    int after = defaultAfter,
    int limit = maxLimit,
    int upperBound = 0,
  }) {
    bool selected(DcfObject object) {
      final id = object.fileId;
      if (upperBound == 0) return id > after;
      if (order == DcfOrder.descending) {
        return id > upperBound && id < after;
      }
      return id > after && id < upperBound;
    }

    return _ordered(_rows.where(selected), order, limit);
  }

  /// The row `/v1/photos/latest` serves (`FUN_a02be048`): the one whose
  /// id is [latestFileId]. Null when that is 0 or the file has no row.
  DcfObject? get latest => _rowsById[latestFileId];

  /// The file `/v1/photos/{dir}/{file}` opens (`FUN_a02bda30`): no
  /// query, the path `%03d%s/%s%04d.%s` must exist. Names compare
  /// without case, as on the card's FAT file system \[inferred\].
  DcfObject? byName({
    required int dirNumber,
    required String dirSuffix,
    required String prefix,
    required int fileNumber,
    required DcfFileKind kind,
  }) {
    final object = byFileId(dirNumber << 16 | fileNumber);
    if (object == null || !object.has(kind)) return null;
    if (object.dirSuffix.toUpperCase() != dirSuffix.toUpperCase()) return null;
    if (object.prefix.toUpperCase() != prefix.toUpperCase()) return null;
    return object;
  }

  /// Records a written file (`FUN_a02a3da4`): a row that exists gains
  /// the file's bit; otherwise the file joins the medium ([create]
  /// supplies the object) and its row is inserted by the rule of the
  /// class comment. Returns the object, which has no row when the rule
  /// skipped it.
  DcfObject register(
    int fileId,
    DcfFileKind kind,
    DcfByteSource source,
    DcfObject Function() create,
  ) {
    var object = _rowsById[fileId];
    if (object == null) {
      object = _files[fileId];
      if (object == null) _store(object = create());
      _insert(object);
    }
    object
      ..imgs |= kind.bit
      ..files[kind] = source;
    return object;
  }

  static List<DcfObject> _ordered(
    Iterable<DcfObject> rows,
    DcfOrder order,
    int limit,
  ) {
    final sorted = rows.toList()..sort((a, b) => a.fileId.compareTo(b.fileId));
    final take = limit <= 0 || limit > maxLimit ? maxLimit : limit;
    final directed = order == DcfOrder.ascending ? sorted : sorted.reversed;
    return directed.take(take).toList();
  }

  /// Default of `after`: directory 100, file 0 (`0x00640000`).
  static const int defaultAfter = 100 << 16;

  /// Default and ceiling of `limit`.
  static const maxLimit = 3000;
}

/// One of the camera's two media (`storages`,
/// `research/protocol/gr2-http-api.md` §5.3).
class StorageMedium {
  /// A medium of [capacityBytes] holding [usedBytes] already.
  new({required this.capacityBytes, this.usedBytes = 0});

  /// Size of the medium.
  final int capacityBytes;

  /// Bytes taken; captures add their counted size.
  int usedBytes;

  /// Bytes promised to accepted captures (`PROPID_RESERVED_MEDIA_SIZE`).
  int get reservedBytes => _reservedBytes;
  int _reservedBytes = 0;

  /// The write-protect switch (SD card only).
  bool writeProtected = false;

  /// The DCF database of the medium.
  final DcfDatabase database = DcfDatabase();

  /// Bytes left after accepted captures reserve their counted costs.
  int get freeBytes {
    final available = capacityBytes - usedBytes - _reservedBytes;
    return available < 0 ? 0 : available;
  }
}

/// One capture's capacity claim, including both files of a RAW pair.
/// Released or consumed by [Storages] (`FUN_a0167d90`).
final class StorageReservation {
  new _(this._medium, this._bytes);

  final StorageMedium _medium;
  int _bytes;
}

/// Why the camera cannot store a capture.
enum StoreRefusal {
  /// The camera is off (`CaptureEngine.addPicture` only).
  cameraOff,

  /// A capture is under way: it has claimed room and may hold a file
  /// number not yet written (`CaptureEngine.addPicture` only).
  capturing,

  /// The medium is mounting or unusable.
  notReady,

  /// The card's write-protect switch is on.
  writeProtected,

  /// No room for another picture.
  full,

  /// File numbers are used up (directory 999, file 9999).
  numbersExhausted,
}

/// An operational store failure: unavailable/protected medium, lost claim,
/// or insufficient capacity (`FUN_a029e2d6` failure path).
final class StorageWriteException implements Exception {
  /// The capture cannot be committed to its medium.
  const new();

  @override
  String toString() => 'Capture cannot be stored on this medium';
}

/// The camera's media: the SD card slot and the internal memory, the
/// mount that makes the DCF database ready, and the properties the web
/// API reads about them.
///
/// The medium in use is the card when one is in the slot, otherwise the
/// internal memory (`FUN_a029b128`: `PROPID_MEDIA` 2 or 1; drives `H:`
/// and `I:`, `FUN_a029aeb0`). The photo routes therefore list the
/// internal memory when there is no card; they answer 406 only while
/// `PROPID_DCF_READY` is 0, that is during a mount.
class Storages {
  /// Media with the internal memory mounted at once and no card.
  /// [internalCapacityBytes] defaults to the GR II's 54 MB \[design\].
  new(
    this._properties,
    this._options, {
    int internalCapacityBytes = 54 * 1024 * 1024,
  }) : internal = StorageMedium(capacityBytes: internalCapacityBytes) {
    _finishMount();
  }

  final PropertyStore _properties;
  final CameraOptions _options;
  Timer? _mountTimer;
  final _reservations = <StorageReservation>{};

  /// The internal memory; always present.
  final StorageMedium internal;

  /// The card in the slot, if any.
  StorageMedium? get card => _card;
  StorageMedium? _card;

  /// The firmware's global `U` (`0xa0389aec`): 0 after power-on, then
  /// one past the id of the last file registered (`FUN_a02a4728`).
  int get upperBound => _upperBound;
  int _upperBound = 0;

  /// The medium captures go to and the photo routes read.
  StorageMedium get active => _card ?? internal;

  /// The database of the medium in use.
  DcfDatabase get database => active.database;

  /// Whether the database is ready (`PROPID_DCF_READY` != 0); when
  /// false the list, image and info routes answer the fixed 406 line
  /// (`research/protocol/gr2-http-api.md` §6.1, §6.4).
  bool get databaseReady => _properties.get(Gr2Property.dcfReady) != 0;

  /// Puts [medium] in the slot. The database is not ready until the
  /// mount ends, [CameraOptions.mountDuration] later.
  void insertCard(StorageMedium medium) {
    _releaseReservations();
    _card = medium;
    _properties.set(Gr2Property.mediaProtect, medium.writeProtected ? 1 : 0);
    _beginMount();
  }

  /// Takes the card out; the internal memory mounts in its place.
  void removeCard() {
    if (_card == null) return;
    _releaseReservations();
    _card = null;
    _properties.set(Gr2Property.mediaProtect, 0);
    _beginMount();
  }

  /// Moves the card's write-protect switch. The camera reads it when
  /// the card is mounted; changing it here takes effect at once
  /// \[design\].
  void setCardWriteProtected({required bool protected}) {
    final card = _card;
    if (card == null) return;
    card.writeProtected = protected;
    _properties.set(Gr2Property.mediaProtect, protected ? 1 : 0);
  }

  /// Why a capture of the current picture format cannot be stored, or
  /// null when it can.
  StoreRefusal? get refusal => refusalFor(frameBytes);

  /// Why a capture counted as [bytes] cannot be stored, or null when it
  /// can: the medium's readiness, protection, room for [bytes] and its
  /// file numbers. A movie passes its own initial claim
  /// ([CameraOptions.movieBytesPerSecond]), not the still format's.
  StoreRefusal? refusalFor(int bytes) {
    if (!databaseReady) return StoreRefusal.notReady;
    if (active.writeProtected) return StoreRefusal.writeProtected;
    if (active.freeBytes < bytes) return StoreRefusal.full;
    if (active.database.exhausted) return StoreRefusal.numbersExhausted;
    return null;
  }

  /// Pictures of the current format that still fit on the medium in
  /// use: free bytes over the counted size of one capture, capped at
  /// 0x7FFFFFFF (the largest nonnegative signed 32-bit property value)
  /// before storage to avoid wrapping with small costs or huge cards
  /// \[design; the firmware's estimate is in `FUN_a029aeda`\].
  int get remainingFrames =>
      (active.freeBytes ~/ frameBytes).clamp(0, 0x7FFFFFFF);

  /// Bytes one capture of the current `PROPID_PICT_SIZE` counts as.
  int get frameBytes => switch (_properties.get(Gr2Property.pictSize)) {
    PictSize.raw => _options.dngFrameBytes,
    PictSize.rawJpeg => _options.dngFrameBytes + _options.jpegFrameBytes,
    _ => _options.jpegFrameBytes,
  };

  /// The rows of `GET /v1/photos` with the global `U` applied.
  List<DcfObject> list({
    DcfOrder order = DcfOrder.ascending,
    int after = DcfDatabase.defaultAfter,
    int limit = DcfDatabase.maxLimit,
  }) => database.list(
    order: order,
    after: after,
    limit: limit,
    upperBound: _upperBound,
  );

  /// Hands out the next file number on the medium in use
  /// ([DcfDatabase.allocate]). Null when the numbers are used up.
  int? allocateFileId() => active.database.allocate();

  /// The four characters before the file number of new files: `R001`,
  /// the letters `R0` of `PROPID_IMG_FILE_PREFIX`'s table default and
  /// sequence 01 \[design\].
  String get filePrefix => 'R001';

  /// Claims counted bytes before capture acceptance (`FUN_a0167d90`).
  /// Null when the medium is unavailable, protected or too full.
  StorageReservation? reserve(int bytes) {
    RangeError.checkNotNegative(bytes, 'bytes');
    if (!databaseReady || active.writeProtected || active.freeBytes < bytes) {
      return null;
    }
    final reservation = StorageReservation._(active, bytes);
    _reservations.add(reservation);
    active._reservedBytes += bytes;
    refreshRemaining();
    return reservation;
  }

  /// Adjusts a movie's claim to its immutable duration-derived cost.
  bool resizeReservation(StorageReservation reservation, int bytes) {
    RangeError.checkNotNegative(bytes, 'bytes');
    if (!_reservations.contains(reservation) ||
        !identical(active, reservation._medium) ||
        !databaseReady ||
        active.writeProtected ||
        bytes > active.freeBytes + reservation._bytes) {
      return false;
    }
    active._reservedBytes += bytes - reservation._bytes;
    reservation._bytes = bytes;
    refreshRemaining();
    return true;
  }

  /// Releases the uncommitted part of a capture; safe after removal/abort.
  void release(StorageReservation reservation) {
    if (!_reservations.remove(reservation)) return;
    reservation._medium._reservedBytes -= reservation._bytes;
    reservation._bytes = 0;
    refreshRemaining();
  }

  void _releaseReservations() {
    while (_reservations.isNotEmpty) {
      release(_reservations.first);
    }
  }

  /// Registers a written file of [kind] under [fileId]
  /// (`FUN_a029b894`): inserts or updates the row, moves `U` past it,
  /// counts [countedBytes] against the medium and refreshes the
  /// remaining frames.
  DcfObject register(
    int fileId,
    DcfFileKind kind,
    DcfByteSource source, {
    required DcfObject Function() create,
    required int countedBytes,
    StorageReservation? reservation,
  }) {
    final medium = active;
    RangeError.checkNotNegative(countedBytes, 'countedBytes');
    if (!databaseReady ||
        medium.writeProtected ||
        (reservation == null
            ? countedBytes > medium.freeBytes
            : !_reservations.contains(reservation) ||
                  !identical(reservation._medium, medium) ||
                  countedBytes > reservation._bytes ||
                  medium.usedBytes + medium._reservedBytes >
                      medium.capacityBytes)) {
      throw const StorageWriteException();
    }
    final object = medium.database.register(fileId, kind, source, create);
    if (reservation != null) {
      reservation._bytes -= countedBytes;
      medium._reservedBytes -= countedBytes;
    }
    medium.usedBytes += countedBytes;
    _upperBound = (fileId & 0xffff) == 9999
        ? (fileId & 0xffff0000) + 0x10001
        : (fileId & 0xffff0000) | ((fileId + 1) & 0xffff);
    refreshRemaining();
    return object;
  }

  /// Rewrites `PROPID_REMAINING_FRAME` (after a write or a change of
  /// picture format).
  void refreshRemaining() {
    if (databaseReady) {
      _properties.set(Gr2Property.remainingFrame, remainingFrames);
    }
  }

  /// Forgets `U`, as a power cycle does.
  void resetUpperBound() => _upperBound = 0;

  /// Cancels a pending mount.
  void dispose() {
    _mountTimer?.cancel();
    _releaseReservations();
  }

  void _beginMount() {
    _mountTimer?.cancel();
    _properties.set(Gr2Property.dcfReady, 0);
    _mountTimer = Timer(_options.mountDuration, _finishMount);
  }

  /// End of the mount (`FUN_a0299b32`, then `FUN_a02979da` case 3):
  /// medium kind, then ready.
  void _finishMount() {
    active.database.scan();
    _properties
      ..set(Gr2Property.media, _card == null ? Media.internal : Media.card)
      ..set(Gr2Property.mediaValid, 1)
      ..set(Gr2Property.dcfReady, 1);
    refreshRemaining();
  }
}
