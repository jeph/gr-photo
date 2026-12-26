import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/src/downloads/domain/download_failure.dart';
import 'package:grphoto/src/downloads/domain/download_job.dart';
import 'package:grphoto/src/downloads/domain/download_progress.dart';
import 'package:grphoto/src/downloads/domain/download_repository.dart';
import 'package:grphoto/src/downloads/domain/download_staging.dart';
import 'package:grphoto/src/downloads/domain/media_saver.dart';
import 'package:grphoto/src/downloads/domain/save_destination.dart';
import 'package:grphoto/src/library/domain/shot.dart';

/// Why the running transfer is being stopped.
enum _Stop { cancel, pause }

final class _StopSignal implements Exception {
  const new(this.reason);
  final _Stop reason;
}

/// Downloads shots from the camera to where the user has them saved, the
/// phone's photo library or a folder they picked, one file at a time.
///
/// The queue and the record of downloaded files are kept in [repository],
/// so the queue survives restarts and badges know what is already on the
/// phone. A camera path can come back with another file, so each record
/// keeps what the camera reported of the file saved, and the library's
/// checks ([fileStale], [checkFile]) drop a record that no longer matches.
/// Files are copied to [staging] first; once a shot's files are all there
/// [beforeSave] may change them (it gives them a location), and they are
/// then handed to [MediaSaver] per shot. A transfer interrupted by a pause
/// restarts that file from the beginning (the camera has no ranged
/// downloads) and keeps the shot's files finished before it; after a lost
/// connection the whole shot is copied again, as the camera may hold other
/// files at those paths by then. A shot the app stopped while saving comes
/// back failed with [DownloadSaveInterrupted] instead of being saved again,
/// as neither the photo library nor a folder can be asked whether it took
/// the shot.
final class DownloadEngine extends ChangeNotifier {
  new({
    required this.repository,
    required this.staging,
    required this.media,
    required this.link,
    required this.destination,
    this.beforeSave,
    this.transportGrace = const Duration(seconds: 3),
    this.progressInterval = const Duration(milliseconds: 100),
  }) {
    _ready = _load().whenComplete(() {
      // Restored jobs start if their camera is already connected, and the
      // loaded records show as badges.
      if (_disposed) return;
      _kick();
      _notify();
    });
    link.addListener(_onLink);
  }

  final DownloadRepository repository;
  final DownloadStaging staging;
  final MediaSaver media;
  final ValueListenable<CameraLibrary?> link;

  /// Called with the serial number of the camera a shot came from and the
  /// paths of the shot's copies once they are all on the phone, before they
  /// are saved; it may rewrite the files in place. Saving waits for it, and
  /// a shot is saved as it is when this fails. It can get the same copies
  /// again, when a save that failed is retried.
  final Future<void> Function(String serial, List<String> paths)? beforeSave;

  /// Where a shot is saved, asked for each shot so a change in Settings
  /// takes the next one. The app passes the folder the user picked, or the
  /// photo library album: the one they named, or [albumFor] its flavor.
  final SaveDestination Function() destination;

  /// The album a build saves to. The dev build has its own, so what it
  /// downloads while testing stays out of the album of the released app
  /// installed next to it. An unflavored build (`flutter test`) counts as
  /// dev. Pass `appFlavor` from `package:flutter/services.dart`.
  static String albumFor(String? flavor) =>
      flavor == null || flavor == 'dev' ? 'GR Photo Dev' : 'GR Photo';

  /// After a network error, how long to wait for the connection to report
  /// it lost before the job counts as failed instead of paused.
  final Duration transportGrace;
  final Duration progressInterval;

  late final Future<void> _ready;
  final List<DownloadJob> _jobs = [];

  /// Per camera, the files saved to the phone, each with the size and
  /// capture time its camera reported when it was saved (null when the
  /// camera did not answer, and for records from before they were kept).
  final Map<String, Map<String, FileInfo?>> _downloaded = {};
  int _downloadedRevision = 0;
  int _nextId = 0;

