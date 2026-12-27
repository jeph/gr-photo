import 'package:flutter/foundation.dart';
import 'package:gr_camera/gr_camera.dart';

enum ShotFormat { jpeg, raw, rawJpeg, video }

/// What the grid shows as one item: a JPEG, a DNG, a JPEG+DNG pair with the
/// same base name in the same folder and storage, or a movie.
@immutable
final class Shot {
  const new({this.jpeg, this.raw, this.movie})
    : assert(
        (movie == null) != (jpeg == null && raw == null),
        'a shot is a movie or a still',
      );

  final CameraFile? jpeg;
  final CameraFile? raw;
  final CameraFile? movie;

  /// The file shown for the shot: the JPEG of a pair.
  CameraFile get primary => movie ?? jpeg ?? raw!;

  /// The file's name as the camera lists it, or for a pair
  /// `R0001234.JPG + DNG`.
  String get name =>
      isPair ? '${jpeg!.name} + ${raw!.extension}' : primary.name;

  String? get storage => primary.storage;
  String get dir => primary.dir;
  String get base => primary.base;

  List<CameraFile> get files => [?jpeg, ?raw, ?movie];

  ShotFormat get format => movie != null
      ? ShotFormat.video
      : jpeg != null && raw != null
      ? ShotFormat.rawJpeg
      : raw != null
      ? ShotFormat.raw
      : ShotFormat.jpeg;

  bool get isPair => format == ShotFormat.rawJpeg;
  bool get isVideo => movie != null;
  bool get hasJpeg => jpeg != null;
  bool get hasRaw => raw != null;

  /// The image a grid cell shows. One size only, so a cell never swaps
  /// pictures; a photo's `thumb` is smaller than a phone's cell.
  GrImageSize get gridSize => isVideo ? GrImageSize.thumb : GrImageSize.view;

  /// Identifies the shot within one camera. Movies get their own key so a
  /// movie never merges with a still of the same base name.
  String get key =>
      '${storage ?? ''}|$dir/$base${movie != null ? '.${movie!.extension}' : ''}';

  List<CameraFile> filesOf(FileKind kind) => switch (kind) {
    FileKind.jpeg => [?jpeg],
    FileKind.raw => [?raw],
    FileKind.movie => [?movie],
  };

  @override
  bool operator ==(Object other) =>
      other is Shot &&
      other.jpeg == jpeg &&
      other.raw == raw &&
      other.movie == movie;

  @override
  int get hashCode => Object.hash(jpeg, raw, movie);

  @override
  String toString() => 'Shot($key ${format.name})';
}

enum FileKind { jpeg, raw, movie }

/// The kind of a file with [extension]; null for files the app cannot
/// show.
FileKind? fileKind(String extension) => switch (extension) {
  'JPG' || 'JPEG' => FileKind.jpeg,
  'DNG' => FileKind.raw,
  'MOV' || 'MP4' => FileKind.movie,
  _ => null,
};

/// Groups camera files into shots, newest first, leaving out those the app
/// cannot show. The listing carries no dates, so order follows the camera's
/// numbering, with both storages merged by it.
List<Shot> groupShots(Iterable<CameraFile> files) {
  final stills = <String, ({CameraFile? jpeg, CameraFile? raw})>{};
  final shots = <Shot>[];
  for (final f in files) {
    switch (fileKind(f.extension)) {
      case null:
        break;
      case FileKind.movie:
        shots.add(Shot(movie: f));
      case FileKind.jpeg:
        final key = '${f.storage ?? ''}|${f.dir}/${f.base}';
        final e = stills[key];
        stills[key] = (jpeg: e?.jpeg ?? f, raw: e?.raw);
      case FileKind.raw:
        final key = '${f.storage ?? ''}|${f.dir}/${f.base}';
        final e = stills[key];
        stills[key] = (jpeg: e?.jpeg, raw: e?.raw ?? f);
    }
  }
  for (final s in stills.values) {
    shots.add(Shot(jpeg: s.jpeg, raw: s.raw));
  }
  return shots..sort(compareShots);
}

/// Newest first by folder, then file number, then storage.
int compareShots(Shot a, Shot b) {
  final byDir = _compareNatural(b.dir, a.dir);
  if (byDir != 0) return byDir;
  final byBase = _compareNatural(b.base, a.base);
  if (byBase != 0) return byBase;
  final byStorage = (a.storage ?? '').compareTo(b.storage ?? '');
  if (byStorage != 0) return byStorage;
  return a.primary.name.compareTo(b.primary.name);
}

/// The place of each of [shots] by its key.
Map<String, int> placesByKey(List<Shot> shots) => {
  for (final (i, s) in shots.indexed) s.key: i,
};

/// Where the shot at [index] of [before] is by [places], those of the shots
/// there are now. A shot that left gives way to the next one that stayed, or
/// else to the last one before it; null when none stayed.
int? nearestPlace(List<Shot> before, int index, Map<String, int> places) {
  for (var i = index; i < before.length; i++) {
    if (places[before[i].key] case final place?) return place;
  }
  for (var i = index - 1; i >= 0; i--) {
    if (places[before[i].key] case final place?) return place;
  }
  return null;
}

final _digits = RegExp(r'\d+');

/// Compares the first number in each name (`100RICOH`, `R0001234`), then the
/// whole text, so numbering that outgrows its width still sorts.
int _compareNatural(String a, String b) {
  final na = _digits.firstMatch(a)?.group(0);
  final nb = _digits.firstMatch(b)?.group(0);
  if (na != null && nb != null) {
    final c = BigInt.parse(na).compareTo(BigInt.parse(nb));
    if (c != 0) return c;
  }
  return a.compareTo(b);
}
