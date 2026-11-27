import 'dart:async';
import 'dart:typed_data';

import 'package:gr2_emulator/src/camera/camera.dart';
import 'package:gr2_emulator/src/camera/card.dart';
import 'package:gr2_emulator/src/card_content/card_content.dart';
import 'package:gr2_emulator/src/httpd/web_app.dart';
import 'package:gr2_emulator/src/media/media.dart' hide MemoryByteSource;
import 'package:gr2_emulator/src/wire/c_text.dart';
import 'package:gr2_emulator/src/wire/parameters.dart';
import 'package:gr2_emulator/src/wire/replies.dart';
import 'package:gr2_emulator/src/wire/routes.dart';
import 'package:gr2_emulator/src/wire/wire_options.dart';

/// Photo group result.
sealed class WebPhotoResult {
  const new();
}

/// An answer the handler gives itself: the 406 line, a list, or a
/// synchronous refusal.
final class WebPhotoAnswer extends WebPhotoResult {
  /// The handler's [answer].
  const new(this.answer);

  /// Answer for the raw daemon.
  final WebAnswer answer;
}

/// A counted image or info transfer whose load job is posted
/// (`FUN_a02b4cae`, `FUN_a02b4d6c`). The loader (`FUN_a02b7d78`) runs in
/// [load] once the handler has returned; the delivery it returns
/// (`FUN_a02b57ee`) comes later, and other web API work, another
/// connection's close among it, may precede it
/// (research/protocol/gr2-http-api.md §6.4).
final class WebPhotoLoad extends WebPhotoResult {
  new _(this._load);

  final WebAnswer Function() Function() _load;
  var _loaded = false;

  /// Runs the loader and returns the delivery of its result, which gives
  /// the answer, or [WebNoAnswer] when both transfer counters are zero by
  /// the time it runs. Throws a [StateError] on a second call.
  WebAnswer Function() load() {
    if (_loaded) throw StateError('load already run');
    _loaded = true;
    return _load();
  }
}

/// DCF selection, asynchronous-loader outcomes and connection-owned counters
/// (`FUN_a02b4cae`, `FUN_a02b4d6c`, `FUN_a02b4e0a`, `FUN_a02b57ee`,
/// `FUN_a02b5790`).
final class WebPhotos {
  /// Reads `/info` from each file through the card's parsers and fallbacks.
  new(this.camera, {this.wire = const WireOptions()});

  /// Active card and database owner.
  final Gr2Camera camera;

  /// Metadata text uncertainties.
  final WireOptions wire;

  int? _list;
  var _images = 0;
  var _info = 0;

  /// The six loader slots (`FUN_a02bdd96`, `FUN_a02bdc6e`), keyed by the
  /// request's host info record, not by its connection: a transfer takes
  /// the first free one, or none while all six are taken, and the sent
  /// callback and the release act on the first one from position 0 whose
  /// key matches (`FUN_a02bd964`, `FUN_a02bd998`). A slot left by a
  /// transfer closed at counters 0/0 stays taken until the service stops
  /// or starts (research/protocol/gr2-http-api.md §6.4).
  final _slots = List<_Slot?>.filled(6, null);

  /// Admitted transfers whose connection close is still to come
  /// (`FUN_a02bce44`).
  final _counted = <int>{};

  /// List answer still holding the list buffer.
  int? get listConnection => _list;

  /// The image transfer counter. It is raised at admission and lowered
  /// when a load fails or the connection of an image transfer closes.
  int get images => _images;

  /// The info transfer counter. Besides info transfers, it is lowered when
  /// a transfer whose load failed closes while either counter is non-zero,
  /// so it can drop below zero (research/protocol/gr2-http-api.md §6.4).
  int get info => _info;

