import 'dart:async';

import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/connection/domain/camera_tab.dart';
import 'package:grphoto/src/connection/domain/connection_controller.dart';
import 'package:grphoto/src/looks/domain/look_draft.dart';
import 'package:grphoto/src/looks/domain/looks_model.dart';
import 'package:grphoto/src/looks/presentation/desktop_look_cards.dart';
import 'package:grphoto/src/looks/presentation/desktop_look_editor.dart';
import 'package:grphoto/src/looks/presentation/desktop_look_load.dart';
import 'package:grphoto/src/looks/presentation/look_slots.dart';
import 'package:grphoto/src/looks/presentation/look_widgets.dart';
import 'package:grphoto/src/looks/presentation/looks_filter.dart';
import 'package:grphoto/src/navigation/domain/desktop_navigation.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_button.dart';
import 'package:grphoto/src/shared/widgets/desktop_card.dart';
import 'package:grphoto/src/shared/widgets/desktop_chip.dart';
import 'package:grphoto/src/shared/widgets/desktop_menu.dart';
import 'package:grphoto/src/shared/widgets/desktop_scaffold.dart';
import 'package:material_ui/material_ui.dart';

/// Looks in the desktop window: the camera's Custom slots, when its model has
/// them, above the looks saved on the computer. A look is loaded by dragging
/// it onto a slot, or from its menu. The editor ([DesktopLookEditor]) takes
/// the page's place.
class DesktopLooksPage extends StatefulWidget {
  const new({super.key});

  @override
  State<DesktopLooksPage> createState() => _DesktopLooksPageState();
}

class _DesktopLooksPageState extends State<DesktopLooksPage> {
  static const double _margin = 20;
  static const double _gap = 12;

  late final DesktopNavigation _navigation = Provided.of(context);
  late final ConnectionController _connection = Provided.of(context);
  late bool _hasSlots = _connection.tabs.contains(CameraTab.looks);
  late LooksModel _model = _createModel();
  late StreamSubscription<LoadRefusal> _refusals;
  LooksFilter _filter = LooksFilter.all;

  /// What the editor was opened with; null while it is closed.
  LookToEdit? _editing;

  @override
  void initState() {
    super.initState();
    _refusals = _listenForRefusals();
    _navigation.addListener(_onNavigation);
    _connection.addListener(_onConnection);
    _onNavigation();
  }

  /// The saved looks are what the page is for: only what the user presses
  /// turns the camera on.
  LooksModel _createModel() => _hasSlots
      ? LooksModel.camera(
          connection: _connection,
          store: Provided.of(context),
          turnsOn: false,
        )
      : LooksModel.phone(store: Provided.of(context));

  StreamSubscription<LoadRefusal> _listenForRefusals() =>
      _model.refusals.listen((refusal) {
        if (mounted) showLoadRefusal(context, refusal);
      });

  void _onNavigation() {
    final shown = _navigation.page == DesktopPage.looks;
    if (_hasSlots) _model.turnsOn = shown && _navigation.cameraAsked;
    _model.visible = shown;
  }

  /// A camera of another kind was chosen.
  void _onConnection() {
    final hasSlots = _connection.tabs.contains(CameraTab.looks);
    if (hasSlots == _hasSlots) return;
    final old = _model;
    unawaited(_refusals.cancel());
    setState(() {
      _hasSlots = hasSlots;
      _model = _createModel();
    });
    _refusals = _listenForRefusals();
    _onNavigation();
    WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
  }

  @override
  void dispose() {
    _navigation.removeListener(_onNavigation);
    _connection.removeListener(_onConnection);
    unawaited(_refusals.cancel());
    _model.dispose();
    super.dispose();
  }

  void _edit(LookToEdit start) => setState(() => _editing = start);

  @override
  Widget build(BuildContext context) {
    final editing = _editing;
    if (editing != null) {
      return DesktopLookEditor(
        key: ObjectKey(editing),
        model: _model,
        start: editing,
        onClose: () {
          if (mounted) setState(() => _editing = null);
        },
      );
    }
    final l10n = context.l10n;
    return ListenableBuilder(
      listenable: Listenable.merge([_model, _connection, _navigation]),
      builder: (context, _) => DesktopScaffold(
        title: l10n.looksTitle,
        tools: _filters(context),
        actions: [
          DesktopButton.primary(
            key: const Key('looks-new'),
            icon: Icons.add_rounded,
            label: l10n.looksNew,
            onPressed: () => _edit(newLook(l10n, _model)),
          ),
        ],
        body: _body(context),
      ),
    );
  }

