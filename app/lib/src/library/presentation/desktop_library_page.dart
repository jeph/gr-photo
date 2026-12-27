import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/connection/domain/connect_failure.dart';
import 'package:grphoto/src/connection/domain/connection_controller.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';
import 'package:grphoto/src/connection/presentation/connect_steps.dart';
import 'package:grphoto/src/connection/presentation/desktop_connection_banner.dart';
import 'package:grphoto/src/connection/presentation/desktop_not_connected.dart';
import 'package:grphoto/src/connection/presentation/desktop_wifi_question.dart';
import 'package:grphoto/src/downloads/domain/save_destination.dart';
import 'package:grphoto/src/library/domain/library_model.dart';
import 'package:grphoto/src/library/domain/shot.dart';
import 'package:grphoto/src/library/domain/shot_selection.dart';
import 'package:grphoto/src/library/presentation/desktop_photo_view.dart';
import 'package:grphoto/src/library/presentation/desktop_selection_tray.dart';
import 'package:grphoto/src/library/presentation/desktop_shot_compare.dart';
import 'package:grphoto/src/library/presentation/desktop_shot_download.dart';
import 'package:grphoto/src/library/presentation/desktop_shot_grid.dart';
import 'package:grphoto/src/library/presentation/desktop_shot_panel.dart';
import 'package:grphoto/src/library/presentation/desktop_shot_stage.dart';
import 'package:grphoto/src/library/presentation/desktop_whole_photo.dart';
import 'package:grphoto/src/library/presentation/library_context.dart';
import 'package:grphoto/src/library/presentation/library_words.dart';
import 'package:grphoto/src/navigation/domain/desktop_navigation.dart';
import 'package:grphoto/src/settings/domain/settings.dart';
import 'package:grphoto/src/shared/format/format.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_button.dart';
import 'package:grphoto/src/shared/widgets/desktop_card.dart';
import 'package:grphoto/src/shared/widgets/desktop_chip.dart';
import 'package:grphoto/src/shared/widgets/desktop_menu.dart';
import 'package:grphoto/src/shared/widgets/desktop_scaffold.dart';
import 'package:grphoto/src/shared/widgets/desktop_segmented.dart';
import 'package:grphoto/src/shared/widgets/desktop_shortcuts.dart';
import 'package:grphoto/src/shared/widgets/desktop_slider.dart';
import 'package:material_ui/material_ui.dart';

/// The Library in the desktop window: the camera's shots by day in one of
/// several views, and what to do with the chosen ones in the toolbar, which is
/// the same in each.
class DesktopLibraryPage extends StatefulWidget {
  const new({super.key});

  @override
  State<DesktopLibraryPage> createState() => _DesktopLibraryPageState();
}

class _DesktopLibraryPageState extends State<DesktopLibraryPage> {
  late final LibraryContext _library = Provided.of(context);
  late final ConnectionController _connection = Provided.of(context);
  late final DesktopNavigation _navigation = Provided.of(context);
  late final SettingsController _settings = Provided.of(context);

  final _selection = ShotSelection();
  final _focus = FocusNode(debugLabel: 'desktop library');
  LibraryFilter _filter = LibraryFilter.all;

  /// Only the shots chosen are shown, whatever [_filter] is.
  bool _onlySelected = false;

  /// Those, the same list for as long as they are the same shots.
  List<Shot> _onlyShots = const [];
  ShotFiles _files = ShotFiles.both;

  /// While the slider is dragged; the settings keep where it is let go.
  double? _draggedSize;

  /// While the line beside the panel is dragged, likewise.
  double? _draggedPanel;

  /// One shot is shown large ([DesktopPhotoView]) instead of the grid, which
  /// is kept behind it as it was left.
  bool _showsPhoto = false;

  /// The shots chosen are compared, also instead of the grid.
  bool _comparing = false;

  /// The listing followed last while not [_showsGrid].
  List<Shot>? _viewed;

