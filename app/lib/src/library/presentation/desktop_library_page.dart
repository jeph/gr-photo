import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/services.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/connection/domain/connect_failure.dart';
import 'package:grphoto/src/connection/domain/connection_controller.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';
import 'package:grphoto/src/connection/presentation/connect_steps.dart';
import 'package:grphoto/src/connection/presentation/desktop_not_connected.dart';
import 'package:grphoto/src/connection/presentation/desktop_wifi_question.dart';
import 'package:grphoto/src/library/domain/library_model.dart';
import 'package:grphoto/src/library/domain/shot.dart';
import 'package:grphoto/src/library/domain/shot_selection.dart';
import 'package:grphoto/src/library/presentation/desktop_shot_download.dart';
import 'package:grphoto/src/library/presentation/desktop_shot_grid.dart';
import 'package:grphoto/src/library/presentation/desktop_shot_panel.dart';
import 'package:grphoto/src/library/presentation/desktop_shot_viewer.dart';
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
import 'package:grphoto/src/shared/widgets/desktop_shortcuts.dart';
import 'package:grphoto/src/shared/widgets/desktop_slider.dart';
import 'package:material_ui/material_ui.dart';

/// The Library in the desktop window: the camera's shots by day, the chosen
/// ones beside them, and what to do with those in the toolbar.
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
  ShotFiles _files = ShotFiles.both;

  /// While the slider is dragged; the settings keep where it is let go.
  double? _draggedSize;

  /// While the line beside the panel is dragged, likewise.
  double? _draggedPanel;

  /// The listing followed last while the viewer is open.
  List<Shot>? _viewed;
  bool _viewing = false;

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
    _focus.dispose();
    super.dispose();
  }

  /// Keeps the selection to the shots the grid shows. While the viewer is
  /// open they stay, except those gone from the camera: a shot whose download
  /// ends would otherwise vanish from under the user when the filter leaves
  /// it out.
  void _follow() {
    final listing = _library.model.shots;
    if (!_viewing) {
      _selection.follow(_library.grid.filtered(_filter)?.shots ?? const []);
      return;
    }
    if (identical(listing, _viewed)) return;
    _viewed = listing;
    final now = {for (final s in listing ?? const <Shot>[]) s.key: s};
    _selection.follow([for (final s in _selection.shots) ?now[s.key]]);
    // The next shot is on show when the one before it is deleted.
    final current = _selection.current;
    if (current != null && !_selection.contains(current)) {
      _selection.select(current.key);
    }
  }

  /// Without the camera because the user chose that, no card is in the way:
  /// Connect is in the toolbar.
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
    setState(() => _filter = filter);
    _follow();
  }

  /// Opens [shot], or the current one; when that is not chosen, the first
  /// that is.
  Future<void> _open([Shot? shot]) async {
    if (_viewing) return;
    final current = _selection.current;
    final opened =
        shot ??
        (current != null && _selection.contains(current)
            ? current
            : _selection.chosenOf(_selection.shots).firstOrNull);
    if (opened == null) return;
    if (opened.key != current?.key) _selection.select(opened.key);
    // It may have left the camera while the menu was open.
    if (_selection.current?.key != opened.key) return;
    setState(() => _viewing = true);
    _viewed = _library.model.shots;
    await DesktopShotViewer.open(context, _selection);
    _viewed = null;
    if (!mounted) return;
    setState(() => _viewing = false);
    _follow();
  }

  void _escape() {
    if (_cardUp && !_cardClosed && !_connection.offlineQuestion) {
      _closeCard();
    } else {
      _selection.clear();
    }
  }

  void _togglePanel() =>
      _settings.shotDetailsShown = !_settings.shotDetailsShown;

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
      for (final key in const [
        LogicalKeyboardKey.space,
        LogicalKeyboardKey.enter,
        LogicalKeyboardKey.numpadEnter,
      ])
        SingleActivator(key, includeRepeats: false): () => unawaited(_open()),
      const SingleActivator(LogicalKeyboardKey.keyI, meta: true): _togglePanel,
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
    final chosen = _selection.chosenOf(filtered?.shots ?? const []);
    final panelShown = _settings.shotDetailsShown;
    // A choice made for other shots must not leave these out unasked.
    final files = hasBothKinds(chosen) ? _files : ShotFiles.both;
    return DesktopScaffold(
      title: l10n.cameraBarLibrary,
      tools: [
        if (hasShots && filtered != null) ..._filters(context, filtered),
        if (hasShots && model.refreshing) const _Updating(),
      ],
      actions: [
        if (serial != null &&
            filtered != null &&
            _notConnected &&
            (!_cardUp || _cardClosed))
          DesktopButton(
            key: const Key('library-connect'),
            size: DesktopButtonSize.small,
            icon: Icons.wifi_rounded,
            label: l10n.camerasConnect,
            onPressed: _connect,
          ),
        if (hasShots) ...[
          _thumbnailSize(context),
          DesktopIconButton(
            key: const Key('library-info'),
            icon: Icons.info_outline_rounded,
            tooltip: l10n.viewerInfo,
            selected: panelShown,
            onPressed: _togglePanel,
          ),
          _downloadButton(
            context,
            serial,
            chosen,
            files,
            panelShown: panelShown,
          ),
        ],
      ],
      sidePanel: hasShots && panelShown
          ? DesktopShotPanel(
              serial: serial,
              chosen: chosen,
              files: files,
              onFiles: (files) => setState(() => _files = files),
              onOpen: () => unawaited(_open()),
              // The viewer plays it itself.
              playable: _shown && !_viewing,
            )
          : null,
      sidePanelSizing: DesktopPanelSizing(
        width: _draggedPanel ?? _settings.shotDetailsWidth,
        onResize: (width) => setState(() => _draggedPanel = width),
        onResizeEnd: _keepPanelWidth,
      ),
      body: _body(context, filtered),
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
          selected: _filter,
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
          selected: f == _filter,
          onPressed: () => _setFilter(f),
        ),
    ];
  }

  Widget _thumbnailSize(BuildContext context) {
    final color = GrColors.of(context).t3;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.photo_size_select_small_rounded, size: 15, color: color),
        SizedBox(
          width: 98,
          child: DesktopSlider(
            key: const Key('library-thumbnail-size'),
            label: context.l10n.libraryDesktopThumbnailSize,
            min: thumbnailSizes.min,
            max: thumbnailSizes.max,
            value: _draggedSize ?? _settings.thumbnailSize,
            onChanged: (v) => setState(() => _draggedSize = v),
            onChangeEnd: (v) {
              _settings.thumbnailSize = v;
              setState(() => _draggedSize = null);
            },
          ),
        ),
      ],
    );
  }

  /// Without the panel, which has the question, it asks which files of
  /// several shots.
  Widget _downloadButton(
    BuildContext context,
    String serial,
    List<Shot> chosen,
    ShotFiles files, {
    required bool panelShown,
  }) {
    const key = Key('library-download');
    final l10n = context.l10n;
    if (chosen.length == 1) {
      return DesktopShotDownloadButton(
        key: key,
        serial: serial,
        shot: chosen.single,
      );
    }
    if (chosen.isEmpty) {
      return DesktopButton.primary(
        key: key,
        icon: Icons.download_rounded,
        label: l10n.viewerDownload,
        onPressed: null,
      );
    }
    final label = l10n.libraryDesktopDownloadCount(
      formatCount(context, chosen.length),
    );
    if (panelShown || !hasBothKinds(chosen)) {
      return DesktopButton.primary(
        key: key,
        icon: Icons.download_rounded,
        label: label,
        onPressed: files.of(chosen).isEmpty
            ? null
            : () => _download(chosen, files),
      );
    }
    return DesktopMenu<ShotFiles>(
      values: ShotFiles.values,
      selected: files,
      labelOf: (f) => f.label(l10n),
      onSelected: (files) {
        setState(() => _files = files);
        _download(chosen, files);
      },
      builder: (context, open) => DesktopButton.primary(
        key: key,
        icon: Icons.download_rounded,
        trailingIcon: Icons.expand_more_rounded,
        label: label,
        onPressed: open,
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
              child: filtered.shots.isEmpty
                  ? _Message(
                      key: const Key('library-empty'),
                      icon: Icons.photo_library_outlined,
                      title: text.title,
                      body: text.body,
                    )
                  : DesktopShotGrid(
                      // Another camera's shots start at their top.
                      key: ValueKey(serial),
                      serial: serial,
                      shots: filtered.shots,
                      selection: _selection,
                      thumbnailSize: _draggedSize ?? _settings.thumbnailSize,
                      viewing: _viewing,
                      onOpen: (shot) => unawaited(_open(shot)),
                      onPointer: _focus.requestFocus,
                      commands: (shot) =>
                          _commands(context, serial, filtered.shots, shot),
                    ),
            ),
          ],
        ),
        if (_cardUp && !_cardClosed) _card(context),
      ],
    );
  }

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

  /// For a right click on [clicked]: to open that one, and to download the
  /// shots chosen, of which it is one.
  List<DesktopMenuAction> _commands(
    BuildContext context,
    String serial,
    List<Shot> shots,
    Shot clicked,
  ) {
    final l10n = context.l10n;
    final chosen = _selection.chosenOf(shots);
    return [
      DesktopMenuAction(
        label: l10n.libraryDesktopOpen,
        onSelected: () => unawaited(_open(clicked)),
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
