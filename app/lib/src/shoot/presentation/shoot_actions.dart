import 'dart:async';

import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/library/domain/shot.dart';
import 'package:grphoto/src/library/domain/shot_selection.dart';
import 'package:grphoto/src/library/presentation/desktop_shot_viewer.dart';
import 'package:grphoto/src/library/presentation/library_context.dart';
import 'package:grphoto/src/library/presentation/viewer.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/widgets/toast.dart';
import 'package:grphoto/src/shared/window/desktop_layout.dart';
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
/// newest first, at the one at [index] of them. Live view stops under it
/// ([LiveViewController.covered]).
Future<void> viewTakenShots(
  BuildContext context,
  LiveViewController live, {
  required int index,
}) async {
  final shots = live.taken;
  if (shots.isEmpty) return;
  live.covered = true;
  try {
    if (usesDesktopLayout) {
      await _viewInWindow(context, shots, index);
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ShotViewer(shots: shots, initialIndex: index),
      ),
    );
  } finally {
    live.covered = false;
  }
}

/// The desktop's viewer goes through a selection, here of [shots] alone. A
/// shot that leaves the camera meanwhile leaves it.
Future<void> _viewInWindow(
  BuildContext context,
  List<Shot> shots,
  int index,
) async {
  final library = Provided.of<LibraryContext>(context).model;
  final selection = ShotSelection()
    ..follow(shots)
    ..select(shots[index].key);
  // A shot just taken may not be in the listing yet.
  final listed = <String>{};
  List<Shot>? followed;
  void follow() {
    final listing = library.shots;
    if (listing == null || identical(listing, followed)) return;
    followed = listing;
    final now = {for (final s in listing) s.key: s};
    listed.addAll(selection.shots.map((s) => s.key).where(now.containsKey));
    selection.follow([
      for (final s in selection.shots)
        if (now[s.key] case final current?)
          current
        else if (!listed.contains(s.key))
          s,
    ]);
    // The next one shows when the one before it is deleted.
    final current = selection.current;
    if (current != null) selection.select(current.key);
  }

  library.addListener(follow);
  follow();
  try {
    await DesktopShotViewer.open(context, selection);
  } finally {
    library.removeListener(follow);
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