  /// Handles wire groups 1 (image), 2 (info), and 3 (list).
  ///
  /// \[design\] Routes GR Photo does not call answer the 404 page:
  /// `/v1/dirs`, `/v1/photos/{dir}` and the index and `current` pictures
  /// and their `/info` (research/protocol/gr2-http-api.md §4).
  WebPhotoResult handle(
    WebRequest request,
    WireRoute route,
    WireParameters parameters,
  ) {
    if (_uncalled.contains(route.path)) {
      return const WebPhotoAnswer(WebStatusPage(WebPage.notFound));
    }
    if (!camera.storages.databaseReady || (route.group == 3 && _list != null)) {
      return WebPhotoAnswer(WebJson(fixedReply(406)));
    }
    if (route.group == 3) {
      _list = request.connection;
      final order = parameters.integer('order') == 0
          ? DcfOrder.ascending
          : DcfOrder.descending;
      final rows = camera.storages.list(
        order: order,
        after: parameters.integer('after'),
        limit: parameters.integer('limit'),
      );
      return WebPhotoAnswer(
        WebJson(
          photosReply(
            rows.map(
              (row) => WirePhotoRow(
                directory: row.dirNumber,
                suffix: row.dirSuffix,
                prefix: row.prefix,
                number: row.fileNumber,
                images: row.imgs,
              ),
            ),
          ),
        ),
      );
    }
    final image = route.group == 1;
    // A signed comparison of the counter (`FUN_a02b4cae`).
    if (image && _images > 5) {
      return const WebPhotoAnswer(WebStatusPage(WebPage.internalServerError));
    }
    // \[design\] Admission opens the file by name on the active medium;
    // the loader reads that source to the end. A file missing at
    // admission still fails in the loader, after counting. The firmware
    // keeps a drive from PROPID_MEDIA and opens the path again at every
    // load and piece (research/protocol/gr2-http-api.md §6.2).
    final medium = camera.storages.active;
    final selected = _select(route, parameters.pathFragment);
    if (selected == null) return _missing;
    final size = image ? parameters.integer('size') : 0;
    // \[design\] `size=_xs` answers the 404 page for every kind; the
    // firmware's resize is not modelled (research/protocol/gr2-http-api.md
    // §6.3). `thumb` on a DNG or movie fails in the loader.
    if (size == 3) return _missing;
    final source = _open(medium, selected.name, selected.kind);
    final transfer = _Slot(request.connection, image: image);
    final free = _slots.indexOf(null);
    if (free >= 0) _slots[free] = transfer;
    final connection = transfer.connection;
    if (image) {
      _images++;
    } else {
      _info++;
    }
    _counted.add(connection);
    return WebPhotoLoad._(() {
      final loaded = _load(
        transfer,
        medium,
        source,
        selected,
        image: image,
        size: size,
      );
      return () => _deliver(connection, loaded);
    });
  }

  /// The file [name] of [kind] on [medium], the active medium, or null
  /// when it is not there (the loader's -2).
  DcfByteSource? _open(StorageMedium medium, _Name name, DcfFileKind kind) {
    final object = medium.database.byName(
      dirNumber: name.dirNumber,
      dirSuffix: name.dirSuffix,
      prefix: name.prefix,
      fileNumber: name.fileNumber,
      kind: kind,
    );
    final source = object?.files[kind];
    if (source == null || !cardFileExists(source)) return null;
    return source;
  }

  bool _mounted(StorageMedium medium) =>
      identical(medium, camera.storages.card) ||
      identical(medium, camera.storages.internal);

  /// The loader (`FUN_a02b7d78`) on the [source] bound at admission: null,
  /// a medium that has left the camera or a file gone from disk is -2.
  _Loaded _load(
    _Slot transfer,
    StorageMedium medium,
    DcfByteSource? source,
    _Selected selected, {
    required bool image,
    required int size,
  }) {
    final (name: _, :kind, :dir, :file) = selected;
    if (source == null || !_mounted(medium) || !cardFileExists(source)) {
      return const _Failed(LoaderOutcome.notFoundPage);
    }
    try {
      final asset = cardAsset(source, kind);
      if (!image) return _metadata(dir, file, kind, asset);
      final part = MediaPart.values[size];
      final result = asset.part(part);
      if (result.failureOrNull != null) return _Failed(result.outcome);
      final data = result.valueOrNull!;
      // The loader obtains the first chunk before publishing the answer.
      // Checking that read here keeps a failed initial read headerless; an
      // empty file reads 0 bytes, which `FUN_a02b83a2` reports as -1.
      final initial = data.read(0, data.length < 163840 ? data.length : 163840);
      if (initial.isEmpty) {
        return const _Failed(LoaderOutcome.connectionClosed);
      }
      return _Sent(
        WebMedia(
          type: size != 0
              ? WebMediaType.jpeg
              : switch (kind) {
                  DcfFileKind.jpeg => WebMediaType.jpeg,
                  DcfFileKind.dng => WebMediaType.dng,
                  DcfFileKind.movie => WebMediaType.quickTime,
                },
          length: data.length,
          first: initial,
          read: (offset, count) {
            // \[design\] A removed card ends the transfer at its next
            // piece with the 404 page after what was sent.
            return _piece(transfer, () {
              if (!_mounted(medium)) throw const WebMediaGone();
              return data.read(offset, count);
            });
          },
          // A later piece whose load fails is delivered by `FUN_a02b57ee`
          // too: job case 0x50 sets its count to -1, so the transfer is
          // released before the connection closes. An image transfer not
          // yet released keeps the image counter above zero, so the
          // both-zero test cannot hold here.
          onReadFailed: () => _release(transfer.connection),
        ),
      );
    } on ByteSourceException {
      // An open or read failure of a present file: the loader returns -1.
      return const _Failed(LoaderOutcome.connectionClosed);
    }
  }