  bool _looping = false;
  Completer<void>? _idle;
  bool _paused = false;
  DownloadJob? _current;
  CameraLibrary? _currentLink;
  _Stop? _stop;

  /// Completed when the running transfer is stopped, so its camera request
  /// closes at once instead of at its next chunk or its own deadline.
  Completer<Object>? _abort;
  int _batchDone = 0;
  MediaSaveException? _saveProblem;
  bool _disposed = false;

  final ValueNotifier<DownloadProgress> progress = ValueNotifier(
    const DownloadProgress(),
  );
  final List<(Duration, int)> _samples = [];
  final Stopwatch _clock = Stopwatch()..start();
  Duration _lastProgress = Duration.zero;

  /// Completes when the saved queue and records are loaded.
  Future<void> get ready => _ready;

  List<DownloadJob> get jobs => List.unmodifiable(_jobs);

  /// The job being transferred or saved.
  DownloadJob? get current => _current;

  /// Paused by the user.
  bool get paused => _paused;

  /// Jobs not yet done (queued or running).
  int get remaining => _jobs.where((j) => j.active).length;
  int get failedCount =>
      _jobs.where((j) => j.state == DownloadState.failed).length;

  /// Shots finished since the queue was last empty: "Downloading
  /// [batchDone] + 1 of [batchTotal]".
  int get batchDone => _batchDone;
  int get batchTotal => _batchDone + remaining;

  /// Queued jobs wait because their camera is not connected.
  bool get waitingForCamera =>
      !_paused &&
      _current == null &&
      _jobs.any((j) => j.state == DownloadState.queued);

  /// Set when no shot can be saved until the user acts
  /// ([MediaSaveException.blocksEverySave]): the photo library refused
  /// access, or the folder they picked cannot be used. The queue was
  /// failed. Shown once, then cleared with [dismissSaveProblem].
  MediaSaveException? get saveProblem => _saveProblem;

  void dismissSaveProblem() {
    if (_saveProblem == null) return;
    _saveProblem = null;
    _notify();
  }

  bool isFileDownloaded(String serial, CameraFile f) =>
      _downloaded[serial]?.containsKey(f.key) ?? false;

  /// Changes each time [isFileDownloaded] may answer differently, so what
  /// is counted over a whole card is counted again only then.
  int get downloadedRevision => _downloadedRevision;

  /// Some file of [shot] was saved to the phone: the grid's mark and the
  /// "Not downloaded" filter use this. The app cannot see whether it is
  /// still where it was saved, so this is a hint only: it never stops a
  /// download.
  bool isShotDownloaded(String serial, Shot shot) =>
      shot.files.any((f) => isFileDownloaded(serial, f));

  /// Every one of [files] (one kind of a shot) was saved to the phone: the
  /// viewer's per-kind download buttons use this, so a RAW+JPEG pair with
  /// only the JPEG saved still offers its RAW.
  bool areFilesDownloaded(String serial, Iterable<CameraFile> files) =>
      files.every((f) => isFileDownloaded(serial, f));

  /// The library found that [serial]'s camera path [f] left the listing,
  /// or now holds another file than its cached info describes. A download
  /// recorded without the camera's info cannot be told apart from a file
  /// that comes to that path later, so its record goes; one recorded with
  /// it waits for [checkFile], so a card taken out and put back keeps its
  /// marks.
  Future<void> fileStale(String serial, CameraFile f) async {
    await _ready;
    final records = _downloaded[serial];
    if (records == null ||
        !records.containsKey(f.key) ||
        records[f.key] != null) {
      return;
    }
    records.remove(f.key);
    _downloadedRevision++;
    _save();
    _notify();
  }

