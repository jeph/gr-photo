import 'dart:async';

import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/shared/widgets/gr_dialog.dart';
import 'package:grphoto/src/updates/domain/app_updates.dart';
import 'package:grphoto/src/updates/presentation/update_screen.dart';
import 'package:material_ui/material_ui.dart';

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
      ..attach()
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
    widget.updates.resume(
      title: language.updateTitle,
      message: language.updateAvailable('{version}'),
    );
  }

  void _announce() {
    if (!mounted ||
        _asking ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    final updates = widget.updates;
    final status = updates.status;
    if (updates.showing) {
      if (status.open || status.announce) updates.seen();
      return;
    }
    if (status.open) {
      unawaited(updates.show(context));
      return;
    }
    final version = status.version;
    if (_current && version != null && status.announce) {
      unawaited(_ask(updates, version));
    }
  }

  Future<void> _ask(AppUpdates updates, String version) async {
    _asking = true;
    updates.seen();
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
      ..detach();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