  /// The selected picture, or null for a synchronous refusal: the name
  /// the loader opens. A named picture keeps the requested name
  /// (`FUN_a02bda30` copies it; `FUN_a02b7d78` tests the path). A
  /// `latest` picture is the name of the database row read at admission
  /// (`FUN_a02be048`, and `FUN_a02bdd58` for `/info`).
  ///
  /// `dir` and `file` are what `/info` reports. By name they keep the
  /// request's folder suffix and file prefix as written, with the kind's
  /// upper-case extension: `FUN_a02bda30` copies them into the image
  /// record and `FUN_a02bd418` formats the answer from it
  /// (research/protocol/gr2-http-api.md §6.5). Otherwise they are the
  /// selected row's.
  _Selected? _select(WireRoute route, String fragment) {
    final database = camera.storages.database;
    if (route.path.contains('{file}')) {
      final kind = switch (fragment.substring(18).toLowerCase()) {
        'jpg' => DcfFileKind.jpeg,
        'dng' => DcfFileKind.dng,
        'mov' => DcfFileKind.movie,
        _ => null,
      };
      if (kind == null) return null;
      final dirNumber = int.parse(fragment.substring(0, 3));
      final dirSuffix = fragment.substring(3, 8);
      final prefix = fragment.substring(9, 13);
      final fileNumber = int.parse(fragment.substring(13, 17));
      return (
        name: (
          dirNumber: dirNumber,
          dirSuffix: dirSuffix,
          prefix: prefix,
          fileNumber: fileNumber,
        ),
        kind: kind,
        dir: '${dirNumber.toString().padLeft(3, '0')}$dirSuffix',
        file:
            '$prefix${fileNumber.toString().padLeft(4, '0')}.'
            '${kind.extension}',
      );
    }
    final object = database.latest;
    if (object == null) return null;
    final kind = object.primaryKind;
    return (
      name: (
        dirNumber: object.dirNumber,
        dirSuffix: object.dirSuffix,
        prefix: object.prefix,
        fileNumber: object.fileNumber,
      ),
      kind: kind,
      dir: object.dirName,
      file: object.fileName(kind),
    );
  }

  _Loaded _metadata(
    String dir,
    String file,
    DcfFileKind kind,
    MediaAsset asset,
  ) {
    final result = asset.metadata;
    if (result.failureOrNull != null) return _Failed(result.outcome);
    final metadata = result.valueOrNull;
    return _Sent(
      WebJson(
        infoReply(
          WirePhotoInfo(
            directory: dir,
            file: file,
            movie: kind == DcfFileKind.movie,
            av: metadata == null
                ? ''
                : cFormatFixed(metadata.fNumberTenths / 10, fractionDigits: 1),
            sv: metadata?.iso.toString() ?? '',
            shutterNumber: metadata?.tv ?? 0,
            xv: metadata == null
                ? ''
                : cFormatFixed(metadata.biasTenths / 10, fractionDigits: 1),
            orientation: metadata?.exifOrientation ?? 1,
            aspectRatio: metadata?.aspectRatio ?? '',
            cameraModel: metadata?.model ?? '',
            latlng: metadata != null && metadata.hasPosition
                ? '${cFormatFixed(metadata.latitude)},'
                      '${cFormatFixed(metadata.longitude)}'
                : '',
            datetime: metadata == null
                ? ''
                : cDateTimeText(
                    metadata.year,
                    metadata.month,
                    metadata.day,
                    metadata.hour,
                    metadata.minute,
                    metadata.second,
                  ),
          ),
          options: wire,
        ),
      ),
    );
  }

  /// A piece after the first. `FUN_a02bd964` posts the load of the first
  /// slot whose key is the transfer's record: the initial load is posted
  /// before the slot is taken (`FUN_a02bdd96`), so a transfer admitted
  /// without one sends its first piece and then nothing (oracle run of
  /// both callbacks; research/protocol/gr2-http-api.md §6.4). When the
  /// first matching slot is a stale one an earlier request on the same
  /// record left, the firmware posts that transfer's load instead and
  /// publishes its result to this record \[inferred\] for what then goes
  /// out; here the transfer sends nothing after its first piece either
  /// \[design\]. Otherwise [load] reads the piece.
  FutureOr<Uint8List> _piece(_Slot transfer, Uint8List Function() load) {
    final first = _slots.firstWhere(
      (slot) => slot?.connection == transfer.connection,
      orElse: () => null,
    );
    if (first == null || !identical(first, transfer)) {
      return Completer<Uint8List>().future;
    }
    return load();
  }

