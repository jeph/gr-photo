import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:gr_fake_camera/gr_fake_camera.dart';
import 'package:grphoto/src/connection/domain/connection_controller.dart';
import 'package:grphoto/src/downloads/data/cache_download_staging.dart';
import 'package:grphoto/src/downloads/data/json_download_repository.dart';
import 'package:grphoto/src/downloads/domain/download_engine.dart';
import 'package:grphoto/src/downloads/domain/download_failure.dart';
import 'package:grphoto/src/downloads/domain/download_job.dart';
import 'package:grphoto/src/downloads/domain/media_saver.dart';
import 'package:grphoto/src/downloads/domain/save_destination.dart';
import 'package:grphoto/src/library/domain/shot.dart';

import '../support/test_app.dart' show RecordingMediaSaver;
import 'saved_files.dart';

const _serial = '1234567';

/// A file as downloads.json names it.
Map<String, Object?> _file(String name, {String? storage = 'sd1'}) => {
  's': storage,
  'd': '100RICOH',
  'f': name,
};

/// A job for one JPEG, in [state].
Map<String, Object?> _job(String id, String state, {Object? error}) => {
  'id': id,
  'serial': _serial,
  'shot': [_file('$id.JPG')],
  'files': [_file('$id.JPG')],
  'state': state,
  'error': ?error,
};

Matcher _transfer(TypeMatcher<TransferFailure> reason) =>
    isA<DownloadTransferFailed>().having((f) => f.reason, 'reason', reason);

Matcher _save(MediaSaveFailure reason) =>
    isA<DownloadSaveFailed>().having((f) => f.reason, 'reason', reason);

/// Every way a job can have failed, as it is saved.
final _failures = <(Map<String, Object?>, Matcher)>[
  (
    {'transfer': 'refused', 'errCode': 404, 'errMsg': 'Not Found'},
    _transfer(
      isA<TransferRefused>()
          .having((r) => r.errCode, 'errCode', 404)
          .having((r) => r.errMsg, 'errMsg', 'Not Found'),
    ),
  ),
  (
    {'transfer': 'refused', 'errCode': 500},
    _transfer(
      isA<TransferRefused>()
          .having((r) => r.errCode, 'errCode', 500)
          .having((r) => r.errMsg, 'errMsg', isNull),
    ),
  ),
  (
    {'transfer': 'httpStatus', 'httpStatus': 503},
    _transfer(
      isA<TransferHttpStatus>().having((r) => r.httpStatus, 'status', 503),
    ),
  ),
  ({'transfer': 'cutOff'}, _transfer(isA<TransferCutOff>())),
  ({'transfer': 'connectionLost'}, _transfer(isA<TransferConnectionLost>())),
  ({'transfer': 'stalled'}, _transfer(isA<TransferStalled>())),
  ({'transfer': 'writeFailed'}, _transfer(isA<TransferWriteFailed>())),
  ({'transfer': 'other'}, _transfer(isA<TransferOtherError>())),
  ({'save': 'permissionDenied'}, _save(MediaSaveFailure.permissionDenied)),
  ({'save': 'folderUnavailable'}, _save(MediaSaveFailure.folderUnavailable)),
  ({'save': 'unsupported'}, _save(MediaSaveFailure.unsupported)),
  ({'save': 'failed'}, _save(MediaSaveFailure.failed)),
  ({'save': 'interrupted'}, isA<DownloadSaveInterrupted>()),
  ({'gone': true}, isA<DownloadFileGone>()),
];

