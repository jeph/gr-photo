import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/looks/domain/look_draft.dart';
import 'package:grphoto/src/looks/domain/looks_model.dart';
import 'package:grphoto/src/looks/presentation/look_base_stepper.dart';
import 'package:grphoto/src/looks/presentation/look_compare.dart';
import 'package:grphoto/src/looks/presentation/look_parameter_row.dart';
import 'package:grphoto/src/looks/presentation/look_preview_photos.dart';
import 'package:grphoto/src/looks/presentation/look_spec.dart';
import 'package:grphoto/src/looks/presentation/look_widgets.dart';
import 'package:grphoto/src/navigation/presentation/camera_top_bar.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/gr_segmented.dart';
import 'package:grphoto/src/shared/widgets/pressable.dart';
import 'package:grphoto/src/shared/widgets/toast.dart';
import 'package:grphoto/src/shared/widgets/window_layout.dart';
import 'package:material_ui/material_ui.dart';

Future<void> openLookEditor(
  BuildContext context, {
  required LooksModel model,
  required LookToEdit start,
}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) => LookEditor(model: model, start: start),
  ),
);

/// The look editor: a preview of the look on a photo ([LookCompare]), the
/// base image ([LookBaseStepper]) and its parameters, then Save and, when it
/// was opened from a Custom slot, Load into that slot.
///
/// The photos to preview on are in a strip under the picture, or down its
/// side in a window that is short and wide \[design\]. The preview sits above
/// the controls, beside them where the screen is wider than it is tall, and
/// scrolls with them where it is too short for both \[design\]. On a foldable
/// each has one side of an upright fold, and half-open on a table the picture
/// has the upright half and everything else the flat one \[design\]. Full
/// screen adds only the choices of photo and comparison to the preview, and a
/// tap on its pictures is the comparison's own there and in its place
/// \[design\].
///
/// In a window with a [VerticalBar] the way back and the menu stand in that
/// ([BarColumn]) and the bar across the top is the look's name alone, over the
/// preview's page only where the fold divides the window \[design\].
class LookEditor extends StatefulWidget {
  const new({required this.model, required this.start, super.key});

  final LooksModel model;
  final LookToEdit start;

  @override
  State<LookEditor> createState() => _LookEditorState();
}

enum _EditorAction { rename, load1, load2, load3, delete }

