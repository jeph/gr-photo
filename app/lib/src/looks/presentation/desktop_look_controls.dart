import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/looks/presentation/look_spec.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_button.dart';
import 'package:grphoto/src/shared/widgets/desktop_card.dart';
import 'package:grphoto/src/shared/widgets/desktop_menu.dart';
import 'package:grphoto/src/shared/widgets/desktop_pressable.dart';
import 'package:grphoto/src/shared/widgets/desktop_slider.dart';
import 'package:material_ui/material_ui.dart';

/// A look's base image, between arrows to the one before and the one after in
/// [bases]; its name opens a menu of them all. [selected] is null, or not one
/// of [bases], for a base the camera does not offer or GR Photo does not
/// know, which then has a [name] but no place.
class DesktopLookBase extends StatelessWidget {
  const new({
    required this.name,
    required this.bases,
    required this.selected,
    required this.onSelect,
    super.key,
  });

  final String name;
  final List<LookBase> bases;
  final LookBase? selected;
  final ValueChanged<LookBase> onSelect;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final selected = this.selected;
    final index = selected == null ? -1 : bases.indexOf(selected);
    Widget arrow(IconData icon, String tooltip, int to, Key key) =>
        DesktopIconButton(
          key: key,
          icon: icon,
          tooltip: tooltip,
          onPressed: to >= 0 && to < bases.length
              ? () => onSelect(bases[to])
              : null,
        );
    return DesktopCard(
      children: [
        Padding(
          padding: const EdgeInsets.all(6),
          child: Row(
            spacing: 4,
            children: [
              arrow(
                Icons.chevron_left_rounded,
                l10n.looksBasePrevious,
                index - 1,
                const Key('look-base-previous'),
              ),
              Expanded(child: _nameAndMenu(context, index)),
              arrow(
                Icons.chevron_right_rounded,
                l10n.looksBaseNext,
                index + 1,
                const Key('look-base-next'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// [index] is the place of [selected] in [bases], or -1.
  Widget _nameAndMenu(BuildContext context, int index) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    return DesktopMenu<LookBase>(
      values: bases,
      selected: index < 0 ? null : selected,
      labelOf: (base) => baseLabel(l10n, base),
      onSelected: onSelect,
      builder: (context, open) => Semantics(
        label: l10n.looksBaseImage,
        child: DesktopPressable(
          key: const Key('look-base-name'),
          onPressed: open,
          builder: (context, press) => Container(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            decoration: BoxDecoration(
              color: press.hovered ? c.s3 : null,
              borderRadius: BorderRadius.circular(9),
            ),
            child: Column(
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                if (index >= 0)
                  Text(
                    l10n.looksBasePosition(index + 1, bases.length),
                    style: GrFonts.monoStyle(context, size: 11, color: c.t3),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The parameters of one `LookGroup` under its name.
class DesktopLookGroup extends StatelessWidget {
  const new({required this.label, required this.children, super.key});

  final String label;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [DesktopLabel(label), ...children],
  );
}

/// One parameter of a look: a slider for a signed adjustment, a menu for a
/// choice, or just the value when its range is not known and it stays as the
/// camera set it. A double click on a slider or its name puts it back to
/// where a new look has it.
class DesktopLookParameter extends StatelessWidget {
  const new({
    required this.parameter,
    required this.base,
    required this.value,
    required this.onChanged,
    super.key,
  });

  final LookParameter parameter;

  /// The look's base image, which decides the values on offer.
  final LookBase? base;
  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    final name = parameterLabel(l10n, parameter);
    final range = lookRange(parameter, base);
    if (range != null && range.kind == LookValueKind.choice) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: DesktopCard(
          children: [
            DesktopOptionRow<int>(
              title: name,
              values: range.values,
              selected: value,
              labelOf: (v) => valueLabel(l10n, parameter, v),
              onSelected: onChanged,
            ),
          ],
        ),
      );
    }
    final body = Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 3,
        children: [
          ExcludeSemantics(
            // The slider says both.
            excluding: range != null,
            child: Row(
              spacing: 8,
              children: [
                Expanded(child: Text(name)),
                Text(
                  valueLabel(l10n, parameter, value),
                  style: GrFonts.monoStyle(context, color: c.t2),
                ),
              ],
            ),
          ),
          if (range == null)
            Text(
              l10n.looksParamFixed,
              style: TextStyle(fontSize: 12, color: c.t3),
            )
          else
            DesktopSlider(
              label: name,
              value: value.toDouble(),
              min: range.min.toDouble(),
              max: range.max.toDouble(),
              divisions: range.max - range.min,
              origin: range.initial.toDouble(),
              valueLabel: (v) => valueLabel(l10n, parameter, v.round()),
              onChanged: (v) {
                if (v.round() != value) onChanged(v.round());
              },
            ),
        ],
      ),
    );
    if (range == null) return body;
    return _DoubleClick(
      onDoubleClick: () => onChanged(range.initial),
      child: body,
    );
  }
}

/// Runs [onDoubleClick] after a second click on [child], which gets every
/// click at once: a gesture for double taps would hold a slider's first one
/// back to see whether another follows.
class _DoubleClick extends StatefulWidget {
  const new({required this.onDoubleClick, required this.child});

  final VoidCallback onDoubleClick;
  final Widget child;

  @override
  State<_DoubleClick> createState() => _DoubleClickState();
}

class _DoubleClickState extends State<_DoubleClick> {
  /// Where and when the pointer went down last.
  PointerDownEvent? _last;
  bool _second = false;

  void _onDown(PointerDownEvent event) {
    final last = _last;
    _second =
        last != null &&
        event.timeStamp - last.timeStamp < kDoubleTapTimeout &&
        (event.position - last.position).distance < kDoubleTapSlop / 4;
    _last = _second ? null : event;
  }

  void _onUp(PointerUpEvent event) {
    if (!_second) return;
    _second = false;
    // The slider takes the click after this.
    scheduleMicrotask(() {
      if (mounted) widget.onDoubleClick();
    });
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.opaque,
    onPointerDown: _onDown,
    onPointerMove: (event) {
      // A drag of the slider is not a click.
      if (event.delta != Offset.zero) _second = false;
    },
    onPointerUp: _onUp,
    child: widget.child,
  );
}