void main() {
  late SavedFiles files;

  setUp(() async => files = await SavedFiles.create());

  Future<Object?> saved() => files.readJson('data/downloads.json');

  test('downloads.json loads the queue and the record of downloads, and is '
      'written back as it was', () async {
    // A pair of which only the RAW was asked for, on a camera listed with
    // its storages; a movie on one listed without.
    final pair = {
      'id': '1794441000000000-0',
      'serial': _serial,
      'shot': [_file('R0000001.JPG'), _file('R0000001.DNG')],
      'files': [_file('R0000001.DNG')],
      'state': 'queued',
    };
    final movie = {
      'id': '1794441000000001-1',
      'serial': '1234568',
      'shot': [_file('R0000002.MOV', storage: null)],
      'files': [_file('R0000002.MOV', storage: null)],
      'state': 'queued',
    };
    const downloaded = {
      _serial: {
        'sd1|100RICOH/R0000003.JPG': {
          't': '2026-11-05T14:03:22.000',
          'z': 12345678,
        },
        // The camera did not say what the file was.
        'in|100RICOH/R0000004.DNG': null,
      },
      '1234568': {
        '|100RICOH/R0000005.MOV': {'z': 98765432},
      },
    };
    await files.writeJson('data/downloads.json', {
      'version': 2,
      'jobs': [pair, movie, _job('R0000009', 'queued')],
      'downloaded': downloaded,
    });
    await files.writeText(
      'cache/downloads/R0000009/sd1_100RICOH/R0000009.JPG',
      'half',
    );

    final app = await files.start();
    final downloads = app.models.downloads;
    final [first, second, third] = downloads.jobs;
    expect(first.id, '1794441000000000-0');
    expect(first.serial, _serial);
    expect(first.shot.isPair, isTrue);
    expect(first.files.map((f) => f.key), ['sd1|100RICOH/R0000001.DNG']);
    expect(first.state, DownloadState.queued);
    expect(first.failure, isNull);
    expect(second.serial, '1234568');
    expect(second.shot.isVideo, isTrue);
    expect(second.files.single.storage, isNull);
    expect(third.id, 'R0000009');

    bool isDownloaded(String serial, String? storage, String name) =>
        downloads.isFileDownloaded(
          serial,
          CameraFile(storage, GrPhotoPath('100RICOH', name)),
        );
    expect(isDownloaded(_serial, 'sd1', 'R0000003.JPG'), isTrue);
    expect(isDownloaded(_serial, 'in', 'R0000004.DNG'), isTrue);
    expect(isDownloaded('1234568', null, 'R0000005.MOV'), isTrue);
    expect(isDownloaded(_serial, 'in', 'R0000003.JPG'), isFalse);
    expect(isDownloaded('1234568', 'sd1', 'R0000003.JPG'), isFalse);

    downloads.cancel(third);
    await downloads.flush();
    expect(await saved(), {
      'version': 2,
      'jobs': [pair, movie],
      'downloaded': downloaded,
    });
    // A job's copies are in the cache under its id.
    final copies = files.file(
      'cache/downloads/R0000009/sd1_100RICOH/R0000009.JPG',
    );
    await until(() => !copies.existsSync(), reason: 'its copies to go');
  });

  test('a record keeps the size and time its file had: only a file with both '
      'is the one downloaded', () async {
    final file = CameraFile('sd1', GrPhotoPath('100RICOH', 'R0000003.JPG'));
    await files.writeJson('data/downloads.json', {
      'version': 2,
      'jobs': <Object?>[],
      'downloaded': {
        _serial: {
          file.key: {'t': '2026-11-05T14:03:22.000', 'z': 12345678},
        },
      },
    });
    final downloads = (await files.start()).models.downloads;
    final taken = DateTime(2026, 11, 5, 14, 3, 22);
    await downloads.checkFile(
      _serial,
      file,
      FileInfo(taken: taken, size: 12345678),
      vouched: false,
    );
    expect(downloads.isFileDownloaded(_serial, file), isTrue);
    await downloads.checkFile(
      _serial,
      file,
      FileInfo(taken: taken, size: 12345679),
      vouched: false,
    );
    expect(downloads.isFileDownloaded(_serial, file), isFalse);
    await downloads.flush();
    expect(await saved(), {
      'version': 2,
      'jobs': <Object?>[],
      'downloaded': {_serial: <String, Object?>{}},
    });
  });

  test('a failed job keeps why it failed', () async {
    // Every failure a save can end in, so a new one is pinned here too.
    expect(
      {for (final (json, _) in _failures) ?json['save']},
      {for (final f in MediaSaveFailure.values) f.name, 'interrupted'},
    );
    final jobs = [
      for (final (i, (json, _)) in _failures.indexed)
        _job('R${1000001 + i}', 'failed', error: json),
    ];
    await files.writeJson('data/downloads.json', {
      'version': 2,
      'jobs': [...jobs, _job('R0000001', 'failed')],
      'downloaded': <String, Object?>{},
    });
    final downloads = (await files.start()).models.downloads;
    expect(downloads.failedCount, _failures.length + 1);
    for (final (i, (json, failure)) in _failures.indexed) {
      expect(downloads.jobs[i].state, DownloadState.failed);
      expect(downloads.jobs[i].failure, failure, reason: '$json');
    }

    downloads.retry(downloads.jobs.last);
    await downloads.flush();
    expect(await saved(), {
      'version': 2,
      'jobs': [...jobs, _job('R0000001', 'queued')],
      'downloaded': <String, Object?>{},
    });
  });

  test('a job that was being saved comes back failed, one failed for a '
      'reason unknown now stays failed without it, and one that cannot be '
      'read goes', () async {
    await files.writeJson('data/downloads.json', {
      'version': 2,
      'jobs': [
        _job('R0000001', 'saving'),
        _job('R0000002', 'failed', error: {'transfer': 'eclipse'}),
        _job('R0000003', 'failed', error: {'save': 'eclipse'}),
        _job('R0000004', 'paused'),
        // No camera, no files, two shots, a path no camera has.
        {..._job('R0000005', 'queued')}..remove('serial'),
        {..._job('R0000006', 'queued'), 'files': <Object?>[]},
        {
          ..._job('R0000007', 'queued'),
          'shot': [_file('R0000007.JPG'), _file('R0000008.JPG')],
        },
        {
          ..._job('R0000009', 'queued'),
          'files': [_file('../R0000009.JPG')],
        },
        'R0000010',
        _job('R0000011', 'queued'),
      ],
      'downloaded': <String, Object?>{},
    });
    final downloads = (await files.start()).models.downloads;
    expect(
      [for (final job in downloads.jobs) (job.id, job.state)],
      [
        ('R0000001', DownloadState.failed),
        ('R0000002', DownloadState.failed),
        ('R0000003', DownloadState.failed),
        ('R0000004', DownloadState.queued),
        ('R0000011', DownloadState.queued),
      ],
    );
    expect(downloads.jobs[0].failure, isA<DownloadSaveInterrupted>());
    expect(downloads.jobs[1].failure, isNull);
    expect(downloads.jobs[2].failure, isNull);

    downloads.cancel(downloads.jobs.last);
    await downloads.flush();
    expect(await saved(), {
      'version': 2,
      'jobs': [
        _job('R0000001', 'failed', error: {'save': 'interrupted'}),
        _job('R0000002', 'failed'),
        _job('R0000003', 'failed'),
        _job('R0000004', 'queued'),
      ],
      'downloaded': <String, Object?>{},
    });
  });

  test('a damaged record stops the loading there: the jobs and the records '
      'before it show, and nothing is saved over the file', () async {
    final before = CameraFile('sd1', GrPhotoPath('100RICOH', 'R0000003.JPG'));
    final damaged = CameraFile('sd1', GrPhotoPath('100RICOH', 'R0000004.JPG'));
    final json = {
      'version': 2,
      'jobs': [_job('R0000001', 'queued'), _job('R0000002', 'saving')],
      'downloaded': {
        '1234568': {
          before.key: {'t': '2026-11-05T14:03:22.000', 'z': 12345678},
        },
        _serial: {
          // The size as text.
          damaged.key: {'t': '2026-11-05T14:03:22.000', 'z': '12345678'},
        },
      },
    };
    await files.writeJson('data/downloads.json', json);

    Future<Object?> errorOf(Future<void> future) =>
        future.then<Object?>((_) => null, onError: (Object e) => e);
    final uncaught = <Object>[];
    // The queue's own failure to start is uncaught, so the engine runs in a
    // zone that keeps it from the test. No error leaves that zone, so what
    // is seen there is checked outside.
    final seen = await runZonedGuarded(() async {
      final link = ValueNotifier<CameraLibrary?>(null);
      final engine = DownloadEngine(
        repository: JsonDownloadRepository(files.data),
        staging: CacheDownloadStaging(files.cache),
        media: RecordingMediaSaver(),
        link: link,
        destination: () => const SaveToAlbum('GR Photo'),
      );
      var shown = <(String, DownloadState)>[];
      engine.addListener(
        () => shown = [for (final job in engine.jobs) (job.id, job.state)],
      );
      final loading = await errorOf(engine.ready);
      await pumpEventQueue();
      final shownAfterLoading = shown;
      final marks = (
        before: engine.isFileDownloaded('1234568', before),
        damaged: engine.isFileDownloaded(_serial, damaged),
      );
      engine.cancelAll();
      final saving = await errorOf(engine.flush());
      engine.dispose();
      link.dispose();
      return (
        loading: loading,
        shown: shownAfterLoading,
        marks: marks,
        saving: saving,
      );
    }, (e, _) => uncaught.add(e))!;

    expect(seen.loading, isA<TypeError>());
    expect(seen.shown, [
      ('R0000001', DownloadState.queued),
      ('R0000002', DownloadState.failed),
    ]);
    expect(seen.marks, (before: true, damaged: false));
    expect(seen.saving, isA<TypeError>());
    expect(uncaught, everyElement(isA<TypeError>()));
    expect(await saved(), json);
  });

  test('version 1, with only the names of the downloaded files and the '
      'reasons in English, loads and is written back as version 2', () async {
    await files.writeJson('data/downloads.json', {
      'version': 1,
      'jobs': [
        _job('R0000001', 'queued'),
        _job('R0000002', 'failed', error: 'The camera refused the file.'),
      ],
      'downloaded': {
        _serial: ['sd1|100RICOH/R0000003.JPG', 'in|100RICOH/R0000003.DNG'],
        '1234568': <Object?>[],
      },
    });
    final downloads = (await files.start()).models.downloads;
    expect(downloads.jobs.map((j) => j.state), [
      DownloadState.queued,
      DownloadState.failed,
    ]);
    expect(downloads.jobs.last.failure, isNull);
    for (final (storage, name) in [
      ('sd1', 'R0000003.JPG'),
      ('in', 'R0000003.DNG'),
    ]) {
      final file = CameraFile(storage, GrPhotoPath('100RICOH', name));
      expect(downloads.isFileDownloaded(_serial, file), isTrue);
    }

    downloads.retryFailed();
    await downloads.flush();
    expect(await saved(), {
      'version': 2,
      'jobs': [_job('R0000001', 'queued'), _job('R0000002', 'queued')],
      'downloaded': {
        _serial: {
          'sd1|100RICOH/R0000003.JPG': null,
          'in|100RICOH/R0000003.DNG': null,
        },
        '1234568': <String, Object?>{},
      },
    });
  });

  test('a download is written while it waits, as being saved before the '
      'phone gets it, and as a record of its files after', () async {
    await files.writeJson('data/cameras.json', {
      'cameras': [
        {
          'paired': {
            'deviceId': '00:00:5E:00:53:A9',
            'serialNumber': _serial,
            'modelName': 'RICOH GR IV',
          },
          'name': 'Street',
          'pairedAt': '2026-11-07T09:41:00.000Z',
          'wifiApproved': true,
        },
      ],
    });
    final taken = DateTime(2026, 11, 5, 14, 3, 22);
    final app = await files.start(
      camera: FakeCameraConfig(
        bonded: true,
        connectDelay: Duration.zero,
        bleLatency: Duration.zero,
        wlanOnDelay: Duration.zero,
        joinDelay: Duration.zero,
        httpLatency: Duration.zero,
        photos: [
          FakePhoto('100RICOH', 'R0000001.JPG', taken),
          FakePhoto('100RICOH', 'R0000001.DNG', taken),
        ],
      ),
      media: (photo, size) async =>
          Uint8List(photo.file.endsWith('DNG') ? 8192 : 4096),
    );
    final downloads = app.models.downloads;
    final pair = Shot(
      jpeg: CameraFile('sd1', GrPhotoPath('100RICOH', 'R0000001.JPG')),
      raw: CameraFile('sd1', GrPhotoPath('100RICOH', 'R0000001.DNG')),
    );
    await downloads.enqueue(_serial, [pair]);
    await downloads.flush();
    final id = downloads.jobs.single.id;
    expect(id, matches(r'^\d+-\d+$'));
    Map<String, Object?> queue(String state) => {
      'version': 2,
      'jobs': [
        {
          'id': id,
          'serial': _serial,
          'shot': [_file('R0000001.JPG'), _file('R0000001.DNG')],
          'files': [_file('R0000001.JPG'), _file('R0000001.DNG')],
          'state': state,
        },
      ],
      'downloaded': <String, Object?>{},
    };
    expect(await saved(), queue('queued'));

    final gate = app.media.gate = Completer<void>();
    unawaited(app.models.connection.openCamera(CameraTab.library));
    await until(() => app.media.held == 1, reason: 'the save');
    expect(await saved(), queue('saving'));
    expect(
      files.contents().keys.where((path) => path.startsWith('cache/downloads')),
      unorderedEquals([
        'cache/downloads/$id/sd1_100RICOH/R0000001.JPG',
        'cache/downloads/$id/sd1_100RICOH/R0000001.DNG',
      ]),
    );

    gate.complete();
    await downloads.whenIdle();
    await downloads.flush();
    expect(await saved(), {
      'version': 2,
      'jobs': <Object?>[],
      'downloaded': {
        _serial: {
          'sd1|100RICOH/R0000001.JPG': {
            't': '2026-11-05T14:03:22.000',
            'z': 4096,
          },
          'sd1|100RICOH/R0000001.DNG': {
            't': '2026-11-05T14:03:22.000',
            'z': 8192,
          },
        },
      },
    });
  });
}
