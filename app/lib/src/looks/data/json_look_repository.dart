import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:grphoto/src/looks/domain/look_repository.dart';
import 'package:grphoto/src/looks/domain/look_save_exception.dart';
import 'package:grphoto/src/looks/domain/saved_look.dart';
import 'package:grphoto/src/shared/storage/json_file.dart';

/// Keeps the looks as `looks.json` in the app data directory, with each
/// look's photo as `looks/<id>.jpg` beside it.
final class JsonLookRepository implements LookRepository {
  new(Directory dataDir)
    : _file = JsonFile(File('${dataDir.path}/looks.json')),
      _photos = Directory('${dataDir.path}/looks');

  final JsonFile _file;
  final Directory _photos;

  @override
  Future<List<SavedLook>> load() async {
    final looks = <SavedLook>[];
    final json = await _file.read();
    final list = json?['looks'];
    if (list is List<Object?>) {
      for (final item in list) {
        if (item is! Map<String, Object?>) continue;
        try {
          looks.add(_lookFromJson(item));
        } on Object {
          // A look this version cannot read is left out rather than
          // failing the whole library.
        }
      }
    }
    return looks;
  }

  @override
  Future<void> save(List<SavedLook> looks) => _storing(
    () => _file.write({
      'looks': [for (final l in looks) _lookToJson(l)],
    }),
  );

  @override
  String? photoPath(String id) {
    final file = _photo(id);
    return file.existsSync() ? file.path : null;
  }

  @override
  Future<void> savePhoto(String id, Uint8List photo) => _storing(() async {
    await _photos.create(recursive: true);
    await _photo(id).writeAsBytes(photo);
  });

  @override
  Future<void> deletePhoto(String id) => _storing(() async {
    final file = _photo(id);
    if (file.existsSync()) await file.delete();
  });

  File _photo(String id) => File('${_photos.path}/$id.jpg');

  static Future<void> _storing(Future<void> Function() change) async {
    try {
      await change();
    } on FileSystemException catch (e, stackTrace) {
      Error.throwWithStackTrace(LookSaveException(e), stackTrace);
    }
  }
}

SavedLook _lookFromJson(Map<String, Object?> json) => SavedLook(
  id: json['id']! as String,
  name: json['name']! as String,
  data: base64Decode(json['data']! as String),
  created: DateTime.parse(json['created']! as String),
  source: json['source'] as String?,
  photoData: switch (json['photoData']) {
    final String data => base64Decode(data),
    _ => null,
  },
  photoOrientation: (json['photoOrientation'] as num?)?.toInt(),
);

Map<String, Object?> _lookToJson(SavedLook look) => {
  'id': look.id,
  'name': look.name,
  'data': base64Encode(look.data),
  'created': look.created.toIso8601String(),
  'source': ?look.source,
  'photoData': ?switch (look.photoData) {
    final data? => base64Encode(data),
    null => null,
  },
  'photoOrientation': ?look.photoOrientation,
};
