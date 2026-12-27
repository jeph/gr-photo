import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/looks/domain/look_draft.dart';
import 'package:grphoto/src/looks/domain/looks_model.dart';
import 'package:grphoto/src/looks/domain/saved_look.dart';
import 'package:grphoto/src/looks/presentation/look_slots.dart';
import 'package:grphoto/src/looks/presentation/look_spec.dart';
import 'package:grphoto/src/looks/presentation/look_widgets.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_button.dart';
import 'package:grphoto/src/shared/widgets/desktop_menu.dart';
import 'package:grphoto/src/shared/widgets/desktop_pressable.dart';
import 'package:material_ui/material_ui.dart';

/// Of a camera's photos, and so of the pictures on the cards.
const double _photoShape = 3 / 2;

const double _baseSize = 12;
const double _lineHeight = 1.4;

BoxDecoration _cardDecoration(GrColors c, {required bool hovered}) =>
    BoxDecoration(
      color: hovered ? c.s2 : c.s1,
      borderRadius: BorderRadius.circular(GrRadii.md),
      border: Border.all(color: hovered ? c.line2 : c.line),
    );

/// A Custom slot of the camera: a saved look dropped on it is loaded into it,
/// and a click opens what it holds.
class DesktopSlotCard extends StatelessWidget {
  const new({
    required this.model,
    required this.number,
    required this.onEdit,
    super.key,
  });

