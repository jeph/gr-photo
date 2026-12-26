import 'package:flutter/foundation.dart';

/// What the updater is busy with.
enum UpdateAction { check, download, verify }

/// Why the updater's last action failed.
enum UpdateFailure {
  check,
  download,

  /// The download is not the release it should be.
  invalid,

  /// The phone does not let GR Photo install apps yet.
  permission,
  install,
}

/// What the updater knows and does at one moment.
@immutable
final class UpdateStatus {
  const new({
    this.checks = true,
    this.downloads = true,
    this.version,
    this.size,
    this.current = false,
    this.ready = false,
    this.action,
    this.percent,
    this.failure,
    this.announce = false,
    this.open = false,
  });

  /// Whether it looks for releases by itself.
  final bool checks;

  /// Whether it downloads a release it finds by itself.
  final bool downloads;

  /// The release newer than this app; null when none is known.
  final String? version;

  /// The size of [version]'s APK in bytes; null without one.
  final int? size;

  /// The last check found no newer release.
  final bool current;

  /// [version] is downloaded and verified.
  final bool ready;

  /// Null while it does nothing.
  final UpdateAction? action;

  /// How much of the download is done; null when not known.
  final int? percent;
  final UpdateFailure? failure;

  /// The user has not been told of [version] yet.
  final bool announce;

  /// The user opened the update from its notification.
  final bool open;
}

/// The phone's updater. It owns the jobs and the downloaded APK, and works
/// even while Flutter isn't running.
///
/// Each request answers with the status after it, or null when no window
/// of the app is there to take it.
abstract interface class AppUpdater {
  /// Calls [onChanged] whenever the status changed by itself, until it is
  /// called again; null stops it.
  void listen(Future<void> Function()? onChanged);

  Future<UpdateStatus?> status();

  /// The app came to the front. [title] and [message], in the app's
  /// language, are for the notification of a release; `{version}` in
  /// [message] stands for its version.
  Future<UpdateStatus?> resume({
    required String title,
    required String message,
  });

  /// The user has been told of the release.
  Future<UpdateStatus?> seen();

  Future<UpdateStatus?> configure({
    required bool checks,
    required bool downloads,
  });

  Future<UpdateStatus?> check();
  Future<UpdateStatus?> download();
  Future<UpdateStatus?> install();
}
