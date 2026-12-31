import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:grphoto/src/updates/domain/app_updater.dart';

/// A notification of the [AppUpdater] can open the update screen, but only
/// a tap there can install.
final class AppUpdates extends ChangeNotifier {
  new _(this._updater);

  /// Null in all but the builds that no store updates: the standalone
  /// Android app and the Mac's.
  static AppUpdates? forBuild(String? flavor, AppUpdater updater) =>
      switch (defaultTargetPlatform) {
        TargetPlatform.android when flavor == 'standalone' => ._(updater),
        TargetPlatform.macOS when flavor == 'prod' => ._(updater),
        _ => null,
      };

  final AppUpdater _updater;
  UpdateStatus _status = const UpdateStatus();
  bool _attached = false;

  /// Whether the update screen is open; set by who opens it.
  bool showing = false;

  UpdateStatus get status => _status;

  /// Follows the updater until [detach].
  void attach() {
    _attached = true;
    _updater.listen(() => _take(_updater.status()));
  }

  void detach() {
    _attached = false;
    _updater.listen(null);
  }

  /// [AppUpdater.resume].
  void resume({required String title, required String message}) =>
      unawaited(_take(_updater.resume(title: title, message: message)));

  /// [AppUpdater.seen].
  void seen() => unawaited(_take(_updater.seen()));

  void configure({bool? checks, bool? downloads}) => unawaited(
    _take(
      _updater.configure(
        checks: checks ?? _status.checks,
        downloads: downloads ?? _status.downloads,
      ),
    ),
  );

  void check() => unawaited(_take(_updater.check()));
  void download() => unawaited(_take(_updater.download()));
  void install() => unawaited(_take(_updater.install()));

  Future<void> _take(Future<UpdateStatus?> answer) async {
    final status = await answer;
    if (!_attached || status == null) return;
    _status = status;
    notifyListeners();
  }
}
