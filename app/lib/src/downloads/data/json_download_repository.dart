import 'dart:async';
import 'dart:io';

import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/src/downloads/domain/download_failure.dart';
import 'package:grphoto/src/downloads/domain/download_job.dart';
import 'package:grphoto/src/downloads/domain/download_repository.dart';
import 'package:grphoto/src/downloads/domain/media_saver.dart';
import 'package:grphoto/src/library/domain/shot.dart';
import 'package:grphoto/src/shared/storage/json_file.dart';

/// [DownloadRepository] in `<dataDir>/downloads.json`.
final class JsonDownloadRepository implements DownloadRepository {
  new(Directory dataDir)
    : _file = JsonFile(File('${dataDir.path}/downloads.json'));

  final JsonFile _file;

  @override
  Future<bool> load({
    required void Function(DownloadJob job) onJob,
    required void Function(String serial, Map<String, FileInfo?> records)
    onRecords,
  }) async {
    final json = await _file.read();
    if (json == null) return false;
    if (json['jobs'] case final List<Object?> jobs) {
      for (final e in jobs) {
        if (_jobFromJson(e) case final job?) onJob(job);
      }
    }
    if (json['downloaded'] case final Map<String, Object?> downloaded) {
      for (final MapEntry(key: serial, :value) in downloaded.entries) {
        onRecords(serial, _recordsFromJson(value));
      }
    }
    return true;
  }

  @override
  void save(SavedDownloads Function() snapshot, {required Future<void> after}) {
    unawaited(
      _file.save(() async {
        await after;
        return _toJson(snapshot());
      }),
    );
  }

  @override
  Future<void> flush() => _file.flush();
}

Map<String, Object?> _toJson(SavedDownloads saved) => {
  'version': 2,
  'jobs': [for (final job in saved.jobs) _jobToJson(job)],
  'downloaded': {
    for (final MapEntry(key: serial, value: records)
        in saved.downloaded.entries)
      serial: {
        for (final MapEntry(:key, :value) in records.entries)
          key: value?.toJson(),
      },
  },
};

Map<String, FileInfo?> _recordsFromJson(Object? json) => switch (json) {
  // Version 1 kept the file keys only.
  final List<Object?> keys => {
    for (final key in keys.whereType<String>()) key: null,
  },
  final Map<String, Object?> records => {
    for (final MapEntry(:key, :value) in records.entries)
      key: value is Map<String, Object?> ? FileInfo.fromJson(value) : null,
  },
  _ => {},
};

Map<String, Object?> _jobToJson(DownloadJob job) => {
  'id': job.id,
  'serial': job.serial,
  'shot': [for (final f in job.shot.files) _fileToJson(f)],
  'files': [for (final f in job.files) _fileToJson(f)],
  'state': job.saving
      ? 'saving'
      : job.state == DownloadState.failed
      ? 'failed'
      : 'queued',
  'error': ?_failureToJson(job.failure),
};

DownloadJob? _jobFromJson(Object? json) {
  if (json is! Map<String, Object?>) return null;
  final id = json['id'];
  final serial = json['serial'];
  if (id is! String || serial is! String) return null;
  final shotFiles = _filesFromJson(json['shot']);
  final files = _filesFromJson(json['files']);
  final shots = groupShots(shotFiles);
  if (shots.length != 1 || files.isEmpty) return null;
  final failed = json['state'] == 'failed';
  return DownloadJob(
    id: id,
    serial: serial,
    shot: shots.single,
    files: files,
    state: failed ? DownloadState.failed : DownloadState.queued,
    failure: failed ? _failureFromJson(json['error']) : null,
    saving: json['state'] == 'saving',
  );
}

Map<String, Object?>? _failureToJson(DownloadFailure? failure) =>
    switch (failure) {
      null => null,
      DownloadSaveFailed(:final reason) => {'save': reason.name},
      DownloadSaveInterrupted() => {'save': 'interrupted'},
      DownloadFileGone() => {'gone': true},
      DownloadTransferFailed(:final reason) => switch (reason) {
        TransferRefused(:final errCode, :final errMsg) => {
          'transfer': 'refused',
          'errCode': errCode,
          'errMsg': ?errMsg,
        },
        TransferHttpStatus(:final httpStatus) => {
          'transfer': 'httpStatus',
          'httpStatus': httpStatus,
        },
        TransferCutOff() => {'transfer': 'cutOff'},
        TransferConnectionLost() => {'transfer': 'connectionLost'},
        TransferStalled() => {'transfer': 'stalled'},
        TransferWriteFailed() => {'transfer': 'writeFailed'},
        TransferOtherError() => {'transfer': 'other'},
      },
    };

/// A failure saved by [_failureToJson]; null for anything else, such as the
/// English sentences saved before failures were typed.
DownloadFailure? _failureFromJson(Object? json) {
  if (json is! Map<String, Object?>) return null;
  if (json['gone'] == true) return const DownloadFileGone();
  if (json['save'] case final String save) {
    if (save == 'interrupted') return const DownloadSaveInterrupted();
    final reason = MediaSaveFailure.values.asNameMap()[save];
    return reason == null ? null : DownloadSaveFailed(reason);
  }
  final reason = switch (json) {
    {'transfer': 'refused', 'errCode': final int errCode} => TransferRefused(
      errCode: errCode,
      errMsg: switch (json['errMsg']) {
        final String m => m,
        _ => null,
      },
    ),
    {'transfer': 'httpStatus', 'httpStatus': final int status} =>
      TransferHttpStatus(status),
    {'transfer': 'cutOff'} => const TransferCutOff(),
    {'transfer': 'connectionLost'} => const TransferConnectionLost(),
    {'transfer': 'stalled'} => const TransferStalled(),
    {'transfer': 'writeFailed'} => const TransferWriteFailed(),
    {'transfer': 'other'} => const TransferOtherError(),
    _ => null,
  };
  return reason == null ? null : DownloadTransferFailed(reason);
}

Map<String, Object?> _fileToJson(CameraFile f) => {
  's': f.storage,
  'd': f.dir,
  'f': f.name,
};

List<CameraFile> _filesFromJson(Object? json) {
  final files = <CameraFile>[];
  if (json is! List<Object?>) return files;
  for (final e in json) {
    if (e is! Map<String, Object?>) continue;
    final storage = e['s'];
    final dir = e['d'];
    final file = e['f'];
    if (dir is! String || file is! String) continue;
    try {
      files.add(
        CameraFile(storage is String ? storage : null, GrPhotoPath(dir, file)),
      );
    } on FormatException {
      continue;
    }
  }
  return files;
}