  final LooksModel model;
  final int number;
  final ValueChanged<LookToEdit> onEdit;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final slot = model.slots?[number - 1];
    final start = slot == null
        ? null
        : LookToEdit.inSlot(
            model,
            slot,
            slotName: context.l10n.looksSlotShort(number),
          );
    return LookSlotTarget(
      model: model,
      number: number,
      builder: (context, {required draggedOver}) => CustomPaint(
        foregroundPainter: draggedOver ? _DropOutline(c.accent) : null,
        child: Semantics(
          label: context.l10n.looksSlotLabel(number),
          child: DesktopPressable(
            key: Key('looks-slot-$number'),
            radius: GrRadii.md,
            onPressed: start == null ? null : () => onEdit(start),
            builder: (context, press) => Container(
              clipBehavior: Clip.antiAlias,
              decoration: _cardDecoration(
                c,
                hovered: press.hovered || draggedOver,
              ),
              child: Row(
                children: [
                  Expanded(
                    flex: 44,
                    child: AspectRatio(
                      aspectRatio: _photoShape,
                      child: LookSlotPicture(
                        model: model,
                        number: number,
                        slot: slot,
                      ),
                    ),
                  ),
                  Expanded(
                    flex: 56,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: LookSlotCaption(
                        slot: slot,
                        withAdjustments: false,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Round a card that a dragged look would be dropped on.
class _DropOutline extends CustomPainter {
  const new(this.color);

  static const _gap = 4.0;
  static const _dash = 6.0;
  static const _space = 4.0;

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final outline = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          (Offset.zero & size).inflate(_gap),
          const Radius.circular(GrRadii.md + _gap),
        ),
      );
    final dashes = Path();
    for (final line in outline.computeMetrics()) {
      for (var at = 0.0; at < line.length; at += _dash + _space) {
        dashes.addPath(line.extractPath(at, at + _dash), Offset.zero);
      }
    }
    canvas.drawPath(
      dashes,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(_DropOutline old) => old.color != color;
}

/// A saved look: its picture, name, base image and the slots holding it. A
/// click opens it, and on a camera's page it can be dragged onto a slot. What
/// else can be done with it is in a menu, opened by its button or by a
/// secondary click.
class DesktopLookCard extends StatelessWidget {
  const new({
    required this.model,
    required this.saved,
    required this.onEdit,
    super.key,
  });

  /// The least width of a card; a row has as many as fit.
  static const double leastWidth = 190;

  static const double _nameSize = 13;
  static const _aroundText = EdgeInsetsDirectional.fromSTEB(12, 10, 12, 12);
  static const _menuInset = 4.0;

  final LooksModel model;
  final SavedLook saved;
  final ValueChanged<LookToEdit> onEdit;

  static double height(BuildContext context, double width) {
    final scaler = MediaQuery.textScalerOf(context);
    final text =
        scaler.scale(_nameSize) * _lineHeight +
        scaler.scale(_baseSize) * _lineHeight;
    // The border is inside the card.
    return ((width - 2) / _photoShape + text + _aroundText.vertical + 2)
        .ceilToDouble();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final look = saved.look;
    final photo = model.store.photoOf(saved);
    final card = _card(context, look, photo);
    final actions = _actions(context, look);
    return DesktopActionMenu(
      actions: actions,
      onSecondaryClick: true,
      builder: (context, _) => Stack(
        fit: StackFit.expand,
        children: [
          if (model.onCamera && look != null)
            _CardDraggable(
              data: saved,
              feedback: FractionalTranslation(
                translation: const Offset(-.5, -.5),
                child: LookDragPicture(
                  photo: photo,
                  saved: saved,
                  size: const Size(120, 120 / _photoShape),
                ),
              ),
              childWhenDragging: Opacity(opacity: .4, child: card),
              child: card,
            )
          else
            card,
          PositionedDirectional(
            end: _menuInset,
            bottom: _menuInset,
            child: DesktopActionMenu(
              actions: actions,
              builder: (context, open) => DesktopIconButton(
                key: Key('look-menu:${saved.id}'),
                icon: Icons.more_horiz_rounded,
                tooltip: l10n.looksMore,
                onPressed: open,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _card(BuildContext context, Look? look, String? photo) {
    final c = GrColors.of(context);
    return DesktopPressable(
      radius: GrRadii.md,
      onPressed: look == null
          ? null
          : () {
              // That is a click for the menu.
              if (HardwareKeyboard.instance.isControlPressed) return;
              onEdit(LookToEdit.saved(saved, look));
            },
      builder: (context, press) => Container(
        clipBehavior: Clip.antiAlias,
        decoration: _cardDecoration(c, hovered: press.hovered),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: _photoShape,
              child: LookThumb(
                photo: photo,
                orientation: saved.photoOrientation,
                look: look,
                pixels: 640,
              ),
            ),
            Expanded(
              child: Padding(padding: _aroundText, child: _text(context, look)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _text(BuildContext context, Look? look) {
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          spacing: 6,
          children: [
            Expanded(
              child: Text(
                saved.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: _nameSize,
                  height: _lineHeight,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (model.onCamera)
              SavedLookTags(inSlots: model.slotsHolding(saved)),
          ],
        ),
        Padding(
          // Clear of the menu's button.
          padding: const EdgeInsetsDirectional.only(
            end: DesktopIconButton.size - 8,
          ),
          child: Text(
            look == null ? l10n.looksUnreadable : lookBaseLabel(l10n, look),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: _baseSize,
              height: _lineHeight,
              color: GrColors.of(context).t2,
            ),
          ),
        ),
      ],
    );
  }

  List<DesktopMenuAction> _actions(BuildContext context, Look? look) {
    final l10n = context.l10n;
    return [
      if (look != null) ...[
        DesktopMenuAction(
          key: const Key('look-edit'),
          label: l10n.looksEdit,
          onSelected: () => onEdit(LookToEdit.saved(saved, look)),
        ),
        if (model.onCamera)
          for (var n = 1; n <= 3; n++)
            DesktopMenuAction(
              key: Key('look-load-$n'),
              label: l10n.looksLoadInto(n),
              onSelected: model.canLoad(look)
                  ? () => unawaited(
                      confirmAndLoad(
                        context,
                        model,
                        name: saved.name,
                        look: look,
                        number: n,
                      ),
                    )
                  : null,
            ),
      ],
      DesktopMenuAction(
        key: const Key('look-rename'),
        label: l10n.looksRename,
        onSelected: () =>
            unawaited(renameSavedLook(context, model.store, saved)),
      ),
      DesktopMenuAction(
        key: const Key('look-delete'),
        label: l10n.looksDelete,
        danger: true,
        onSelected: () =>
            unawaited(confirmAndDelete(context, model.store, saved)),
      ),
    ];
  }
}

/// Drags a look by its card. Flutter takes a mouse's press for a drag once it
/// has moved a pixel, which a click often does too.
class _CardDraggable extends Draggable<SavedLook> {
  const new({
    required super.data,
    required super.feedback,
    required super.childWhenDragging,
    required super.child,
  }) : super(dragAnchorStrategy: pointerDragAnchorStrategy);

  @override
  MultiDragGestureRecognizer createRecognizer(
    GestureMultiDragStartCallback onStart,
  ) => _CardDragRecognizer()..onStart = onStart;
}

class _CardDragRecognizer extends MultiDragGestureRecognizer {
  new() : super(debugOwner: null);

  @override
  MultiDragPointerState createNewPointerState(PointerDownEvent event) =>
      _CardDragPointer(event.position, event.kind, gestureSettings);

  @override
  String get debugDescription => 'card drag';
}

class _CardDragPointer extends MultiDragPointerState {
  new(super.initialPosition, super.kind, super.gestureSettings);

  static const double _slop = 4;

  @override
  void checkForResolutionAfterMove() {
    if (pendingDelta!.distance > _slop) resolve(GestureDisposition.accepted);
  }

  @override
  void accepted(GestureMultiDragStartCallback starter) =>
      starter(initialPosition);
}