  /// [serial]'s camera no longer lists [f]: it was deleted on the camera
  /// or its card was taken out. A job waiting to copy it, or one whose copy
  /// failed, fails with [DownloadFileGone] rather than asking the camera
  /// for a file it no longer has; a retry asks again. A running job fails
  /// by itself, and one whose files were copied (a failed save) still
  /// saves its copies on a retry.
  Future<void> fileGone(String serial, CameraFile f) async {
    await _ready;
    var failed = false;
    for (final j in _jobs) {
      if (j.serial != serial || !j.files.contains(f)) continue;
      final waiting =
          j.state == DownloadState.queued ||
          j.failure is DownloadTransferFailed;
      if (!waiting || identical(j, _current)) continue;
      _fail(j, const DownloadFileGone(), '$f left the listing');
      failed = true;
    }
    if (failed) _changed();
  }

  /// [serial]'s camera reports [now] for its path [f]. A download recorded
  /// for another file at that path ([FileInfo.sameContent]) no longer
  /// counts. One recorded without the camera's info takes [now] when
  /// [vouched] (the library's info of the file, cached before, matches
  /// [now]) and goes otherwise.
  Future<void> checkFile(
    String serial,
    CameraFile f,
    FileInfo now, {
    required bool vouched,
  }) async {
    await _ready;
    final records = _downloaded[serial];
    if (records == null || !records.containsKey(f.key)) return;
    final recorded = records[f.key];
    if (recorded != null && recorded.sameContent(now)) return;
    if (recorded == null && vouched) {
      records[f.key] = _identity(now);
      _save();
      return;
    }
    records.remove(f.key);
    _downloadedRevision++;
    _save();
    _notify();
  }

  static FileInfo _identity(FileInfo info) =>
      FileInfo(taken: info.taken, size: info.size);

  /// Files of [serial]'s camera in a queued or running job.
  bool isFileQueued(String serial, CameraFile f) =>
      _jobs.any((j) => j.active && j.serial == serial && j.files.contains(f));

  /// The job holding [shot], if any.
  DownloadJob? jobFor(String serial, Shot shot) {
    for (final j in _jobs) {
      if (j.serial == serial && j.shot.key == shot.key) return j;
    }
    return null;
  }

  /// What downloading [shot]'s files of [kind] would fetch: those not
  /// already waiting in the queue. Files saved before come again.
  List<CameraFile> filesToDownload(String serial, Shot shot, FileKind kind) => [
    for (final f in shot.filesOf(kind))
      if (!isFileQueued(serial, f)) f,
  ];

  /// Queues the files of [kinds] (every file by default) of [shots] of
  /// [serial]'s camera, skipping files already queued. Files downloaded
  /// before are downloaded again: the user may have deleted them from the
  /// phone. A shot whose job failed downloads only what is asked now (see
  /// [enqueueFiles]). Returns the number of files added.
  Future<int> enqueue(
    String serial,
    Iterable<Shot> shots, {
    Set<FileKind> kinds = const {FileKind.jpeg, FileKind.raw, FileKind.movie},
  }) async {
    await _ready;
    var added = 0;
    for (final shot in shots) {
      added += _add(serial, shot, [
        for (final f in shot.files)
          if (kinds.contains(fileKind(f.extension))) f,
      ]);
    }
    if (added > 0) _changed();
    return added;
  }

  /// Queues specific files of one shot (the viewer's choice for a pair).
  /// A job of the shot still waiting takes them as well; a failed one is
  /// asked again for exactly these, so choosing the RAW after the JPEG
  /// failed does not retry the JPEG. Returns the number of files added.
  Future<int> enqueueFiles(
    String serial,
    Shot shot,
    List<CameraFile> files,
  ) async {
    await _ready;
    final added = _add(serial, shot, [
      for (final f in files)
        if (shot.files.contains(f)) f,
    ]);
    if (added > 0) _changed();
    return added;
  }

