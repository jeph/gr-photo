import 'dart:async';

import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/looks/domain/looks_model.dart';
import 'package:grphoto/src/looks/domain/saved_look.dart';
import 'package:grphoto/src/looks/presentation/look_spec.dart';
import 'package:grphoto/src/looks/presentation/look_widgets.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/skeleton.dart';
import 'package:material_ui/material_ui.dart';

/// Takes a saved look dropped on Custom slot [number], while it can be loaded
/// there, and loads it once the user agrees ([confirmAndLoad]).
class LookSlotTarget extends StatelessWidget {
  const new({
    required this.model,
    required this.number,
    required this.builder,
    super.key,
  });

  final LooksModel model;
  final int number;
  final Widget Function(BuildContext context, {required bool draggedOver})
  builder;

  @override
  Widget build(BuildContext context) => DragTarget<SavedLook>(
    onWillAcceptWithDetails: (drag) {
      final look = drag.data.look;
      return model.slots != null && look != null && model.canLoad(look);
    },
    onAcceptWithDetails: (drag) {
      final look = drag.data.look;
      if (look == null) return;
      unawaited(
        confirmAndLoad(
          context,
          model,
          name: drag.data.name,
          look: look,
          number: number,
        ),
      );
    },
    builder: (context, candidates, _) =>
        builder(context, draggedOver: candidates.isNotEmpty),
  );
}

/// The picture of what Custom slot [number] holds under the slot's tag: the
/// photo of the saved look in it or its base image's swatch, a skeleton until
/// the slots are read, and a spinner while a look is loaded into it.
class LookSlotPicture extends StatelessWidget {
  const new({
    required this.model,
    required this.number,
    required this.slot,
    super.key,
  });

  final LooksModel model;
  final int number;
  final LookSlot? slot;

  @override
  Widget build(BuildContext context) {
    final slot = this.slot;
    final saved = slot == null ? null : model.savedLookIn(slot);
    return Stack(
      fit: StackFit.expand,
      children: [
        if (slot == null)
          const Skeleton(child: SkeletonBox(radius: 0))
        else
          LookThumb(
            photo: saved == null ? null : model.store.photoOf(saved),
            orientation: saved?.photoOrientation,
            look: slot.look,
          ),
        Positioned(
          left: 7,
          top: 7,
          child: PhotoTag(context.l10n.looksSlotShort(number)),
        ),
        if (model.loading == number)
          const Center(
            child: SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: Colors.white,
              ),
            ),
          ),
      ],
    );
  }
}

/// What a Custom slot holds, in words, or a skeleton of them until the
/// camera's slots are read. [withAdjustments], in larger type, also says what
/// the look adjusts.
class LookSlotCaption extends StatelessWidget {
  const new({required this.slot, required this.withAdjustments, super.key});

  final LookSlot? slot;
  final bool withAdjustments;

  static const _adjustmentsSize = 12.0;
  static const _aboveAdjustments = 4.0;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    final slot = this.slot;
    final nameSize = withAdjustments ? 14.5 : 12.5;
    final baseSize = withAdjustments ? 12.5 : 11.0;
    if (slot == null) {
      return Skeleton(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SkeletonLine(width: 64, fontSize: nameSize),
            const SizedBox(height: 1),
            SkeletonLine(width: 44, fontSize: baseSize),
            if (withAdjustments) ...[
              const SizedBox(height: _aboveAdjustments),
              const SkeletonLine(width: 120, fontSize: _adjustmentsSize),
            ],
          ],
        ),
      );
    }
    final look = slot.look;
    final adjustments = !withAdjustments || look == null
        ? ''
        : lookSummary(l10n, look, withBase: false);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          slot.name.isEmpty ? l10n.looksSlotUnnamed : slot.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: nameSize, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 1),
        Text(
          look == null ? l10n.looksUnreadable : lookBaseLabel(l10n, look),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: baseSize,
            fontWeight: FontWeight.w500,
            color: c.t2,
          ),
        ),
        if (adjustments.isNotEmpty) ...[
          const SizedBox(height: _aboveAdjustments),
          Text(
            adjustments,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: _adjustmentsSize, color: c.t3),
          ),
        ],
      ],
    );
  }
}

/// Why the camera's Custom slots cannot be shown
/// ([LooksModel.slotsUnavailable]), with a way to read them again where that
/// can help.
class SlotsUnavailableNote extends StatelessWidget {
  const new({required this.model, super.key});

  final LooksModel model;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final text = slotsUnavailableText(l10n, model);
    if (model.state == SlotsState.needsFirmware) return _SlotsNote(text: text);
    return _SlotsNote(
      text: text,
      action: TextButton(
        key: const Key('looks-retry'),
        onPressed: model.retry,
        child: Text(l10n.looksTryAgain),
      ),
    );
  }
}

/// Why the camera's Custom slots cannot be shown
/// ([LooksModel.slotsUnavailable]).
String slotsUnavailableText(AppLocalizations l10n, LooksModel model) {
  if (model.state == SlotsState.needsFirmware) {
    return l10n.looksSlotsNeedFirmware(model.slotsFirmware!);
  }
  final code = model.failureCode;
  return code == null
      ? l10n.looksSlotsFailed
      : l10n.looksSlotsFailedWithCode(code);
}

class _SlotsNote extends StatelessWidget {
  const new({required this.text, this.action});

  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
      decoration: BoxDecoration(
        color: c.s1,
        borderRadius: BorderRadius.circular(GrRadii.md),
        border: Border.all(color: c.line),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(text, style: TextStyle(fontSize: 13.5, color: c.t2)),
          ),
          ?action,
        ],
      ),
    );
  }
}