class _LookEditorState extends State<LookEditor>
    with SingleTickerProviderStateMixin {
  late final LookDraft _draft = LookDraft(widget.model, widget.start);
  LookGroup? _group;

  /// 0 with the preview in its place in the editor, 1 with the whole screen.
  /// The editor is rebuilt when it sets off and when it arrives, which is when
  /// the preview changes parents.
  late final AnimationController _expansion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 300),
  )..addStatusListener((_) => setState(() {}));

  @override
  void dispose() {
    if (_fullscreen) _showSystemBars();
    _expansion.dispose();
    _draft.dispose();
    super.dispose();
  }

  void _enterFullscreen() {
    if (_fullscreen) return;
    setState(() => _fullscreen = true);
    _expand(to: 1);
    unawaited(
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky),
    );
  }

  void _leaveFullscreen() {
    if (!_fullscreen) return;
    setState(() => _fullscreen = false);
    _expand(to: 0);
    _showSystemBars();
  }

  /// Runs [_expansion], at once where the phone asks for less motion.
  void _expand({required double to}) {
    if (MediaQuery.disableAnimationsOf(context)) {
      _expansion.value = to;
    } else if (to == 0) {
      _expansion.reverse();
    } else {
      _expansion.forward();
    }
  }

  void _showSystemBars() =>
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));

  LooksModel get _model => widget.model;

  late final PreviewPhotos _photos = PreviewPhotos.of(
    _model,
    widget.start.saved,
  );

  /// Which of [_photos] the user picked; null while the editor chooses
  /// ([PreviewPhotos.shown]).
  int? _picked;

  LookCompareMode _mode = LookCompareMode.slide;

  /// The preview has the whole screen or is on its way there: the system's
  /// bars are hidden, and Back brings the editor back before it closes it.
  bool _fullscreen = false;

  /// These keep the state of the preview and the controls when they change
  /// places or parents.
  final GlobalKey _previewKey = GlobalKey();
  final GlobalKey _controlsKey = GlobalKey();

  /// Keeps the picture's state when the photos move from under it.
  final GlobalKey _paneKey = GlobalKey();

  /// The preview's place in the editor and the box the editor fills, for
  /// [_placeOnScreen].
  final GlobalKey _placeKey = GlobalKey();
  final GlobalKey _stageKey = GlobalKey();

  Future<void> _load(int number) => confirmAndLoad(
    context,
    _model,
    name: _draft.name,
    look: _draft.look,
    number: number,
  );

  Future<void> _save() => saveLook(context, _draft);

  Future<void> _pickBase() async {
    final picked = await showLookBaseList(
      context,
      bases: _draft.bases,
      selected: _draft.look.base,
    );
    if (picked != null && mounted) _draft.setBase(picked);
  }

  Future<void> _act(_EditorAction action) async {
    switch (action) {
      case _EditorAction.rename:
        final name = await askLookName(context, initial: _draft.name);
        if (name != null && mounted) _draft.rename(name);
      case _EditorAction.load1:
        await _load(1);
      case _EditorAction.load2:
        await _load(2);
      case _EditorAction.load3:
        await _load(3);
      case _EditorAction.delete:
        final saved = _draft.saved;
        if (saved == null) return;
        final deleted = await confirmAndDelete(context, _model.store, saved);
        if (deleted && mounted) Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_model, _draft]),
    builder: (context, _) {
      final canLoad = _draft.canLoad;
      final table = _tableFold(context);
      final book = table == null
          ? WindowFold.book(context, leastPage: _narrowestControls)
          : null;
      final inPlace = _expansion.isDismissed;
      final buttonsInBar = VerticalBar.of(context) != null;
      final nameOnPreviewPage = buttonsInBar && book != null;
      // The same under either parent, so that it keeps its state when it
      // moves between them.
      final preview = KeyedSubtree(
        key: _previewKey,
        child: Builder(
          builder: (context) => _preview(
            context,
            pictureAlone: table != null,
            // On its way to the whole screen and there, the picture gets
            // all the room the photos can spare.
            photosInGrid: book != null && inPlace,
          ),
        ),
      );
      return PopScope(
        canPop: !_fullscreen,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _leaveFullscreen();
        },
        child: Stack(
          key: _stageKey,
          fit: StackFit.expand,
          children: [
            // Keeps the editor's state, its scroll offset above all, under a
            // preview that has the whole screen.
            Offstage(
              offstage: _expansion.isCompleted,
              child: BarColumn(
                buttons: [
                  _backInBar(context),
                  _menu(context, canLoad: canLoad, round: true),
                ],
                child: Scaffold(
                  key: const Key('look-editor'),
                  appBar: nameOnPreviewPage
                      ? null
                      : buttonsInBar
                      ? _nameBar(context)
                      : _bar(context, canLoad: canLoad),
                  body: SafeArea(
                    // Under a bar across the top this is no inset: the bar
                    // has taken it.
                    bottom: false,
                    child: LayoutBuilder(
                      builder: (context, box) => _layout(
                        context,
                        box,
                        // Its place keeps its size while it is away.
                        preview: KeyedSubtree(
                          key: _placeKey,
                          child: inPlace ? preview : const SizedBox.expand(),
                        ),
                        canLoad: canLoad,
                        table: table,
                        book: book,
                        nameOverPreview: nameOnPreviewPage
                            ? _nameBar(context)
                            : null,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (!inPlace) _expanding(context, preview, table: table?.fold),
          ],
        ),
      );
    },
  );

  /// [preview] between its place in the editor and the whole screen, on black
  /// that covers the editor as it grows \[design\]. On a foldable half-open on
  /// a [table] the picture has the upright half and the photos to pick from
  /// the flat one.
  Widget _expanding(
    BuildContext context,
    Widget preview, {
    required Rect? table,
  }) {
    final app = Theme.of(context);
    // The app's theme when it is a dark one, as on the live view page.
    final dark = app.brightness == Brightness.dark
        ? app
        : grTheme(GrColors.dark);
    final insets = MediaQuery.paddingOf(context);
    return AnimatedBuilder(
      animation: _expansion,
      // Laid out after the editor, so the preview's place is where this
      // frame has it: it moves when the system's bars come and go.
      builder: (context, _) => LayoutBuilder(
        builder: (context, box) {
          final grown = Curves.easeInOutCubic.transform(_expansion.value);
          final window = Offset.zero & box.biggest;
          final whole = table == null
              ? insets
                    .copyWith(bottom: math.max(insets.bottom, 12))
                    .deflateRect(window)
              : Rect.fromLTRB(
                  insets.left,
                  insets.top,
                  window.right - insets.right,
                  table.top,
                );
          return Theme(
            data: grown < .5 ? app : dark,
            child: Material(
              color: Colors.black.withValues(alpha: grown),
              child: Stack(
                children: [
                  Positioned.fromRect(
                    rect: Rect.lerp(_placeOnScreen() ?? whole, whole, grown)!,
                    child: preview,
                  ),
                  if (table != null)
                    Positioned(
                      left: insets.left,
                      right: insets.right,
                      top: table.bottom,
                      child: Opacity(
                        opacity: grown,
                        child: Builder(builder: _photoChoice),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  /// Where on the screen the preview's place in the editor is; null until
  /// the editor has been laid out.
  Rect? _placeOnScreen() {
    final place = _placeKey.currentContext?.findRenderObject();
    final stage = _stageKey.currentContext?.findRenderObject();
    if (place is! RenderBox || stage is! RenderBox || !place.hasSize) {
      return null;
    }
    return place.localToGlobal(Offset.zero, ancestor: stage) & place.size;
  }

  PreferredSizeWidget _bar(BuildContext context, {required bool canLoad}) =>
      AppBar(
        leading: const BackButton(),
        title: Text(_draft.name, overflow: TextOverflow.ellipsis),
        actions: [_menu(context, canLoad: canLoad, round: false)],
      );

  /// The look's name alone, in a window with a [VerticalBar], at the start of
  /// the row \[design\]: nothing is left to centre it between. The window has
  /// no inset at the top there, so the name keeps clear of the display's
  /// corner itself.
  PreferredSizeWidget _nameBar(BuildContext context) => PreferredSize(
    preferredSize: const Size.fromHeight(
      kToolbarHeight + StatusBandBar.cornerMargin,
    ),
    child: SafeArea(
      bottom: false,
      minimum: const EdgeInsets.only(top: StatusBandBar.cornerMargin),
      child: AppBar(
        primary: false,
        automaticallyImplyLeading: false,
        centerTitle: false,
        title: Text(_draft.name, overflow: TextOverflow.ellipsis),
      ),
    ),
  );

  Widget _backInBar(BuildContext context) => RoundIconButton(
    key: const Key('look-editor-back'),
    icon: Icons.arrow_back_ios_new_rounded,
    iconSize: 16,
    label: MaterialLocalizations.of(context).backButtonTooltip,
    onTap: () => Navigator.of(context).maybePop(),
  );

  /// A button of the app bar, or [round] as those of the [VerticalBar] are.
  Widget _menu(
    BuildContext context, {
    required bool canLoad,
    required bool round,
  }) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    final button = PopupMenuButton<_EditorAction>(
      key: const Key('look-editor-menu'),
      icon: round ? null : const Icon(Icons.more_horiz_rounded),
      tooltip: l10n.looksMore,
      borderRadius: round ? BorderRadius.circular(18) : null,
      onSelected: (a) => unawaited(_act(a)),
      itemBuilder: (context) => [
        PopupMenuItem(
          value: _EditorAction.rename,
          child: Text(l10n.looksRename),
        ),
        if (_model.onCamera)
          for (final (n, a) in const [
            (1, _EditorAction.load1),
            (2, _EditorAction.load2),
            (3, _EditorAction.load3),
          ])
            PopupMenuItem(
              value: a,
              enabled: canLoad,
              child: Text(l10n.looksLoadInto(n)),
            ),
        if (_draft.saved != null)
          PopupMenuItem(
            value: _EditorAction.delete,
            child: Text(l10n.looksDelete, style: TextStyle(color: c.danger)),
          ),
      ],
      child: round
          ? SizedBox.square(
              dimension: 36,
              child: Icon(Icons.more_horiz_rounded, size: 18, color: c.t1),
            )
          : null,
    );
    if (!round) return button;
    return Material(
      color: c.s2,
      shape: CircleBorder(side: BorderSide(color: c.line)),
      child: button,
    );
  }

  /// The fold of a foldable half-open on a table, in the window's coordinates,
  /// and the height under it; null where a half lacks room for its part of the
  /// editor. [context] must have the window's insets.
  static ({Rect fold, double flat})? _tableFold(BuildContext context) {
    final fold = WindowFold.table(context);
    if (fold == null) return null;
    final window = MediaQuery.sizeOf(context);
    final upright =
        fold.top - MediaQuery.paddingOf(context).top - kToolbarHeight;
    final flat =
        window.height - MediaQuery.viewInsetsOf(context).bottom - fold.bottom;
    if (upright < _leastHalf || flat < _leastHalf) return null;
    return (fold: fold, flat: flat);
  }

  /// [preview] and the controls in a [box], in the arrangements [LookEditor]
  /// describes. With [nameOverPreview] the name is above the preview, where
  /// the window has no bar across its top \[design\].
  Widget _layout(
    BuildContext context,
    BoxConstraints box, {
    required Widget preview,
    required bool canLoad,
    required ({Rect fold, double flat})? table,
    required BookFold? book,
    required PreferredSizeWidget? nameOverPreview,
  }) {
    if (table != null) {
      final gap = table.fold.height;
      return Column(
        children: [
          SizedBox(
            height: math.max(0, box.maxHeight - gap - table.flat),
            child: preview,
          ),
          SizedBox(height: gap),
          Expanded(
            child: KeyedSubtree(
              key: _controlsKey,
              child: _onTable(context, canLoad: canLoad),
            ),
          ),
        ],
      );
    }
    final wide =
        book != null ||
        (box.maxWidth > box.maxHeight && box.maxWidth >= _wideFrom);
    // Too short to keep a picture worth looking at in place above a
    // parameter: the preview scrolls with the controls.
    final scrolls = !wide && box.maxHeight < _inPlaceFrom;
    final controls = KeyedSubtree(
      key: _controlsKey,
      child: _controls(
        context,
        canLoad: canLoad,
        leading: scrolls
            ? SizedBox(height: _scrollingPreview, child: preview)
            : null,
      ),
    );
    if (scrolls) return controls;
    if (wide) {
      final besideControls = SafeArea(
        top: false,
        left: false,
        right: false,
        minimum: const EdgeInsets.only(bottom: 12),
        child: preview,
      );
      final line = VerticalDivider(
        width: 1,
        thickness: 1,
        color: GrColors.of(context).line,
      );
      return Row(
        children: book == null
            ? [
                Expanded(child: besideControls),
                line,
                SizedBox(
                  width: (box.maxWidth * .42).clamp(
                    _narrowestControls,
                    _widestControls,
                  ),
                  child: controls,
                ),
              ]
            : [
                SizedBox(
                  width: book.first,
                  child: nameOverPreview == null
                      ? besideControls
                      : Column(
                          children: [
                            SizedBox.fromSize(
                              size: nameOverPreview.preferredSize,
                              child: nameOverPreview,
                            ),
                            Expanded(child: besideControls),
                          ],
                        ),
                ),
                SizedBox(width: math.max(1, book.gap), child: line),
                Expanded(child: controls),
              ],
      );
    }
    return Column(
      children: [
        SizedBox(
          height: math.min(box.maxHeight * .45, _tallestPreview),
          child: preview,
        ),
        Expanded(child: controls),
      ],
    );
  }

  /// The least width at which the preview goes beside the controls, and
  /// the widths the controls then keep between.
  static const double _wideFrom = 560;
  static const double _narrowestControls = 300;
  static const double _widestControls = 440;

  /// The least height at which the preview stays in place above the
  /// controls, the most it then gets, and the height it has when it
  /// scrolls with them instead.
  static const double _inPlaceFrom = 400;
  static const double _tallestPreview = 600;
  static const double _scrollingPreview = 260;

  /// The least height of the controls at which the base images and the
  /// groups stay in place above the parameters instead of scrolling with
  /// them.
  static const double _pinnedFrom = 380;

  /// The height under which a window counts as short (Android's compact
  /// height class), and the least each half of a foldable on a table needs
  /// for the editor to be split at its fold.
  static const double _shortUnder = 480;
  static const double _leastHalf = 160;

  /// Whether the photos stand down the side of the picture: in a [window] that
  /// is short and wide, which has width to spare but not height \[design\].
  static bool _stripAtSide(Size window) =>
      window.height < _shortUnder && window.width >= _wideFrom;

  ({int index, LookSourceFit fit, String? note}) _shown(BuildContext context) =>
      _photos.shown(context.l10n, _draft.look, picked: _picked);

  /// The picture with its controls, then a note about the preview and the
  /// photos to pick from. With [photosInGrid] those are a grid of larger
  /// pictures where that leaves the picture its room ([_gridLeavesPicture]);
  /// with [pictureAlone] note and photos are elsewhere ([_photoChoice]).
  Widget _preview(
    BuildContext context, {
    required bool pictureAlone,
    required bool photosInGrid,
  }) {
    final shown = _shown(context);
    final picture = KeyedSubtree(
      key: _paneKey,
      child: Stack(
        fit: StackFit.expand,
        children: [
          LookCompare(
            photo: _photos.photos[shown.index],
            // A photo whose own look cannot be undone for this look has no
            // preview: it is shown as it was taken.
            look: shown.fit == LookSourceFit.unusable ? null : _draft.look,
            mode: _mode,
          ),
          // Over the comparison, so a touch on them is not one on the
          // picture, which would move its divider.
          PositionedDirectional(
            top: _overPicture,
            start: _overPicture,
            child: OverPicture(
              padding: const EdgeInsets.all(3),
              child: LookCompareModeSwitch(
                selected: _mode,
                onSelect: (m) => setState(() => _mode = m),
              ),
            ),
          ),
          PositionedDirectional(
            top: _overPicture,
            end: _overPicture,
            child: _fullscreenButton(context),
          ),
        ],
      ),
    );
    if (pictureAlone) return picture;
    // Above the photos, so they stay where they are when the note comes,
    // goes or changes length.
    final note = _note(context, shown.note);
    if (_stripAtSide(MediaQuery.sizeOf(context))) {
      return Column(
        children: [
          Expanded(
            child: Row(
              children: [
                _photoSwitch(context, shown.index, PreviewPhotoLayout.column),
                Expanded(child: picture),
              ],
            ),
          ),
          ?note,
        ],
      );
    }
    return LayoutBuilder(
      builder: (context, place) => Column(
        children: [
          Expanded(child: picture),
          ?note,
          _photoSwitch(
            context,
            shown.index,
            photosInGrid && _gridLeavesPicture(context, place, note: shown.note)
                ? PreviewPhotoLayout.grid
                : PreviewPhotoLayout.row,
          ),
        ],
      ),
    );
  }

  /// Whether the photos as a grid under the picture, with [note] between
  /// them, leave the picture, in the preview's [place], the height a photo
  /// wider than tall needs to fill the width \[design\].
  bool _gridLeavesPicture(
    BuildContext context,
    BoxConstraints place, {
    required String? note,
  }) {
    final grid = PreviewPhotoSwitch.gridHeight(
      count: _photos.photos.length,
      width: place.maxWidth - _aroundPhotosAcross.horizontal,
    );
    final underPicture =
        _noteHeight(context, note, width: place.maxWidth) +
        grid +
        _aroundPhotosAcross.vertical;
    return place.maxHeight - underPicture >= place.maxWidth / _widePhotoShape;
  }

  static const _aroundPhotosAcross = EdgeInsets.fromLTRB(16, 12, 16, 4);

  static const double _widePhotoShape = 3 / 2;

  static const double _overPicture = 8;

  /// The note and the photos on the flat half of a foldable half-open on a
  /// table.
  Widget _photoChoice(BuildContext context) {
    final shown = _shown(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ?_note(context, shown.note),
        _photoSwitch(context, shown.index, PreviewPhotoLayout.row),
      ],
    );
  }

  Widget? _note(BuildContext context, String? note) => note == null
      ? null
      : Padding(
          key: const Key('look-preview-note'),
          padding: _aroundNote,
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: Text(note, style: _noteStyle(context)),
          ),
        );

  static const _aroundNote = EdgeInsets.fromLTRB(20, 8, 20, 0);

  static TextStyle _noteStyle(BuildContext context) =>
      TextStyle(fontSize: 12.5, color: GrColors.of(context).t2);

  /// How tall [_note] is with [note] in a [width]; nothing without one. The
  /// photos' layout is chosen before the note is laid out, so this lays its
  /// words out as [Text] does. [context] must have the note's text style.
  double _noteHeight(
    BuildContext context,
    String? note, {
    required double width,
  }) {
    if (note == null) return 0;
    final defaults = DefaultTextStyle.of(context);
    final style = defaults.style.merge(_noteStyle(context));
    final words = TextPainter(
      text: TextSpan(
        text: note,
        style: MediaQuery.boldTextOf(context)
            ? style.merge(const TextStyle(fontWeight: FontWeight.bold))
            : style,
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      locale: Localizations.maybeLocaleOf(context),
      textHeightBehavior:
          defaults.textHeightBehavior ??
          DefaultTextHeightBehavior.maybeOf(context),
    )..layout(maxWidth: math.max(0, width - _aroundNote.horizontal));
    final height = words.height + _aroundNote.vertical;
    words.dispose();
    return height;
  }

  Widget _photoSwitch(
    BuildContext context,
    int shown,
    PreviewPhotoLayout layout,
  ) {
    final down = layout == PreviewPhotoLayout.column;
    return Padding(
      padding: down
          ? const EdgeInsetsDirectional.fromSTEB(16, 8, 8, 8)
          : _aroundPhotosAcross,
      child: Align(
        alignment: down
            ? Alignment.topCenter
            : AlignmentDirectional.centerStart,
        child: PreviewPhotoSwitch(
          photos: _photos.photos,
          labels: _photos.labels(context.l10n),
          selected: shown,
          onSelect: (i) => setState(() => _picked = i),
          layout: layout,
          ownFirst: _photos.ownFirst,
        ),
      ),
    );
  }

  Widget _fullscreenButton(BuildContext context) {
    final l10n = context.l10n;
    return Tooltip(
      message: _fullscreen
          ? l10n.looksPreviewExitFullScreen
          : l10n.looksPreviewFullScreen,
      child: Semantics(
        button: true,
        child: OverPicture(
          child: Pressable(
            key: const Key('look-preview-fullscreen'),
            onTap: _fullscreen ? _leaveFullscreen : _enterFullscreen,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(OverPicture.radius),
            ),
            child: SizedBox.square(
              dimension: 36,
              child: Icon(
                _fullscreen
                    ? Icons.fullscreen_exit_rounded
                    : Icons.fullscreen_rounded,
                size: 20,
                color: GrColors.of(context).t1,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The flat half of a foldable half-open on a table. Where it is wide enough
  /// the parameters have a column of their own, so that more than one is in
  /// view in half a screen's height \[design\].
  Widget _onTable(BuildContext context, {required bool canLoad}) =>
      LayoutBuilder(
        builder: (context, box) {
          if (box.maxWidth < _wideFrom) {
            return Column(
              children: [
                _photoChoice(context),
                Expanded(child: _controls(context, canLoad: canLoad)),
              ],
            );
          }
          final parts = _controlParts(context, canLoad: canLoad);
          return Row(
            children: [
              Expanded(
                child: Column(
                  children: [
                    Expanded(
                      child: ListView(
                        padding: EdgeInsets.zero,
                        children: [_photoChoice(context), parts.bases],
                      ),
                    ),
                    ?parts.notOffered,
                    parts.actions,
                  ],
                ),
              ),
              VerticalDivider(
                width: 1,
                thickness: 1,
                color: GrColors.of(context).line,
              ),
              Expanded(
                child: Column(
                  children: [
                    ?parts.groups,
                    Expanded(
                      child: ListView(
                        padding: EdgeInsets.only(
                          top: 6,
                          bottom: 12 + MediaQuery.paddingOf(context).bottom,
                        ),
                        children: parts.parameters,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      );

  /// What the controls are made of. The groups are null for a look without
  /// parameters to show, the note for a look the camera offers.
  ({
    Widget bases,
    Widget? groups,
    List<Widget> parameters,
    Widget? notOffered,
    Widget actions,
  })
  _controlParts(BuildContext context, {required bool canLoad}) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    final look = _draft.look;
    final parameters = parametersByGroup(look);
    final group = parameters.containsKey(_group)
        ? _group
        : parameters.keys.firstOrNull;
    return (
      bases: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        child: LookBaseStepper(
          key: const Key('look-bases'),
          name: lookBaseLabel(l10n, look),
          bases: _draft.bases,
          selected: look.base,
          onSelect: _draft.setBase,
          onList: () => unawaited(_pickBase()),
        ),
      ),
      groups: group == null
          ? null
          : Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              child: GrSegmented<LookGroup>(
                key: const Key('look-groups'),
                values: [...parameters.keys],
                selected: group,
                label: (g) => groupLabel(l10n, g),
                onSelect: (g) => setState(() => _group = g),
              ),
            ),
      parameters: [
        if (look.base == null)
          Padding(
            padding: const EdgeInsets.all(20),
            child: Text(l10n.looksUnreadable, style: TextStyle(color: c.t2)),
          ),
        for (final p in parameters[group] ?? const <LookParameter>[])
          LookParameterRow(
            key: ValueKey('look-param:${p.name}'),
            parameter: p,
            base: look.base,
            value: look.valueOf(p)!,
            onChanged: (v) => _draft.setValue(p, v),
          ),
      ],
      notOffered: _draft.notOffered
          ? Padding(
              key: const Key('look-not-offered'),
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
              child: Text(
                l10n.looksNotOffered(lookBaseLabel(l10n, look)),
                style: TextStyle(fontSize: 12.5, color: c.t2),
              ),
            )
          : null,
      actions: SafeArea(
        top: false,
        left: false,
        right: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          child: ToastFloor(child: _actions(context, canLoad: canLoad)),
        ),
      ),
    );
  }

  /// [leading] scrolls with the controls, ahead of the base images.
  Widget _controls(
    BuildContext context, {
    required bool canLoad,
    Widget? leading,
  }) {
    final parts = _controlParts(context, canLoad: canLoad);
    final header = [parts.bases, ?parts.groups];
    return LayoutBuilder(
      builder: (context, box) {
        final pinned = leading == null && box.maxHeight >= _pinnedFrom;
        return Column(
          children: [
            if (pinned) ...header,
            Expanded(
              child: ListView(
                padding: const EdgeInsets.only(top: 6, bottom: 12),
                children: [
                  ?leading,
                  if (!pinned) ...header,
                  ...parts.parameters,
                ],
              ),
            ),
            ?parts.notOffered,
            parts.actions,
          ],
        );
      },
    );
  }

  /// Save and, in an editor opened from a Custom slot, Load into that
  /// slot. Opened from the library the look has Save alone: it may be
  /// meant for any slot, and the menu loads it into each \[design\].
  Widget _actions(BuildContext context, {required bool canLoad}) {
    final l10n = context.l10n;
    final save = _draft.unsaved ? () => unawaited(_save()) : null;
    final slot = _draft.slot;
    if (slot == null) {
      return SizedBox(
        width: double.infinity,
        child: FilledButton(
          key: const Key('look-save'),
          onPressed: save,
          child: Text(l10n.looksSave),
        ),
      );
    }
    return Row(
      children: [
        Expanded(
          flex: 5,
          child: OutlinedButton(
            key: const Key('look-save'),
            onPressed: save,
            child: Text(l10n.looksSave),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          flex: 8,
          child: FilledButton.icon(
            key: const Key('look-load'),
            onPressed: canLoad ? () => unawaited(_load(slot)) : null,
            icon: _model.loading == slot
                ? const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.upload_rounded, size: 18),
            label: Text(l10n.looksLoadInto(slot)),
          ),
        ),
      ],
    );
  }
}