  /// The details beside any view but the split one, which has a setting
  /// ([SettingsController.shotDetailsShown]).
  bool _infoShown = false;

  /// Something opened from here lies over the window.
  bool _covered = false;
  final _playKey = PlayKey();

  /// This is the window's page and nothing covers it.
  bool _shown = false;

  /// A card over the photos tells of a failed connection or asks about the
  /// camera's Wi-Fi. It stays while the camera is tried again from it.
  bool _cardUp = false;

  /// The user closed that card, to look at the photos without the camera.
  bool _cardClosed = false;

  @override
  void initState() {
    super.initState();
    _library.model.addListener(_follow);
    _library.engine.addListener(_follow);
    _connection.addListener(_followConnection);
    _selection.addListener(_followChosen);
    _follow();
    _followConnection();
  }

  /// The menu bar's Select All asks what has the focus, which the page does
  /// not get back by itself when it is shown again.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final shown = TickerMode.valuesOf(context).enabled;
    if (shown && !_shown) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focus.requestFocus();
      });
    }
    _shown = shown;
  }

  @override
  void dispose() {
    _library.model.removeListener(_follow);
    _library.engine.removeListener(_follow);
    _connection.removeListener(_followConnection);
    _selection.dispose();
    _playKey.dispose();
    _focus.dispose();
    super.dispose();
  }

  bool get _showsGrid => !_showsPhoto && !_comparing;

  List<Shot> get _listing => _library.model.shots ?? const [];

  /// Those chosen, whether or not the filter lets them through.
  List<Shot> get _chosen => _selection.chosenOf(_listing);

  /// What the grid shows of the listing.
  List<Shot> get _filtered => _onlySelected
      ? _onlyShots
      : _library.grid.filtered(_filter)?.shots ?? const [];

  /// Goes through the shots the filter lets through. With some of them large
  /// all stay while they are on the camera: a shot whose download ends would
  /// otherwise vanish from under the user.
  void _follow() {
    if (_showsGrid) return _followFilter();
    final listing = _library.model.shots;
    if (identical(listing, _viewed)) return;
    _viewed = listing;
    final kept = {
      for (final s in _filtered) s.key,
      for (final s in _selection.shots) s.key,
    };
    _selection.follow([
      for (final s in _listing)
        if (kept.contains(s.key)) s,
    ], listing: _listing);
    // All those gone through have left the camera, but others are there.
    if (_selection.shots.isEmpty) _followFilter();
    if (_showsPhoto) _showSomething();
  }

  void _followFilter() {
    if (_onlySelected) {
      final chosen = _chosen;
      if (!listEquals(chosen, _onlyShots)) _onlyShots = chosen;
    }
    _selection.follow(_filtered, listing: _listing);
  }

  /// Ends comparing once fewer than two are left, and showing only the shots
  /// chosen once none is.
  void _followChosen() {
    if (_comparing && !_canCompare) _closeCompare();
    if (!_onlySelected) return;
    if (_selection.isEmpty) setState(() => _onlySelected = false);
    if (_showsGrid) _followFilter();
  }

  void _showSomething() {
    if (_selection.current == null) _selection.moveBy(0);
  }

  /// Without the camera because the user chose that, no card is in the way:
  /// Connect is in the banner.
  void _followConnection() {
    if (_connection.offlineQuestion) {
      _cardUp = true;
      _cardClosed = false;
      return;
    }
    if (_connection.status == ConnectionStatus.connecting) return;
    final failure = _connection.failure;
    _cardUp =
        failure != null &&
        failure.kind != ConnectFailureKind.wifiDeclined &&
        _notConnected;
    if (_connection.status == ConnectionStatus.connected) _cardClosed = false;
  }

  bool get _notConnected => _connection.needsConnect(wifi: true);

  void _connect() {
    _cardClosed = false;
    _navigation.connect();
  }

  void _closeCard() => setState(() => _cardClosed = true);

  void _setFilter(LibraryFilter filter) {
    _closeCompare();
    setState(() {
      _filter = filter;
      _onlySelected = false;
    });
    _followFilter();
    if (_showsPhoto) _showSomething();
  }

  void _toggleOnlySelected() {
    _closeCompare();
    setState(() => _onlySelected = !_onlySelected);
    _followFilter();
    if (_showsPhoto) _showSomething();
  }

  /// Looks at a shot of the tray, which the filter may hide.
  void _showChosen(Shot shot) {
    _closeCompare();
    if (!_selection.follows(shot.key)) _setFilter(LibraryFilter.all);
    _selection.show(shot.key);
  }

  void _remove(Shot shot) => _selection.toggle(shot.key);

  /// Null while shots are compared.
  _View? get _view {
    if (_comparing) return null;
    if (_showsPhoto) return _View.photo;
    return switch (_settings.libraryView) {
      LibraryView.split => _View.split,
      LibraryView.grid => _View.grid,
      LibraryView.gallery => _View.gallery,
    };
  }

  void _setView(_View view) {
    _closeCompare();
    switch (view) {
      case _View.photo:
        return _open();
      case _View.split:
        _settings.libraryView = LibraryView.split;
      case _View.grid:
        _settings.libraryView = LibraryView.grid;
      case _View.gallery:
        _settings.libraryView = LibraryView.gallery;
    }
    _closePhoto();
  }

  /// Shows [shot] large, or the current one.
  void _open([Shot? shot]) {
    final opened = shot ?? _selection.current ?? _selection.shots.firstOrNull;
    if (opened == null) return;
    _selection.show(opened.key);
    // It may have left the camera while the menu was open.
    if (_selection.current?.key != opened.key) return;
    _viewed = _library.model.shots;
    setState(() => _showsPhoto = true);
  }

  void _closePhoto() {
    if (!_showsPhoto) return;
    setState(() => _showsPhoto = false);
    _follow();
  }

  void _toggleCompare() {
    if (_comparing) return _closeCompare();
    if (!_canCompare) return;
    _viewed = _library.model.shots;
    setState(() => _comparing = true);
  }

  void _closeCompare() {
    if (!_comparing) return;
    setState(() => _comparing = false);
    _follow();
  }

  Future<void> _fillWindow() async {
    final serial = _library.model.serial;
    if (serial == null || _view != _View.photo || _covered) return;
    if (_selection.current == null) return;
    setState(() => _covered = true);
    await DesktopWholePhoto.open(
      context,
      serial: serial,
      selection: _selection,
    );
    if (mounted) setState(() => _covered = false);
  }

  bool get _canCompare => DesktopShotCompare.canCompare(_chosen);

  bool get _hasCard => _cardUp && !_cardClosed;

  void _escape() {
    if (_hasCard && !_connection.offlineQuestion) {
      _closeCard();
    } else if (_comparing) {
      _closeCompare();
    } else if (_showsPhoto) {
      _closePhoto();
    } else if (_onlySelected) {
      _toggleOnlySelected();
    } else {
      _selection.clear();
    }
  }

  void _enter() => switch (_view) {
    null => _closeCompare(),
    _View.photo => _closePhoto(),
    _View.split || _View.grid || _View.gallery => _open(),
  };

  void _space() {
    if (_view == _View.photo && (_selection.current?.isVideo ?? false)) {
      _playKey.press();
    } else {
      _enter();
    }
  }

  void _pick() {
    final shot = _selection.current;
    if (shot != null && !_comparing) _selection.toggle(shot.key);
  }

  void _toggleInfo() {
    if (_view == _View.split) {
      _settings.shotDetailsShown = !_settings.shotDetailsShown;
    } else if (!_comparing) {
      setState(() => _infoShown = !_infoShown);
    }
  }

  void _download(List<Shot> chosen, ShotFiles files) {
    final serial = _library.model.serial;
    if (serial == null) return;
    unawaited(_library.engine.enqueue(serial, chosen, kinds: files.kinds));
  }

  @override
  Widget build(BuildContext context) => DesktopShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.keyA, meta: true):
          _selection.selectAll,
      const SingleActivator(LogicalKeyboardKey.escape): _escape,
      const SingleActivator(LogicalKeyboardKey.space, includeRepeats: false):
          _space,
      for (final key in const [
        LogicalKeyboardKey.enter,
        LogicalKeyboardKey.numpadEnter,
      ])
        SingleActivator(key, includeRepeats: false): _enter,
      const SingleActivator(LogicalKeyboardKey.keyI, meta: true): _toggleInfo,
      for (final MapEntry(:key, value: run) in {
        LogicalKeyboardKey.keyL: () => _setView(_View.split),
        LogicalKeyboardKey.keyG: () => _setView(_View.grid),
        LogicalKeyboardKey.keyA: () => _setView(_View.gallery),
        LogicalKeyboardKey.keyS: _pick,
        LogicalKeyboardKey.keyF: () => unawaited(_fillWindow()),
        LogicalKeyboardKey.keyC: _toggleCompare,
      }.entries)
        SingleActivator(key, includeRepeats: false): run,
    },
    child: Actions(
      actions: {
        SelectAllTextIntent: CallbackAction<SelectAllTextIntent>(
          onInvoke: (_) => _selection.selectAll(),
        ),
      },
      child: Focus(
        focusNode: _focus,
        child: ListenableBuilder(
          listenable: Listenable.merge([
            _library.model,
            _library.engine,
            _connection,
            _settings,
            _selection,
          ]),
          builder: (context, _) => _page(context),
        ),
      ),
    ),
  );

  Widget _page(BuildContext context) {
    final l10n = context.l10n;
    final model = _library.model;
    final serial = model.serial;
    final filtered = _library.grid.filtered(_filter);
    final hasShots = serial != null && (model.shots?.isNotEmpty ?? false);
    final chosen = _chosen;
    final view = _view;
    final infoShown = view == _View.split
        ? _settings.shotDetailsShown
        : _infoShown && !_comparing;
    // A choice made for other shots must not leave these out unasked.
    final files = hasBothKinds(chosen) ? _files : ShotFiles.both;
    return DesktopScaffold(
      title: l10n.cameraBarLibrary,
      tools: [
        if (hasShots && filtered != null) ..._filters(context, filtered),
        if (hasShots && model.refreshing) const _Updating(),
      ],
      actions: [
        if (hasShots) ...[
          if (_showsGrid) _size(context),
          _viewSwitch(context),
          DesktopIconButton(
            key: const Key('library-info'),
            icon: Icons.info_outline_rounded,
            tooltip: l10n.viewerInfo,
            selected: infoShown,
            onPressed: _comparing ? null : _toggleInfo,
          ),
          _SteadyWidth(
            // The widest it usually is.
            like: DesktopButton.primary(
              icon: Icons.download_rounded,
              label: l10n.libraryDesktopDownloadCount(
                formatCount(context, 999),
              ),
              onPressed: null,
            ),
            child: _downloadButton(context, serial, chosen, files),
          ),
        ],
      ],
      banner:
          serial != null &&
              filtered != null &&
              DesktopConnectionBanner.isNeeded(_connection)
          ? DesktopConnectionBanner(
              connection: _connection,
              note: l10n.libraryDesktopSavedPreviews,
              onConnect: _hasCard ? null : _connect,
              onCancel: _hasCard ? null : _cancelJoining,
            )
          : null,
      sidePanel: hasShots && (infoShown || view == _View.split)
          ? _panel(serial, detailsShown: infoShown)
          : null,
      sidePanelSizing: view == _View.split
          ? DesktopPanelSizing(
              width:
                  _draggedPanel ??
                  _settings.shotDetailsWidth ??
                  MediaQuery.sizeOf(context).width * _photoShare,
              onResize: (width) => setState(() => _draggedPanel = width),
              onResizeEnd: _keepPanelWidth,
            )
          : null,
      footer: serial == null || chosen.isEmpty
          ? null
          : DesktopSelectionTray(
              // Another camera's shots start at their first.
              key: ValueKey(serial),
              serial: serial,
              shots: chosen,
              current: _selection.current,
              files: files,
              onlySelected: _onlySelected,
              onFiles: (files) => setState(() => _files = files),
              onOnlySelected: _toggleOnlySelected,
              onShow: _showChosen,
              onRemove: _remove,
              onCompare: _comparing || !_canCompare ? null : _toggleCompare,
              onClear: _selection.clear,
            ),
      body: _body(context, filtered),
    );
  }

  /// Of the window's width, what the photo beside the grid takes until the
  /// user drags it to another \[design\].
  static const _photoShare = .36;

  Widget? _panel(String serial, {required bool detailsShown}) {
    if (!_showsPhoto) {
      return DesktopShotPanel(
        serial: serial,
        selection: _selection,
        onOpen: _open,
        photoShown: _view == _View.split,
        detailsShown: detailsShown,
        playable: _shown,
      );
    }
    final shot = _selection.current;
    return shot == null
        ? null
        : DesktopSidePanel(
            children: [DesktopShotDetails(key: ValueKey(shot.key), shot: shot)],
          );
  }

  void _keepPanelWidth() {
    final width = _draggedPanel;
    if (width == null) return;
    _settings.shotDetailsWidth = width;
    setState(() => _draggedPanel = null);
  }

  List<Widget> _filters(BuildContext context, FilteredShots filtered) {
    final l10n = context.l10n;
    if (isNarrowDesktop(context)) {
      return [
        DesktopMenu<LibraryFilter>(
          values: LibraryFilter.values,
          selected: _onlySelected ? null : _filter,
          labelOf: (f) =>
              '${filterLabel(l10n, f)}  '
              '${formatCount(context, filtered.counts[f] ?? 0)}',
          onSelected: _setFilter,
          builder: (context, open) => DesktopChip(
            key: const Key('library-filter'),
            label: filterLabel(l10n, _filter),
            count: filtered.counts[_filter],
            opensMenu: true,
            onPressed: open,
          ),
        ),
      ];
    }
    return [
      for (final f in LibraryFilter.values)
        DesktopChip(
          key: ValueKey(f),
          label: filterLabel(l10n, f),
          count: filtered.counts[f],
          selected: f == _filter && !_onlySelected,
          onPressed: () => _setFilter(f),
        ),
    ];
  }

  /// The switch keeps its place in every view: what only some have is before
  /// it.
  Widget _viewSwitch(BuildContext context) {
    final l10n = context.l10n;
    return DesktopSegmented<_View>(
      key: const Key('library-view'),
      selected: _view,
      onSelect: _setView,
      segments: [
        DesktopSegment(
          _View.split,
          label: '${l10n.libraryDesktopViewSplit} (L)',
          icon: Icons.vertical_split_rounded,
          named: false,
        ),
        DesktopSegment(
          _View.grid,
          label: '${l10n.libraryDesktopViewGrid} (G)',
          icon: Icons.grid_view_rounded,
          named: false,
        ),
        DesktopSegment(
          _View.gallery,
          label: '${l10n.libraryDesktopViewGallery} (A)',
          icon: Icons.view_quilt_rounded,
          named: false,
        ),
        DesktopSegment(
          _View.photo,
          label: l10n.libraryDesktopViewPhoto,
          icon: Icons.image_rounded,
          named: false,
        ),
      ],
    );
  }

  /// Of the thumbnails, or of the gallery's lines.
  double get _shownSize =>
      _draggedSize ??
      switch (_settings.libraryView) {
        LibraryView.split || LibraryView.grid => _settings.thumbnailSize,
        LibraryView.gallery => _settings.galleryHeight,
      };

  void _keepSize(double size) {
    switch (_settings.libraryView) {
      case LibraryView.split || LibraryView.grid:
        _settings.thumbnailSize = size;
      case LibraryView.gallery:
        _settings.galleryHeight = size;
    }
    setState(() => _draggedSize = null);
  }

  Widget _size(BuildContext context) {
    final (:min, :max) = switch (_settings.libraryView) {
      LibraryView.split || LibraryView.grid => thumbnailSizes,
      LibraryView.gallery => galleryHeights,
    };
    return SizedBox(
      width: 84,
      child: DesktopSlider(
        key: const Key('library-thumbnail-size'),
        label: context.l10n.libraryDesktopThumbnailSize,
        min: min,
        max: max,
        value: _shownSize,
        onChanged: (v) => setState(() => _draggedSize = v),
        onChangeEnd: _keepSize,
      ),
    );
  }

  /// For the shots chosen, or without any the one looked at.
  Widget _downloadButton(
    BuildContext context,
    String serial,
    List<Shot> chosen,
    ShotFiles files,
  ) {
    const key = Key('library-download');
    final l10n = context.l10n;
    final current = _selection.current;
    if (chosen.isEmpty && current != null) {
      return DesktopShotDownloadButton(key: key, serial: serial, shot: current);
    }
    if (chosen.isEmpty) {
      return DesktopButton.primary(
        key: key,
        icon: Icons.download_rounded,
        label: l10n.viewerDownload,
        onPressed: null,
      );
    }
    final folder = switch (_library.engine.destination()) {
      SaveToAlbum(:final name) => l10n.settingsDesktopPicturesFolder(name),
      SaveFolder(:final name) => name,
    };
    final count = formatCount(context, chosen.length);
    return Tooltip(
      message: l10n.libraryDesktopSavesTo(folder),
      waitDuration: const Duration(milliseconds: 600),
      excludeFromSemantics: true,
      child: DesktopButton.primary(
        key: key,
        icon: Icons.download_rounded,
        label: l10n.libraryDesktopDownloadCount(count),
        onPressed: files.of(chosen).isEmpty
            ? null
            : () => _download(chosen, files),
      ),
    );
  }

  Widget _body(BuildContext context, FilteredShots? filtered) {
    final l10n = context.l10n;
    final model = _library.model;
    final serial = model.serial;
    if (filtered == null || serial == null) {
      if (_connection.offlineQuestion) return const DesktopWifiQuestion();
      // The cached listing is there in a moment.
      if (model.loadingCache) return const SizedBox.shrink();
      if (_notConnected) {
        return Center(
          child: SingleChildScrollView(
            child: DesktopNotConnected(onConnect: _navigation.connect),
          ),
        );
      }
      if (!model.connected) {
        return Center(
          child: SingleChildScrollView(
            key: const Key('library-joining'),
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 340),
              child: _joining(context),
            ),
          ),
        );
      }
      if (model.error != null && !model.refreshing) {
        return _Message(
          key: const Key('library-failed'),
          icon: Icons.error_outline_rounded,
          title: l10n.libraryListFailedTitle,
          body: l10n.libraryListFailedBody,
          action: DesktopButton.primary(
            label: l10n.libraryTryAgain,
            onPressed: () => unawaited(model.refresh()),
          ),
        );
      }
      return const _Reading();
    }
    final text = emptyLibraryText(l10n, _filter);
    return Stack(
      fit: StackFit.expand,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (model.connected && model.error != null && !model.refreshing)
              _UpdateFailed(onRetry: () => unawaited(model.refresh())),
            Expanded(
              child: !_comparing && _selection.shots.isEmpty
                  ? _Message(
                      key: const Key('library-empty'),
                      icon: Icons.photo_library_outlined,
                      title: text.title,
                      body: text.body,
                    )
                  : _photos(context, serial),
            ),
          ],
        ),
        if (_hasCard) _card(context),
      ],
    );
  }

  Widget _photos(BuildContext context, String serial) => Stack(
    fit: StackFit.expand,
    children: [
      Offstage(
        offstage: !_showsGrid,
        child: TickerMode(
          enabled: _showsGrid,
          child: DesktopShotGrid(
            // Another camera's shots start at their top.
            key: ValueKey(serial),
            serial: serial,
            shots: _filtered,
            subset: _onlySelected ? null : _filter,
            selection: _selection,
            size: _shownSize,
            gallery: _settings.libraryView == LibraryView.gallery,
            viewing: !_showsGrid,
            onOpen: _open,
            onPointer: _focus.requestFocus,
            commands: (shot) => _commands(context, serial, shot),
          ),
        ),
      ),
      if (_comparing)
        DesktopShotCompare(serial: serial, shots: _chosen, onRemove: _remove)
      else if (_showsPhoto && _selection.current != null)
        DesktopPhotoView(
          serial: serial,
          selection: _selection,
          playKey: _playKey,
          active: _shown && !_covered,
          onFill: () => unawaited(_fillWindow()),
        ),
    ],
  );

  /// Over the photos kept, which stay where they are behind it.
  Widget _card(BuildContext context) {
    if (_connection.offlineQuestion) {
      return const _OverPhotos(child: DesktopWifiQuestion());
    }
    return _OverPhotos(
      onClose: _closeCard,
      child: SingleChildScrollView(
        child: AnimatedSize(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOut,
          child: _notConnected
              ? DesktopNotConnected(onConnect: _connect)
              : Padding(
                  key: const Key('library-joining'),
                  padding: const EdgeInsets.all(20),
                  child: DesktopCard(
                    children: [
                      Padding(
                        padding: const EdgeInsets.all(24),
                        child: _joining(context),
                      ),
                    ],
                  ),
                ),
        ),
      ),
    );
  }

  /// For a right click on [clicked]: to open that one, to choose it or leave
  /// it out, and to download it, or the shots chosen when it is one of them.
  List<DesktopMenuAction> _commands(
    BuildContext context,
    String serial,
    Shot clicked,
  ) {
    final l10n = context.l10n;
    final isChosen = _selection.contains(clicked);
    final chosen = isChosen ? _chosen : [clicked];
    return [
      DesktopMenuAction(
        label: l10n.libraryDesktopOpen,
        onSelected: () => _open(clicked),
      ),
      DesktopMenuAction(
        label: isChosen
            ? l10n.libraryDesktopDeselect
            : l10n.libraryDesktopSelect,
        onSelected: () => _selection.toggle(clicked.key),
      ),
      if (DesktopShotCompare.canCompare(chosen))
        DesktopMenuAction(
          label: l10n.libraryDesktopCompare,
          onSelected: _toggleCompare,
        ),
      if (chosen.length == 1)
        ...shotDownloadCommands(context, _library, serial, chosen.single)
      else if (!hasBothKinds(chosen))
        DesktopMenuAction(
          label: l10n.viewerDownload,
          onSelected: () => _download(chosen, .both),
        )
      else
        for (final files in ShotFiles.values)
          DesktopMenuAction(
            label: l10n.libraryDesktopDownloadKind(files.label(l10n)),
            onSelected: () => _download(chosen, files),
          ),
    ];
  }

  Widget _joining(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 22,
    children: [
      Semantics(
        header: true,
        child: Text(
          switch (_connection.camera?.name) {
            final name? => context.l10n.libraryJoining(name),
            null => context.l10n.libraryJoiningUnnamed,
          },
          textAlign: TextAlign.center,
          style: _Message.titleStyle,
        ),
      ),
      ConnectSteps(connection: _connection),
      Center(
        child: DesktopButton(
          key: const Key('library-joining-cancel'),
          label: MaterialLocalizations.of(context).cancelButtonLabel,
          onPressed: _cancelJoining,
        ),
      ),
    ],
  );

  /// What there is is kept: Bluetooth stays once it is linked.
  void _cancelJoining() => unawaited(
    _connection.step == ConnectStep.bluetooth
        ? _connection.disconnect()
        : _connection.disconnectWifi(),
  );
}