  int _add(String serial, Shot shot, List<CameraFile> wanted) {
    final files = [
      for (final f in wanted)
        if (!isFileQueued(serial, f)) f,
    ];
    if (files.isEmpty) return 0;
    // A waiting or failed job for the same shot takes the files, so one
    // shot stays one queue entry and one save. A failed job is asked again
    // for these files only: the new request replaces the one that failed.
    for (final j in _jobs) {
      if (j.serial == serial &&
          j.shot.key == shot.key &&
          j.state != DownloadState.running) {
        j
          ..files = j.state == DownloadState.failed
              ? files
              : {...j.files, ...files}.toList()
          ..state = DownloadState.queued
          ..failure = null;
        return files.length;
      }
    }
    _jobs.add(
      DownloadJob(
        id: '${DateTime.now().microsecondsSinceEpoch}-${_nextId++}',
        serial: serial,
        shot: shot,
        files: files,
      ),
    );
    return files.length;
  }

  /// Removes [job]; a running transfer stops and its partial files are
  /// deleted.
  void cancel(DownloadJob job) {
    if (identical(job, _current)) {
      _stopRunning(_Stop.cancel);
      _notify();
      return;
    }
    if (!_jobs.remove(job)) return;
    unawaited(staging.delete(job.id));
    _changed();
  }

  /// Removes every job.
  void cancelAll() {
    for (final j in _jobs.toList()) {
      if (identical(j, _current)) continue;
      _jobs.remove(j);
      unawaited(staging.delete(j.id));
    }
    if (_current != null) _stopRunning(_Stop.cancel);
    _changed();
  }

  /// Forgets [serial]'s camera, removed from the app: its jobs go, a
  /// running one stops, and so do the records of its files saved to the
  /// phone. A shot that is already being saved is still saved.
  Future<void> forgetCamera(String serial) async {
    await _ready;
    final running = _current;
    for (final j in _jobs.toList()) {
      if (j.serial == serial) cancel(j);
    }
    // A job being saved records its files once the save ends.
    if (running?.serial == serial) await whenIdle();
    if (_downloaded.remove(serial) == null) return;
    _downloadedRevision++;
    _save();
    _notify();
  }

  /// Queues a failed [job] again.
  void retry(DownloadJob job) {
    if (job.state != DownloadState.failed || !_jobs.contains(job)) return;
    job
      ..state = DownloadState.queued
      ..failure = null;
    _changed();
  }

  void retryFailed() {
    var any = false;
    for (final j in _jobs) {
      if (j.state != DownloadState.failed) continue;
      j
        ..state = DownloadState.queued
        ..failure = null;
      any = true;
    }
    if (any) _changed();
  }

  /// Stops transferring; the running file restarts on [resume].
  void pause() {
    if (_paused) return;
    _paused = true;
    if (_current != null) _stopRunning(_Stop.pause);
    _changed();
  }

  void resume() {
    if (!_paused) return;
    _paused = false;
    _changed();
  }

  /// Completes when no job is running (the queue is empty, paused, failed or
  /// waiting for a camera).
  Future<void> whenIdle() async {
    await _ready;
    await (_idle?.future ?? Future<void>.value());
  }

  void _onLink() {
    final current = _currentLink;
    if (current != null && !identical(link.value, current)) {
      _stopRunning(_Stop.pause);
    }
    _kick();
    _notify();
  }

  /// Stops the running job for [reason]; a cancel overrides a pause asked
  /// for earlier. The transfer's camera request closes at once.
  void _stopRunning(_Stop reason) {
    final stop = _stop = reason == _Stop.cancel ? reason : _stop ?? reason;
    final abort = _abort;
    if (abort != null && !abort.isCompleted) abort.complete(_StopSignal(stop));
  }

  void _changed() {
    _save();
    _kick();
    _notify();
  }

  void _kick() {
    if (_looping || _disposed) return;
    _looping = true;
    _idle = Completer<void>();
    unawaited(_loop());
  }