  static const _missing = WebPhotoAnswer(WebStatusPage(WebPage.notFound));

  static const _uncalled = {
    '/v1/dirs',
    '/v1/photos/{dir}',
    '/v1/photos/{idx}',
    '/v1/photos/current',
    '/v1/photos/{idx}/info',
    '/v1/photos/current/info',
  };

  /// Delivers a loader result (`FUN_a02b57ee`). While both counters are
  /// zero nothing happens: no answer, and the slot stays taken. Otherwise
  /// loaded data is sent; a failure first releases the transfer, then a
  /// loaded-byte count of 0 gives the 404 page and -1 closes the
  /// connection. Job case 0x50 (`FUN_a02979da`) sets that count from the
  /// loader result before the delivery: 0 for -2, -1 for every other
  /// failure, and the loaded count for success, which is 0 only for an
  /// empty `RTHU` view (research/protocol/gr2-http-api.md §6.4).
  WebAnswer _deliver(int connection, _Loaded loaded) {
    if (_images == 0 && _info == 0) return const WebNoAnswer();
    switch (loaded) {
      case _Sent(:final answer):
        return answer;
      case _Failed(:final outcome):
        _release(connection);
        return outcome == LoaderOutcome.connectionClosed
            ? const WebHangUp()
            : const WebStatusPage(WebPage.notFound);
    }
  }

  /// Frees the first loader slot whose key is [connection]'s record
  /// (`FUN_a02bd998`), which may be a stale slot an earlier request on the
  /// same record left, and lowers the image counter when that slot held
  /// an image transfer, else the info counter: an info slot, a freed slot
  /// and a missing one alike.
  void _release(int connection) {
    final index = _slots.indexWhere((slot) => slot?.connection == connection);
    final slot = index < 0 ? null : _slots[index];
    if (slot != null) _slots[index] = null;
    if (slot != null && slot.image) {
      _images--;
    } else {
      _info--;
    }
  }

  /// A release `FUN_a02b5790` posted for [connection] found no live view,
  /// list or changes handle. It then releases a transfer while either
  /// counter is non-zero, even when its failed load released it already:
  /// `FUN_a02bd998` finds no slot and the info counter drops again
  /// (research/protocol/gr2-http-api.md §6.4). That happens for an
  /// admitted transfer and, with [released], for a live view or changes
  /// record a newer one replaced, whose release asked for it before the
  /// handle moved on (`FUN_a02b5152`, `FUN_a02b4ef8`). Other numbers asked
  /// for no release and are ignored.
  void connectionClosed(int connection, {bool released = false}) {
    if (_list == connection) {
      _list = null;
      return;
    }
    if (!_counted.remove(connection) && !released) return;
    if (_images != 0 || _info != 0) _release(connection);
  }

  /// Stops or starts the service (`FUN_a02b563e` → `FUN_a02bd9f8`,
  /// `FUN_a02b55f0`): the list handle, the counters and
  /// all six loader slots are freed. The firmware's start keeps the slots;
  /// the emulator frees them there too \[design\]
  /// (research/protocol/gr2-http-api.md §2.1, §6.4).
  void reset() {
    _list = null;
    _images = 0;
    _info = 0;
    _counted.clear();
    _slots.fillRange(0, _slots.length, null);
  }
}

/// One admitted transfer, the entry it puts in a loader slot: the key
/// [connection] (the request's host info record) and whether it is an
/// image transfer (`+0x250`, which `FUN_a02bd998` returns).
final class _Slot {
  new(this.connection, {required this.image});
  final int connection;
  final bool image;
}

typedef _Name = ({
  int dirNumber,
  String dirSuffix,
  String prefix,
  int fileNumber,
});

typedef _Selected = ({_Name name, DcfFileKind kind, String dir, String file});

/// What the loader produced, before `FUN_a02b57ee` delivers it.
sealed class _Loaded {
  const new();
}

final class _Sent extends _Loaded {
  const new(this.answer);
  final WebAnswer answer;
}

final class _Failed extends _Loaded {
  const new(this.outcome);
  final LoaderOutcome outcome;
}
