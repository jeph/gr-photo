import 'package:flutter/foundation.dart';

enum UpdateAction { check, download, verify }

enum UpdateFailure {
  check,
  download,

  /// The download is not the release it should be.
  invalid,

  /// The phone does not let GR Photo install apps yet.
  permission,

  /// The app is where a Mac can't replace it, such as on its disk image.
  location,
  install,
}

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

  /// Of [version]'s download, in bytes; null without one.
  final int? size;

  /// The last check found no newer release.
  final bool current;

  /// [version] is downloaded and verified. A Mac installs it when the app
  /// quits, unless the user does before.
  final bool ready;

  /// Null while it does nothing.
  final UpdateAction? action;

  /// Of the download; null when not known.
  final int? percent;
  final UpdateFailure? failure;

  /// The user has not been told of [version] yet.
  final bool announce;

  /// The user opened the update from its notification.
  final bool open;

  /// [version] is there to download or install.
  bool get waiting => version != null && action == null;
}

/// The platform's updater. It owns the downloads; a phone's works even while
/// Flutter isn't running.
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
  /// [message] stands for its version. A Mac shows none.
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
