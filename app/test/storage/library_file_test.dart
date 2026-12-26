import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:gr_fake_camera/gr_fake_camera.dart';
import 'package:grphoto/src/connection/domain/connection_controller.dart';
import 'package:grphoto/src/library/domain/library_model.dart';

import 'saved_files.dart';

Map<String, Object?> _camera(String serial, String deviceId) => {
  'paired': {
    'deviceId': deviceId,
    'serialNumber': serial,
    'modelName': 'RICOH GR IV',
  },
  'name': 'Street',
  'pairedAt': '2026-11-07T09:41:00.000Z',
  'wifiApproved': true,
};

void main() {
  late SavedFiles files;

  setUp(() async {
    files = await SavedFiles.create();
    await files.writeJson('data/cameras.json', {
      'cameras': [
        _camera('1234567', '00:00:5E:00:53:A9'),
        _camera('1234568', '00:00:5E:00:53:02'),
      ],
    });
  });

  test("the grid shows the current camera's library.json before the camera "
      'is there', () async {
    await files.writeJson('cache/1234567/library.json', {
      'version': 2,
      'listedAt': '2026-11-06T20:00:00.000',
      'files': [
        {'s': 'sd1', 'd': '100RICOH', 'f': 'R0000001.JPG'},
        {'s': 'sd1', 'd': '100RICOH', 'f': 'R0000001.DNG'},
        {'s': 'in', 'd': '100RICOH', 'f': 'R0000002.MOV'},
        {'s': null, 'd': '100RICOH', 'f': 'R0000003.JPG'},
        // No file name.
        {'s': 'sd1', 'd': '100RICOH'},
      ],
      'info': {
        'sd1|100RICOH/R0000001.JPG': {
          't': '2026-11-04T09:30:00.000',
          'z': 12345678,
          'o': 6,
          'g': [12.25, -34.5],
        },
        'in|100RICOH/R0000002.MOV': {
          't': '2026-11-05T18:02:07.000',
          'z': 98765432,
          'v': 14,
          'o': 1,
        },
        '|100RICOH/R0000003.JPG': {'t': '2026-11-05T18:30:00.000'},
      },
    });
    await files.writeJson('cache/1234568/library.json', {
      'version': 2,
      'listedAt': null,
      'files': [
        {'s': 'sd1', 'd': '100RICOH', 'f': 'R0000009.JPG'},
      ],
      'info': <String, Object?>{},
    });

    final app = await files.start();
    final library = app.models.library;
    expect(library.model.connected, isFalse);
    expect(library.model.serial, '1234567');
    expect(library.model.listedAt, DateTime(2026, 11, 6, 20));

    final shown = library.grid.filtered(LibraryFilter.all)!.shots;
    expect(shown.map((s) => s.name), [
      'R0000003.JPG',
      'R0000002.MOV',
      'R0000001.JPG + DNG',
    ]);
    expect(
      [
        for (final line in library.grid.lines(shown, 3).lines)
          switch (line) {
            GridDayLine(:final section) => section.day,
            GridShotsLine(:final shots) => shots.length,
          },
      ],
      [DateTime(2026, 11, 5), 2, DateTime(2026, 11, 4), 1],
    );
    final [_, movie, pair] = shown;
    expect(
      library.model.info(pair.primary),
      FileInfo(
        taken: DateTime(2026, 11, 4, 9, 30),
        size: 12345678,
        orientation: 6,
        location: const GrPhotoLocation(12.25, -34.5),
      ),
    );
    expect(library.model.info(movie.primary)?.duration?.inSeconds, 14);

    // The other camera has a file of its own.
    await app.models.cameras.select('1234568');
    await library.model.switched;
    expect(library.model.shots!.single.name, 'R0000009.JPG');
    expect(library.model.listedAt, isNull);
  });

  test("library.json is written with the camera's files and what it said of "
      'them', () async {
    final app = await files.start(
      camera: FakeCameraConfig(
        bonded: true,
        connectDelay: Duration.zero,
        bleLatency: Duration.zero,
        wlanOnDelay: Duration.zero,
        joinDelay: Duration.zero,
        httpLatency: Duration.zero,
        photos: [
          FakePhoto(
            '100RICOH',
            'R0000001.JPG',
            DateTime(2026, 11, 4, 9, 30),
            orientation: 6,
            location: const FakePhotoLocation(12.25, -34.5),
          ),
          FakePhoto(
            '100RICOH',
            'R0000002.MOV',
            DateTime(2026, 11, 5, 18, 2, 7),
            storage: 'in',
            videoLength: const Duration(seconds: 14),
          ),
          FakePhoto('100RICOH', 'R0000003.JPG', DateTime(2026, 11, 6)),
        ],
      ),
      media: (_, _) async => Uint8List(4096),
    );
    final model = app.models.library.model;
    await app.models.connection.openCamera(CameraTab.library);
    await until(() => model.shots != null, reason: 'the listing');
    for (final name in ['R0000001.JPG', 'R0000002.MOV']) {
      await model.ensureInfo(
        model.shots!.singleWhere((s) => s.name == name).primary,
      );
    }
    await model.flush();

    expect(await files.readJson('cache/1234567/library.json'), {
      'version': 2,
      'listedAt': model.listedAt!.toIso8601String(),
      'files': [
        {'s': 'in', 'd': '100RICOH', 'f': 'R0000002.MOV'},
        {'s': 'sd1', 'd': '100RICOH', 'f': 'R0000001.JPG'},
        {'s': 'sd1', 'd': '100RICOH', 'f': 'R0000003.JPG'},
      ],
      'info': {
        'sd1|100RICOH/R0000001.JPG': {
          't': '2026-11-04T09:30:00.000',
          'z': 4096,
          'o': 6,
          'g': [12.25, -34.5],
        },
        'in|100RICOH/R0000002.MOV': {
          't': '2026-11-05T18:02:07.000',
          'z': 4096,
          'v': 14,
          'o': 1,
        },
      },
    });
  });
}
