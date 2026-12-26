import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/shared/format/format.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/gr_dialog.dart';
import 'package:grphoto/src/shared/widgets/group.dart';
import 'package:material_ui/material_ui.dart';

/// Android owns the jobs and the cached APK even when Flutter isn't running.
/// A notification can open this screen, but only a tap here can install.
final class AppUpdates extends ChangeNotifier {
  new _();

  /// Whether this build offers updates. A constant, so that the updater's
  /// routes are left out of store builds at compile time.
  static const standalone = appFlavor == 'standalone';

  static AppUpdates? forBuild(String? flavor) =>
      flavor == 'standalone' && defaultTargetPlatform == TargetPlatform.android
      ? AppUpdates._()
      : null;

  static const _channel = MethodChannel('io.jeph.grphoto/updates');
  Map<String, Object?> _state = const {};
  bool _showing = false;
  bool _attached = false;

  String? get _version => _state['version'] as String?;
  bool get _checks => _state['checks'] != false;
  bool get _downloads => _state['downloads'] != false;
  bool get _ready => _state['ready'] == true;
  String? get _action => _state['action'] as String?;

  void _attach() {
    _attached = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'changed') await _send('status');
    });
  }

  void _detach() {
    _attached = false;
    _channel.setMethodCallHandler(null);
  }

  Future<void> _send(String method, [Map<String, Object>? args]) async {
    try {
      final state = await _channel.invokeMapMethod<String, Object?>(
        method,
        args,
      );
      if (!_attached || state == null) return;
      _state = state;
      notifyListeners();
    } on MissingPluginException {
      // Live geotagging can keep the engine alive without an activity.
      // The next resume gets a fresh snapshot from the new activity.
    }
  }

  void _configure({bool? checks, bool? downloads}) {
    unawaited(
      _send('configure', {
        'checks': checks ?? _checks,
        'downloads': downloads ?? _downloads,
      }),
    );
  }

  Future<void> show(BuildContext context) async {
    if (_showing) return;
    _showing = true;
    unawaited(_send('seen'));
    try {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => _UpdateScreen(updates: this)),
      );
    } finally {
      _showing = false;
    }
  }
}

/// Wait for the home route, so an update never covers pairing, the
/// viewfinder or a camera permission prompt.
class UpdateHost extends StatefulWidget {
  const new({required this.updates, required this.child, super.key});

  final AppUpdates updates;
  final Widget child;

  @override
  State<UpdateHost> createState() => _UpdateHostState();
}

class _UpdateHostState extends State<UpdateHost> {
  late final AppLifecycleListener _lifecycle;
  bool _current = false;
  bool _asking = false;
  AppLocalizations? _language;

  @override
  void initState() {
    super.initState();
    widget.updates
      .._attach()
      ..addListener(_announce);
    _lifecycle = AppLifecycleListener(onResume: _resume);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _current = ModalRoute.isCurrentOf(context) ?? false;
    final language = context.l10n;
    if (language != _language) {
      _language = language;
      _resume();
    }
    if (_current) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _announce());
    }
  }

  void _resume() {
    final language = _language!;
    unawaited(
      widget.updates._send('resume', {
        'title': language.updateTitle,
        'message': language.updateAvailable('{version}'),
      }),
    );
  }

  void _announce() {
    if (!mounted ||
        _asking ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    final updates = widget.updates;
    if (updates._showing) {
      if (updates._state['open'] == true ||
          updates._state['announce'] == true) {
        unawaited(updates._send('seen'));
      }
      return;
    }
    if (updates._state['open'] == true) {
      unawaited(updates.show(context));
      return;
    }
    final version = updates._version;
    if (_current && version != null && updates._state['announce'] == true) {
      unawaited(_ask(updates, version));
    }
  }

  Future<void> _ask(AppUpdates updates, String version) async {
    _asking = true;
    unawaited(updates._send('seen'));
    final view = await showDialog<bool>(
      context: context,
      builder: (context) => GrDialog(
        title: context.l10n.updateAvailable(version),
        actions: [
          GrDialogAction(
            label: context.l10n.updateLater,
            onPressed: () => Navigator.pop(context, false),
          ),
          GrDialogAction.answer(
            label: context.l10n.updateTitle,
            onPressed: () => Navigator.pop(context, true),
          ),
        ],
      ),
    );
    _asking = false;
    if (mounted && (view ?? false)) await updates.show(context);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    widget.updates
      ..removeListener(_announce)
      .._detach();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _UpdateScreen extends StatelessWidget {
  const new({required this.updates});

  final AppUpdates updates;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.updateTitle)),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: updates,
          builder: (context, _) => ListView(
            padding: const EdgeInsets.symmetric(vertical: 16),
            children: [
              _ReleaseCard(updates: updates),
              const SizedBox(height: 20),
              GroupBox(
                children: [
                  GroupRow(
                    title: l10n.updateChecks,
                    subtitle: l10n.updateExplain,
                    trailing: Switch(
                      value: updates._checks,
                      onChanged: (v) => updates._configure(checks: v),
                    ),
                    onTap: () => updates._configure(checks: !updates._checks),
                  ),
                  GroupRow(
                    title: l10n.updateDownloads,
                    trailing: Switch(
                      value: updates._checks && updates._downloads,
                      onChanged: updates._checks
                          ? (v) => updates._configure(downloads: v)
                          : null,
                    ),
                    onTap: updates._checks
                        ? () =>
                              updates._configure(downloads: !updates._downloads)
                        : null,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ReleaseCard extends StatelessWidget {
  const new({required this.updates});

  final AppUpdates updates;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = GrColors.of(context);
    final version = updates._version;
    final state = updates._state;
    final action = updates._action;
    final status = switch (action) {
      'CHECK' => l10n.updateChecking,
      'DOWNLOAD' => l10n.updateDownloading,
      'VERIFY' => l10n.updateVerifying,
      _ when updates._ready => l10n.updateReady,
      _ when state['current'] == true && state['error'] == null =>
        l10n.updateCurrent,
      _ => null,
    };
    final error = switch (state['error']) {
      'CHECK' => l10n.updateFailed,
      'DOWNLOAD' => l10n.updateDownloadFailed,
      'INVALID' || 'VERIFY' => l10n.updateInvalid,
      'PERMISSION' => l10n.updatePermission,
      'INSTALL' => l10n.updateInstallFailed,
      _ => null,
    };
    final progress = state['percent'] as int?;
    return GroupBox(
      children: [
        Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              if (version != null) ...[
                Text(
                  l10n.updateAvailable(version),
                  style: const TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  formatBytes(context, state['size']! as int),
                  style: TextStyle(color: colors.t2),
                ),
              ],
              if (status != null) Text(status),
              if (action != null)
                LinearProgressIndicator(
                  value: progress == null ? null : progress / 100,
                ),
              if (error != null)
                Text(error, style: TextStyle(color: colors.danger)),
              if (action == null && version != null)
                FilledButton(
                  onPressed: () => unawaited(
                    updates._send(updates._ready ? 'install' : 'download'),
                  ),
                  child: Text(
                    updates._ready ? l10n.updateInstall : l10n.updateDownload,
                  ),
                ),
              OutlinedButton(
                onPressed: action == null
                    ? () => unawaited(updates._send('check'))
                    : null,
                child: Text(l10n.updateCheck),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