  Future<void> _loop() async {
    try {
      await _ready;
      while (!_disposed && !_paused) {
        final current = link.value;
        if (current == null) break;
        final job = _jobs
            .where(
              (j) =>
                  j.state == DownloadState.queued && j.serial == current.serial,
            )
            .firstOrNull;
        if (job == null) break;
        await _run(job, current);
      }
    } finally {
      _looping = false;
      if (remaining == 0) _batchDone = 0;
      _idle?.complete();
      _idle = null;
      _notify();
    }
  }

  Future<void> _run(DownloadJob job, CameraLibrary current) async {
    _current = job;
    _currentLink = current;
    _stop = null;
    _abort = Completer<Object>();
    job
      ..state = DownloadState.running
      ..failure = null;
    _samples.clear();
    _setProgress(const DownloadProgress());
    _notify();
    try {
      // Every file comes, even one saved before: the user asked again,
      // perhaps after deleting it from the phone.
      final files = job.files;
      // Copies kept on an earlier link may be of other files.
      if (!identical(job.copiedOn, current)) await staging.delete(job.id);
      job.copiedOn = current;
      final local = await _transfer(job, files, current);
      final identities = [for (final f in files) await _identify(f, current)];
      // A pause or cancel that came while the camera was asked about the
      // files stops the job before anything is done to them, and one that
      // comes meanwhile stops it before the save.
      if (_stop == null) await _prepare(job, local);
      if (_stop case final reason?) throw _StopSignal(reason);
      await _markSaving(job);
      try {
        await media.saveShot(local, to: destination());
      } finally {
        job.saving = false;
      }
      final records = _downloaded.putIfAbsent(job.serial, () => {});
      for (var i = 0; i < files.length; i++) {
        records[files[i].key] = identities[i];
      }
      _downloadedRevision++;
      if (_stop == _Stop.cancel) throw const _StopSignal(_Stop.cancel);
      _jobs.remove(job);
      _batchDone++;
      await staging.delete(job.id);
    } on _StopSignal catch (s) {
      // A cancel may follow the pause that aborted the transfer.
      _stopped(job, _stop ?? s.reason);
    } on MediaSaveException catch (e) {
      if (e.blocksEverySave) {
        _saveProblem = e;
        for (final j in _jobs) {
          if (j.active) _fail(j, DownloadSaveFailed(e.failure), e);
        }
      } else if (_stop == _Stop.cancel) {
        _stopped(job, _Stop.cancel);
      } else {
        _fail(job, DownloadSaveFailed(e.failure), e);
      }
    } on Object catch (e) {
      // A cancel or pause can arrive while waiting out the grace period; it
      // wins over the network error.
      final lost = _stop == null && await _connectionLost(e, current);
      if (_stop case final reason?) {
        _stopped(job, reason);
      } else if (lost) {
        job.state = DownloadState.queued;
      } else {
        _fail(job, DownloadTransferFailed(TransferFailure.of(e)), e);
      }
    } finally {
      _current = null;
      _currentLink = null;
      _stop = null;
      _abort = null;
      _setProgress(const DownloadProgress());
      _save();
      _notify();
    }
  }

  /// Runs [beforeSave] on [job]'s copies. What it adds to them is an
  /// extra, so its failure goes to the debug log and never fails the job.
  Future<void> _prepare(DownloadJob job, List<String> local) async {
    final prepare = beforeSave;
    if (prepare == null) return;
    try {
      await prepare(job.serial, local);
    } on Object catch (e) {
      debugPrint('Preparing ${job.shot} for saving failed: $e');
    }
  }

  /// Writes the queue with [job] marked as being saved before the photo
  /// library gets it, so a crash before the save is recorded leaves a job
  /// that asks instead of one that saves the shot again. When that write
  /// fails (the [repository] logs it), the shot is not saved: the job fails
  /// as a write failure and keeps its copies for a retry, since a save the
  /// queue cannot record could be repeated after a restart.
  Future<void> _markSaving(DownloadJob job) async {
    job.saving = true;
    _save();
    try {
      await repository.flush();
    } on Object {
      job.saving = false;
      rethrow;
    }
  }

