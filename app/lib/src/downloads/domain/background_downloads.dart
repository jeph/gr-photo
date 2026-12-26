import 'package:flutter/foundation.dart';

/// Keeps the download queue running while GR Photo is not in front, and shows
/// it outside the app. Android runs a foreground service with a notification.
/// iOS 26 and later runs a continued processing task, which the system shows
/// as a Live Activity with a stop button; older iOS only gets the short time
/// it gives every app that leaves the screen
/// (`research/protocol/connection-lifecycle.md` §9).
abstract interface class BackgroundDownloads {
  /// Shows [status], starting the platform's background work when none is
  /// running.
  Future<void> show(BackgroundDownloadStatus status);

  /// Ends the background work and removes what [show] put up. [finished] is
  /// true when nothing is left and nothing failed: iOS closes its Live
  /// Activity as done or as failed accordingly.
  Future<void> hide({required bool finished});

  /// What the user pressed outside the app. iOS only reports
  /// [BackgroundDownloadAction.pause], also when the system itself stops
  /// the task.
  Stream<BackgroundDownloadAction> get actions;

  /// True while iOS keeps the app running for the queue (its continued
  /// processing task, iOS 26 and later). Without it an app off screen is
  /// suspended within half a minute (`IdleDisconnect`). Android, which runs
  /// a foreground service instead, never sets it.
  ValueListenable<bool> get continued;
}

enum BackgroundDownloadAction { pause, resume, cancel }

/// The texts are in the app's language.
@immutable
final class BackgroundDownloadStatus {
  const new({
    required this.paused,
    required this.title,
    required this.detail,
    required this.cameraName,
    required this.fraction,
    required this.toggleLabel,
    required this.cancelLabel,
    required this.channelName,
  });

  /// Paused by the user: nothing is being transferred.
  final bool paused;

  /// `Downloading`, `Downloads paused`.
  final String title;

  /// `2 of 6 · 31 MB/s`, `4 left`.
  final String detail;

  final String cameraName;

  /// 0..1 across the batch.
  final double fraction;

  /// The button that pauses, or resumes while [paused].
  final String toggleLabel;

  /// The button that removes every download.
  final String cancelLabel;

  /// What Android's notification settings call these notifications.
  final String channelName;

  @override
  bool operator ==(Object other) =>
      other is BackgroundDownloadStatus &&
      other.paused == paused &&
      other.title == title &&
      other.detail == detail &&
      other.cameraName == cameraName &&
      other.fraction == fraction &&
      other.toggleLabel == toggleLabel &&
      other.cancelLabel == cancelLabel &&
      other.channelName == channelName;

  @override
  int get hashCode => Object.hash(
    paused,
    title,
    detail,
    cameraName,
    fraction,
    toggleLabel,
    cancelLabel,
    channelName,
  );
}
