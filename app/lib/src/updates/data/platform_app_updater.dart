import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:grphoto/src/updates/domain/app_updater.dart';

/// [AppUpdater] over the `io.jeph.grphoto/updates` method channel, which
/// only the standalone Android build (`StandaloneApp.kt`) and the Mac app
/// (`UpdatesPlugin.swift`) have. The platform calls `changed` when the status
/// changed by itself and `log` with a line for the debug log.
final class PlatformAppUpdater implements AppUpdater {
  const new();

  static const _channel = MethodChannel('io.jeph.grphoto/updates');

  @override
  void listen(Future<void> Function()? onChanged) =>
      _channel.setMethodCallHandler(
        onChanged == null
            ? null
            : (call) async {
                switch (call.method) {
                  case 'changed':
                    await onChanged();
                  case 'log':
                    debugPrint(call.arguments as String);
                }
              },
      );

  @override
  Future<UpdateStatus?> status() => _send('status');

  @override
  Future<UpdateStatus?> resume({
    required String title,
    required String message,
  }) => _send('resume', {'title': title, 'message': message});

  @override
  Future<UpdateStatus?> seen() => _send('seen');

  @override
  Future<UpdateStatus?> configure({
    required bool checks,
    required bool downloads,
  }) => _send('configure', {'checks': checks, 'downloads': downloads});

  @override
  Future<UpdateStatus?> check() => _send('check');

  @override
  Future<UpdateStatus?> download() => _send('download');

  @override
  Future<UpdateStatus?> install() => _send('install');

  Future<UpdateStatus?> _send(
    String method, [
    Map<String, Object>? args,
  ]) async {
    try {
      final state = await _channel.invokeMapMethod<String, Object?>(
        method,
        args,
      );
      return state == null ? null : _status(state);
    } on MissingPluginException {
      // Live geotagging can keep the engine alive without an activity.
      // The next resume gets a fresh snapshot from the new activity.
      return null;
    }
  }

  static UpdateStatus _status(Map<String, Object?> state) => UpdateStatus(
    checks: state['checks'] != false,
    downloads: state['downloads'] != false,
    version: state['version'] as String?,
    size: state['size'] as int?,
    current: state['current'] == true,
    ready: state['ready'] == true,
    action: switch (state['action']) {
      'CHECK' => .check,
      'DOWNLOAD' => .download,
      'VERIFY' => .verify,
      _ => null,
    },
    percent: state['percent'] as int?,
    failure: switch (state['error']) {
      'CHECK' => .check,
      'DOWNLOAD' => .download,
      'INVALID' || 'VERIFY' => .invalid,
      'PERMISSION' => .permission,
      'LOCATION' => .location,
      'INSTALL' => .install,
      _ => null,
    },
    announce: state['announce'] == true,
    open: state['open'] == true,
  );
}
