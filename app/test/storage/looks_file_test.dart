import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/src/looks/domain/saved_look.dart';

import 'saved_files.dart';

// Image Controls as a camera's slot holds them, in Base64.
const _positiveFilm =
    'AQAGDAABAQAC/wMABAAFAAYAEwAUABUBFgEXAgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=';
const _hiContrast =
    'AQAFEgIAAwAEAAUABgAHAAwADQAOAA8AEAARABIAE/4UABUBFgIXAgAAAAAAAAAAAAAAAAAAAAA=';
const _soft =
    'AQANDAD/AQECAQMABAAFAAYAEwAUABUAFgAXAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=';

/// Saved from a photo and edited since, with every field a look can have.
const Map<String, Object?> _fromPhoto = {
  'id': 'gsv1x7k2p0',
  'name': 'Tokyo Night',
  'data': _positiveFilm,
  // The phone's own time, with no zone.
  'created': '2026-11-10T21:15:30.123456',
  'source': 'R0000001.JPG',
  'photoData': _soft,
  'photoOrientation': 6,
};

/// Saved from a photo before GR Photo kept the photo's own look.
const Map<String, Object?> _older = {
  'id': 'gsuz3m9a40',
  'name': 'Daido',
  'data': _hiContrast,
  'created': '2026-11-09T08:00:00.000',
  'source': 'C1',
};

void main() {
  late SavedFiles files;

  setUp(() async => files = await SavedFiles.create());

  Future<Object?> saved() => files.readJson('data/looks.json');

  List<String> photos() => [
    for (final entry in Directory('${files.data.path}/looks').listSync())
      entry.uri.pathSegments.last,
  ]..sort();

  test('looks.json loads each look with its photo, skips the ones it cannot '
      'read, and is written back as it was; deleting a look deletes its '
      'photo', () async {
    await files.writeJson('data/looks.json', {
      'looks': [
        _fromPhoto,
        // Not Base64, no name, not a look.
        {..._older, 'id': 'broken', 'data': '%%%'},
        {'id': 'nameless', 'data': _soft, 'created': '2026-11-09T08:00:00.000'},
        null,
        _older,
      ],
    });
    await files.writeText('data/looks/gsv1x7k2p0.jpg', 'photo of Tokyo');
    await files.writeText('data/looks/gsuz3m9a40.jpg', 'photo of Daido');

    final app = await files.start();
    final looks = app.models.looks;
    final [tokyo, daido] = looks.looks;
    expect(tokyo.id, 'gsv1x7k2p0');
    expect(tokyo.name, 'Tokyo Night');
    expect(tokyo.data, base64Decode(_positiveFilm));
    expect(tokyo.look, isA<Look>());
    expect(tokyo.created, DateTime(2026, 11, 10, 21, 15, 30, 123, 456));
    expect(tokyo.source, 'R0000001.JPG');
    expect(tokyo.photoData, base64Decode(_soft));
    expect(tokyo.photoLook, isA<Look>());
    expect(tokyo.photoOrientation, 6);
    expect(File(looks.photoOf(tokyo)!).readAsStringSync(), 'photo of Tokyo');

    expect(daido.id, 'gsuz3m9a40');
    expect(daido.name, 'Daido');
    expect(daido.data, base64Decode(_hiContrast));
    expect(daido.created, DateTime(2026, 11, 9, 8));
    expect(daido.source, 'C1');
    expect(daido.photoData, isNull);
    expect(daido.photoOrientation, isNull);
    expect(File(looks.photoOf(daido)!).readAsStringSync(), 'photo of Daido');

    await looks.update(daido.copyWith(name: 'Moriyama'));
    expect(await saved(), {
      'looks': [
        _fromPhoto,
        {..._older, 'name': 'Moriyama'},
      ],
    });

    await looks.delete(tokyo);
    expect(await saved(), {
      'looks': [
        {..._older, 'name': 'Moriyama'},
      ],
    });
    expect(photos(), ['gsuz3m9a40.jpg']);
  });

  test('a look is written with what is known of it, the newest first, and '
      'its photo beside the file under its id', () async {
    final app = await files.start();
    final looks = app.models.looks;
    final made = await looks.add(
      name: 'Made here',
      data: base64Decode(_hiContrast),
    );
    expect(Directory('${files.data.path}/looks').existsSync(), isFalse);
    final fromPhoto = await looks.add(
      name: 'Tokyo Night',
      data: base64Decode(_positiveFilm),
      source: 'R0000001.JPG',
      photo: Uint8List.fromList([1, 2, 3]),
      photoOrientation: 8,
    );

    // The time a look was made, in base 36, is its id.
    String created(SavedLook look) {
      final time = DateTime.fromMicrosecondsSinceEpoch(
        int.parse(look.id, radix: 36),
      );
      expect(look.created, time);
      final text = time.toIso8601String();
      expect(text, isNot(endsWith('Z')));
      return text;
    }

    expect(await saved(), {
      'looks': [
        {
          'id': fromPhoto.id,
          'name': 'Tokyo Night',
          'data': _positiveFilm,
          'created': created(fromPhoto),
          'source': 'R0000001.JPG',
          'photoData': _positiveFilm,
          'photoOrientation': 8,
        },
        {
          'id': made.id,
          'name': 'Made here',
          'data': _hiContrast,
          'created': created(made),
        },
      ],
    });
    expect(photos(), ['${fromPhoto.id}.jpg']);
    expect(files.file('data/looks/${fromPhoto.id}.jpg').readAsBytesSync(), [
      1,
      2,
      3,
    ]);
  });
}