  void _stopped(DownloadJob job, _Stop reason) {
    switch (reason) {
      case _Stop.cancel:
        _jobs.remove(job);
        unawaited(staging.delete(job.id));
      case _Stop.pause:
        job.state = DownloadState.queued;
    }
  }

  /// [error] goes to the debug log; the queue shows [failure].
  void _fail(DownloadJob job, DownloadFailure failure, Object error) {
    debugPrint('Download of ${job.shot} failed: $error');
    job
      ..state = DownloadState.failed
      ..failure = failure;
  }

  /// Network errors usually mean the camera's Wi-Fi went away; give the
  /// connection a moment to notice before blaming the job.
  Future<bool> _connectionLost(Object error, CameraLibrary current) async {
    if (!identical(link.value, current)) return true;
    if (!isConnectionError(error)) return false;
    await Future<void>.delayed(transportGrace);
    return !identical(link.value, current);
  }

  /// The size and capture time [current]'s camera reports for [f], kept
  /// with its record; null when the camera does not answer, or the
  /// transfer is stopped meanwhile.
  Future<FileInfo?> _identify(CameraFile f, CameraLibrary current) async {
    try {
      return _identity(await current.fileInfo(f, abort: _abort?.future));
    } on Object {
      return null;
    }
  }

  Future<List<String>> _transfer(
    DownloadJob job,
    List<CameraFile> files,
    CameraLibrary current,
  ) => staging.copy(
    job.id,
    files,
    current,
    onProgress: (bytes, index, received, total) =>
        _progress(bytes, index, files.length, received, total),
    afterFile: () {
      if (_stop case final reason?) throw _StopSignal(reason);
    },
    abort: _abort?.future,
  );

  void _progress(int jobBytes, int index, int count, int received, int? total) {
    final now = _clock.elapsed;
    _samples.add((now, jobBytes));
    while (_samples.length > 2 &&
        now - _samples.first.$1 > const Duration(seconds: 3)) {
      _samples.removeAt(0);
    }
    if (now - _lastProgress < progressInterval && received != total) return;
    _lastProgress = now;
    final (t0, b0) = _samples.first;
    final seconds = (now - t0).inMicroseconds / 1e6;
    final fileFraction = total == null || total == 0 ? 0.0 : received / total;
    _setProgress(
      DownloadProgress(
        received: jobBytes,
        fraction: ((index + fileFraction) / count).clamp(0, 1),
        bytesPerSecond: seconds > 0 ? (jobBytes - b0) / seconds : 0,
      ),
    );
  }

  void _setProgress(DownloadProgress value) {
    if (!_disposed) progress.value = value;
  }

  Future<void> _load() async {
    final found = await repository.load(
      onJob: _restore,
      onRecords: (serial, records) => _downloaded[serial] = records,
    );
    if (found) _downloadedRevision++;
  }

  /// A job saved while [DownloadJob.saving] comes back failed with
  /// [DownloadSaveInterrupted]: the platforms give no way to ask the photo
  /// library whether the save happened, so the user decides instead of the
  /// shot being saved twice.
  void _restore(DownloadJob job) {
    if (job.saving) {
      job
        ..saving = false
        ..state = DownloadState.failed
        ..failure = const DownloadSaveInterrupted();
    }
    _jobs.add(job);
  }

  /// Writes the state as it is when the write runs, after loading, so an
  /// early change never overwrites the saved queue with an empty one. A
  /// failed write goes to the debug log and [flush]; the next change writes
  /// the whole state again.
  void _save() => repository.save(
    () => (jobs: _jobs, downloaded: _downloaded),
    after: _ready,
  );

  /// Completes when every change so far is on disk; fails when the latest
  /// write did.
  Future<void> flush() => repository.flush();

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    link.removeListener(_onLink);
    if (_current != null) _stopRunning(_Stop.pause);
    progress.dispose();
    super.dispose();
  }
}
