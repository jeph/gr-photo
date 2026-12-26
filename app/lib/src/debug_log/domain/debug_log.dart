import 'dart:async';
import 'dart:math' show Rectangle;

import 'package:flutter/foundation.dart';
import 'package:gr_camera/gr_camera.dart';

/// The app's debug log, kept on the phone so a bug report can carry exactly
/// what happened: every exchange with the camera (what was sent and
/// received, through [sink]), every line the app printed ([recordPrint],
/// which [runWithDebugLog] feeds with `print`, `debugPrint` and Flutter's
/// error reports) and errors nothing caught ([onUncaughtError]). The native
/// code's lines come in with the camera traffic. Listeners hear of a change
/// of [enabled] and [sizeBytes].
///
/// The exported log holds everything, including the camera's Wi-Fi
/// passphrase as read over Bluetooth; that is intended (see the camera layer
/// design, "Tracing contract").
abstract interface class DebugLog implements Listenable {
  /// Logging is on by default in dev builds (and when no flavor is set, as
  /// in `flutter test`), off in both releases. Pass `appFlavor` from
  /// `package:flutter/services.dart`.
  static bool defaultEnabledFor(String? flavor) =>
      flavor == null || flavor == 'dev';

  /// Whether debug logs are kept now (Settings, "Enable debug logging"):
  /// the user's choice in the settings, else the build's default
  /// ([defaultEnabledFor]). While off, nothing is recorded and
  /// [runWithDebugLog] keeps app prints off the console too; only the
  /// engine's own report of uncaught errors still reaches it
  /// ([onUncaughtError]).
  bool get enabled;

  /// Persists the user's choice; it wins over the build's default from now
  /// on.
  set enabled(bool value);

  /// False when the log could not be opened at start-up: nothing is
  /// recorded this run, whatever [enabled] says (Settings tells the user).
  bool get available;

  /// Bytes the log takes up on the phone, as of the last finished write.
  int get sizeBytes;

  /// Give this to the camera layer. Returns at once when logging is off;
  /// otherwise encodes the event and queues the write, so callers on the UI
  /// isolate never wait for the disk.
  TraceSink get sink;

  /// Records a line the app printed.
  void recordPrint(String line);

  /// For `PlatformDispatcher.onError`: records an error nothing caught
  /// (only while [enabled]). Returns false, so the engine still reports it
  /// as unhandled to logcat or the console whether or not debug logging is
  /// on; crashes stay visible.
  bool onUncaughtError(Object error, StackTrace stack);

  /// Shares the log, with every event recorded so far, through the system
  /// share sheet. Returns false without opening it when the log is empty.
  /// [origin], in logical pixels, anchors the sheet on iPad; phones ignore
  /// it.
  Future<bool> export({Rectangle<double>? origin});

  /// Deletes the log, including events still waiting to be written.
  Future<void> clear();
}

/// Runs [body] in a zone whose `print` goes to the debug log returned by
/// [log], and so does everything printed through it: `debugPrint` and
/// Flutter's reports of framework errors. While debug logging is off those
/// lines go nowhere, the console included. Until [log] returns a log (at
/// start-up, before it is open) they reach the console as usual.
R runWithDebugLog<R>(DebugLog? Function() log, R Function() body) => runZoned(
  body,
  zoneSpecification: ZoneSpecification(
    print: (self, parent, zone, line) {
      final current = log();
      if (current == null) return parent.print(zone, line);
      if (!current.enabled) return;
      current.recordPrint(line);
      parent.print(zone, line);
    },
  ),
);