  List<Widget> _filters(BuildContext context) {
    final l10n = context.l10n;
    if (isNarrowDesktop(context)) {
      return [
        DesktopMenu<LooksFilter>(
          values: LooksFilter.values,
          selected: _filter,
          labelOf: (filter) => filter.label(l10n),
          onSelected: (filter) => setState(() => _filter = filter),
          builder: (context, open) => DesktopChip(
            key: const Key('looks-filters'),
            label: _filter.label(l10n),
            opensMenu: true,
            onPressed: open,
          ),
        ),
      ];
    }
    return [
      for (final filter in LooksFilter.values)
        DesktopChip(
          key: ValueKey('looks-chip:${filter.name}'),
          label: filter.label(l10n),
          count: filter == LooksFilter.all ? _model.store.looks.length : null,
          selected: filter == _filter,
          onPressed: () => setState(() => _filter = filter),
        ),
    ];
  }

  /// The slots stay above the looks, which scroll, so there is always one to
  /// drag onto.
  Widget _body(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (_hasSlots)
        Padding(
          padding: const EdgeInsets.fromLTRB(_margin, _margin, _margin, 0),
          child: _camera(context),
        ),
      Expanded(
        child: CustomScrollView(
          // Where it was when the editor closes.
          key: const PageStorageKey('desktop-looks'),
          slivers: _savedLooks(context, canDrag: _model.slots != null),
        ),
      ),
    ],
  );

  Widget _camera(BuildContext context) =>
      _model.slots != null || _model.state != SlotsState.idle
      ? _slots(context)
      : DesktopLooksCameraBar(
          model: _model,
          connection: _connection,
          onDrop: _loadDropped,
        );

  /// With the page's own context: the slots take the bar's place meanwhile.
  void _loadDropped(String name, Look look) => unawaited(
    loadLookByAsking(context, _model, name: name, look: look, connect: true),
  );

  Widget _slots(BuildContext context) {
    final l10n = context.l10n;
    if (_model.slotsUnavailable) {
      return DesktopCard(
        label: l10n.looksOnCamera,
        children: [
          DesktopRow(
            title: slotsUnavailableText(l10n, _model),
            trailing: [
              if (_model.state == SlotsState.failed)
                DesktopButton(
                  key: const Key('looks-retry'),
                  size: DesktopButtonSize.small,
                  label: l10n.looksTryAgain,
                  onPressed: _model.retry,
                ),
              // It may have been updated since.
              if (_model.state == SlotsState.needsFirmware &&
                  _connection.needsConnect(wifi: false))
                DesktopButton(
                  key: const Key('looks-connect'),
                  size: DesktopButtonSize.small,
                  label: l10n.camerasConnect,
                  onPressed: _navigation.connect,
                ),
            ],
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          spacing: 16,
          children: [
            Flexible(child: DesktopLabel(l10n.looksOnCamera)),
            DesktopTextButton(
              key: const Key('looks-disconnect'),
              label: l10n.connectionSheetDisconnect,
              onPressed: _navigation.disconnect,
            ),
          ],
        ),
        Row(
          spacing: _gap,
          children: [
            for (var n = 1; n <= 3; n++)
              Expanded(
                child: DesktopSlotCard(model: _model, number: n, onEdit: _edit),
              ),
          ],
        ),
      ],
    );
  }

  List<Widget> _savedLooks(BuildContext context, {required bool canDrag}) {
    final l10n = context.l10n;
    final c = GrColors.of(context);
    final all = _model.store.looks;
    final shown = [
      for (final look in all)
        if (_filter.shows(look)) look,
    ];
    return [
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(_margin, _margin, _margin, 0),
        sliver: SliverToBoxAdapter(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 16,
            children: [
              DesktopLabel(l10n.looksOnThisMac),
              if (canDrag && shown.isNotEmpty)
                Expanded(
                  child: Text(
                    l10n.looksDragOntoSlots,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                    style: TextStyle(fontSize: 12, color: c.t2),
                  ),
                ),
            ],
          ),
        ),
      ),
      if (shown.isEmpty)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.all(_margin * 2),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Text(
                  all.isEmpty
                      ? l10n.looksEmptyDesktop
                      : l10n.looksEmptyFiltered,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: c.t2),
                ),
              ),
            ),
          ),
        )
      else
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(_margin, 0, _margin, _margin),
          sliver: SliverLayoutBuilder(
            builder: (context, box) {
              final across = box.crossAxisExtent;
              final columns =
                  ((across + _gap) / (DesktopLookCard.leastWidth + _gap))
                      .floor()
                      .clamp(1, 1000);
              final width = (across - (columns - 1) * _gap) / columns;
              return SliverGrid.builder(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  crossAxisSpacing: _gap,
                  mainAxisSpacing: _gap,
                  mainAxisExtent: DesktopLookCard.height(context, width),
                ),
                itemCount: shown.length,
                itemBuilder: (context, i) => DesktopLookCard(
                  key: ValueKey('look:${shown[i].id}'),
                  model: _model,
                  saved: shown[i],
                  onEdit: _edit,
                ),
              );
            },
          ),
        ),
    ];
  }
}