/// How the page shows the shots. Which of the first three it was is a setting
/// ([LibraryView]); [photo] is not.
enum _View { split, grid, gallery, photo }

/// A card in the middle of the photos, which are blurred behind it. A click
/// beside it closes it as its button does, unless it must be answered
/// ([onClose] null).
class _OverPhotos extends StatelessWidget {
  const new({required this.child, this.onClose});

  final Widget child;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final onClose = this.onClose;
    return BlockSemantics(
      child: Stack(
        fit: StackFit.expand,
        children: [
          ClipRect(
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
              child: GestureDetector(
                key: const Key('library-behind-card'),
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                onTap: onClose,
                child: ColoredBox(
                  color: GrColors.of(context).bg.withValues(alpha: .45),
                ),
              ),
            ),
          ),
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 600),
              child: Stack(
                children: [
                  child,
                  if (onClose != null)
                    PositionedDirectional(
                      top: 30,
                      end: 30,
                      child: DesktopIconButton(
                        key: const Key('library-card-close'),
                        icon: Icons.close_rounded,
                        tooltip: MaterialLocalizations.of(context)
                            .closeButtonTooltip,
                        onPressed: onClose,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// [child] at least as wide as [like], so that what is before it does not move
/// each time it says something else.
class _SteadyWidth extends StatelessWidget {
  const new({required this.like, required this.child});

  final Widget like;
  final Widget child;

  @override
  Widget build(BuildContext context) => IntrinsicWidth(
    child: Stack(
      fit: StackFit.passthrough,
      children: [
        ExcludeSemantics(
          child: Visibility.maintain(visible: false, child: like),
        ),
        child,
      ],
    ),
  );
}

class _Reading extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      spacing: 16,
      children: [
        const CircularProgressIndicator(),
        Text(
          context.l10n.libraryReading,
          style: TextStyle(color: GrColors.of(context).t2),
        ),
      ],
    ),
  );
}

/// The listing is read again; the grid stays as it is meanwhile.
class _Updating extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 6),
    child: Tooltip(
      message: context.l10n.libraryUpdating,
      child: const SizedBox.square(
        dimension: 14,
        child: CircularProgressIndicator(strokeWidth: 2),
      ),
    ),
  );
}

class _UpdateFailed extends StatelessWidget {
  const new({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 0),
      child: Row(
        spacing: 8,
        children: [
          Icon(Icons.error_outline_rounded, size: 17, color: c.danger),
          Flexible(
            child: Text(
              l10n.libraryUpdateFailed,
              style: TextStyle(color: c.t2),
            ),
          ),
          DesktopButton(
            size: DesktopButtonSize.small,
            label: l10n.libraryRetry,
            onPressed: onRetry,
          ),
        ],
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const new({
    required this.icon,
    required this.title,
    required this.body,
    super.key,
    this.action,
  });

  static const titleStyle = TextStyle(
    fontSize: 20,
    fontWeight: FontWeight.w700,
    letterSpacing: -.3,
  );

  final IconData icon;
  final String title;
  final String body;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: Column(
            spacing: 10,
            children: [
              Icon(icon, size: 40, color: c.t3),
              Text(title, textAlign: TextAlign.center, style: titleStyle),
              Text(
                body,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13.5, height: 1.55, color: c.t2),
              ),
              if (action case final action?)
                Padding(padding: const EdgeInsets.only(top: 8), child: action),
            ],
          ),
        ),
      ),
    );
  }
}
