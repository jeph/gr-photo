import 'package:flutter/foundation.dart';
import 'package:grphoto/src/looks/domain/look_repository.dart';
import 'package:grphoto/src/looks/domain/look_save_exception.dart';
import 'package:grphoto/src/looks/domain/saved_look.dart';

/// What a look shares with the saved look that keeps it from being saved.
enum LookConflictKind {
  /// The name and the settings: the look is already saved.
  nameAndSettings,

  /// The settings, under another name.
  settings,

  /// The name, with other settings.
  name,
}

/// A look was not saved because the library already has [other], which
/// shares its name, its settings ([SavedLook.settings]) or both: no two
/// saved looks may share either.
final class LookConflict implements Exception {
  const new(this.kind, this.other);

  final LookConflictKind kind;

  /// The saved look in the way.
  final SavedLook other;

  @override
  String toString() => 'LookConflict(${kind.name}, ${other.name})';
}

/// The user's looks, newest first, kept in a [LookRepository].
final class LooksStore extends ChangeNotifier {
  new _(this._repository, this._looks);

  static Future<LooksStore> load(LookRepository repository) async =>
      LooksStore._(repository, [...await repository.load()]);

  final LookRepository _repository;
  final List<SavedLook> _looks;
  Future<void> _queue = Future.value();

  List<SavedLook> get looks => List.unmodifiable(_looks);

  SavedLook? byId(String id) {
    for (final l in _looks) {
      if (l.id == id) return l;
    }
    return null;
  }

  /// The path of the photo kept for [look], if it has one.
  String? photoOf(SavedLook look) => _repository.photoPath(look.id);

  /// Adds a look named [name] holding [data], from [source] (see
  /// [SavedLook.source]), with [photo] (a JPEG) of the camera photo it was
  /// saved from, which [data] is therefore the look of
  /// ([SavedLook.photoData]) and which [photoOrientation] shows upright
  /// ([SavedLook.photoOrientation]). Throws [LookConflict], storing
  /// nothing, when a saved look has its name or its settings. Completes
  /// once the look is on disk; when it cannot be written, the look is
  /// taken out again and the [LookSaveException] is rethrown, so saving
  /// again stores it once.
  Future<SavedLook> add({
    required String name,
    required Uint8List data,
    String? source,
    Uint8List? photo,
    int? photoOrientation,
  }) => _serial(() async {
    final now = DateTime.now();
    final look = SavedLook(
      id: now.microsecondsSinceEpoch.toRadixString(36),
      name: name,
      data: data,
      created: now,
      source: source,
      photoData: photo == null ? null : data,
      photoOrientation: photo == null ? null : photoOrientation,
    );
    final conflict = _conflictOf(look);
    if (conflict != null) throw conflict;
    try {
      if (photo != null) await _repository.savePhoto(look.id, photo);
      _looks.insert(0, look);
      await _write();
    } on LookSaveException {
      if (_looks.remove(look)) notifyListeners();
      await _repository.deletePhoto(look.id);
      rethrow;
    }
    return look;
  });

  /// Replaces the look with [look]'s id. Throws [LookConflict], changing
  /// nothing, when another saved look has its name or its settings.
  /// Completes once it is on disk; when it cannot be written, the earlier
  /// version comes back and the [LookSaveException] is rethrown.
  Future<void> update(SavedLook look) => _serial(() async {
    final i = _looks.indexWhere((l) => l.id == look.id);
    if (i < 0) return;
    final conflict = _conflictOf(look);
    if (conflict != null) throw conflict;
    final before = _looks[i];
    _looks[i] = look;
    try {
      await _write();
    } on LookSaveException {
      _looks[i] = before;
      notifyListeners();
      rethrow;
    }
  });

  /// The saved look, other than [look] itself, that keeps [look] from being
  /// saved. One with both its name and its settings comes first: the look
  /// already exists. Then one with its settings, which no other name gets
  /// around, then one with its name.
  LookConflict? _conflictOf(SavedLook look) {
    final settings = look.settings;
    SavedLook? sameSettings;
    SavedLook? sameName;
    for (final other in _looks) {
      if (other.id == look.id) continue;
      final hasName = other.name == look.name;
      final hasSettings = settings != null && other.settings == settings;
      if (hasName && hasSettings) {
        return LookConflict(LookConflictKind.nameAndSettings, other);
      }
      if (hasSettings) sameSettings ??= other;
      if (hasName) sameName ??= other;
    }
    if (sameSettings != null) {
      return LookConflict(LookConflictKind.settings, sameSettings);
    }
    if (sameName != null) return LookConflict(LookConflictKind.name, sameName);
    return null;
  }

  /// Removes [look]. Completes once the removal is on disk; when it cannot
  /// be written, the look comes back and the [LookSaveException] is
  /// rethrown. Its photo is deleted only after a successful write.
  Future<void> delete(SavedLook look) => _serial(() async {
    final i = _looks.indexWhere((l) => l.id == look.id);
    if (i < 0) return;
    final removed = _looks.removeAt(i);
    try {
      await _write();
    } on LookSaveException {
      _looks.insert(i, removed);
      notifyListeners();
      rethrow;
    }
    await _repository.deletePhoto(look.id);
  });

  /// Runs [change] once every earlier change has finished, so a change, its
  /// write and its undo never interleave with another's: an undo then
  /// always restores what is on disk. The returned future fails when
  /// [change] does; the queue carries on.
  Future<T> _serial<T>(Future<T> Function() change) {
    final done = _queue.then((_) => change());
    _queue = done.then<void>((_) {}, onError: (Object _) {});
    return done;
  }

  Future<void> _write() {
    notifyListeners();
    return _repository.save(looks);
  }

  /// Completes when every change so far has finished, whether or not it
  /// reached disk.
  Future<void> flush() => _queue;
}
