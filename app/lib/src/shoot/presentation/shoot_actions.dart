import 'dart:async';

import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/library/presentation/viewer.dart';
import 'package:grphoto/src/shared/widgets/toast.dart';
import 'package:grphoto/src/shoot/domain/live_view_controller.dart';
import 'package:grphoto/src/shoot/domain/shoot_model.dart';
import 'package:grphoto/src/shoot/presentation/shoot_format.dart';
import 'package:material_ui/material_ui.dart';

/// Sets the camera's [key] to [value]; a toast says why when it stays as it
/// was.
Future<void> changeLiveSetting(
  BuildContext context,
  LiveViewController live,
  String key,
  String value,
) async {
  final refusal = await live.setSetting(key, value);
  if (refusal == null || !context.mounted) return;
  Toasts.of(context).failed(settingRefusalMessage(context.l10n, refusal));
}

/// Opens the pictures taken since live view was opened in the viewer, the
/// newest first. Live view stops under it ([LiveViewController.covered]).
Future<void> viewTakenShots(
  BuildContext context,
  LiveViewController live,
) async {
  final shots = live.taken;
  if (shots.isEmpty) return;
  live.covered = true;
  try {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ShotViewer(shots: shots, initialIndex: 0),
      ),
    );
  } finally {
    live.covered = false;
  }
}

/// Says in a toast what the camera did not carry out of what [model] asked
/// ([ShootModel.refusals]).
class ShootRefusalToasts extends StatefulWidget {
  const new({required this.model, required this.child, super.key});

  final ShootModel model;
  final Widget child;

  @override
  State<ShootRefusalToasts> createState() => _ShootRefusalToastsState();
}

class _ShootRefusalToastsState extends State<ShootRefusalToasts> {
  late final StreamSubscription<ShootRefusal> _refusals;

  @override
  void initState() {
    super.initState();
    _refusals = widget.model.refusals.listen(_sayRefused);
  }

  @override
  void dispose() {
    unawaited(_refusals.cancel());
    super.dispose();
  }

  void _sayRefused(ShootRefusal refusal) =>
      Toasts.of(context).failed(shootRefusalMessage(context.l10n, refusal));

  @override
  Widget build(BuildContext context) => widget.child;
}
