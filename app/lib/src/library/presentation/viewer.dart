import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/downloads/domain/download_engine.dart';
import 'package:grphoto/src/geotag/domain/geotag_controller.dart';
import 'package:grphoto/src/library/domain/library_model.dart';
import 'package:grphoto/src/library/domain/shot.dart';
import 'package:grphoto/src/library/presentation/library_context.dart';
import 'package:grphoto/src/library/presentation/shot_download.dart';
import 'package:grphoto/src/library/presentation/shot_facts.dart';
import 'package:grphoto/src/library/presentation/shot_image_control.dart';
import 'package:grphoto/src/library/presentation/shot_over_details.dart';
import 'package:grphoto/src/library/presentation/shot_pages.dart';
import 'package:grphoto/src/looks/presentation/look_spec.dart';
import 'package:grphoto/src/map/presentation/photo_map.dart';
import 'package:grphoto/src/navigation/presentation/camera_top_bar.dart';
import 'package:grphoto/src/shared/format/format.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/group.dart';
import 'package:grphoto/src/shared/widgets/skeleton.dart';
import 'package:grphoto/src/shared/widgets/window_layout.dart';
import 'package:grphoto/src/shared/window/window_pose.dart';
import 'package:material_ui/material_ui.dart';

/// Full-screen viewer of [shots], which opens without their details. On the
/// closed foldable iPhone they show from the start \[design\]: a photo is as
/// wide as that window, which leaves the room below it for them. On the open
/// one they are the second page at its fold ([pagesAtFold]) \[design\]; an
/// Android foldable keeps them below the shot.
///
/// The viewer follows the camera's listing: a shot that leaves it leaves the
/// swipe list, and the viewer closes once none is left, or when the Library
/// switches to another camera \[design\]. A picture just taken in live view is
/// in no listing yet: it stays until one has it.
class ShotViewer extends StatefulWidget {
  const new({required this.shots, required this.initialIndex, super.key});

  final List<Shot> shots;
  final int initialIndex;

  @override
  State<ShotViewer> createState() => _ShotViewerState();
}

class _ShotViewerState extends State<ShotViewer>
    with
        TickerProviderStateMixin,
        _ShotPages<ShotViewer>,
        _ViewerChrome<ShotViewer> {
  late final LibraryContext _library = Provided.of(context);

  /// The camera of [_shots]: the listing's camera when the viewer opened.
  late final String? _serial;

  /// [ShotViewer.shots] not known to have left the listing, in their
  /// order, as the listing has them now.
  @override
  late final List<Shot> _shots = [...widget.shots];

  @override
  int get _firstIndex => widget.initialIndex;

  /// Keys of the [_shots] a listing has had: these leave with the listing.
  final Set<String> _listed = {};

  /// The listing [_shots] were last matched against: the library reports far
  /// more than new listings.
  List<Shot>? _followed;

  /// Whether the window the viewer opened in decided [_infoShown].
  bool _opened = false;

  /// Nothing is left to show: the route is on its way out.
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    _serial = _library.model.serial;
    if (_library.model.shots case final listing?) {
      final keys = {for (final s in listing) s.key};
      _listed.addAll(widget.shots.map((s) => s.key).where(keys.contains));
    }
    _library.model.addListener(_followListing);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_opened) return;
    _opened = true;
    // \[design\] The closed foldable iPhone: the details start in place.
    if (VerticalBar.of(context) != null && pagesAtFold(context) == null) {
      _infoShown = true;
      _immersion.value = 0;
    }
  }

  @override
  void dispose() {
    _library.model.removeListener(_followListing);
    _giveBackSystemUi();
    super.dispose();
  }

  /// Takes each shot as [_serial]'s listing has it now and drops those that
  /// left it; a dropped shown shot gives way to the next one kept, or else to
  /// the last. Dropping settles the page on [_index] at once, as a swipe under
  /// way was measured against pages that moved. Without a listing (still being
  /// read) the shots stay.
  void _followListing() {
    if (_closing) return;
    final model = _library.model;
    if (model.serial != _serial) {
      _close();
      return;
    }
    final listing = model.shots;
    if (listing == null || identical(listing, _followed)) return;
    _followed = listing;
    final listed = {for (final s in listing) s.key: s};
    _listed.addAll(_shots.map((s) => s.key).where(listed.containsKey));
    // As the listing has it, itself while no listing has had it, or null
    // once it left the listing.
    Shot? now(Shot s) => listed[s.key] ?? (_listed.contains(s.key) ? null : s);
    final kept = [for (final s in _shots) ?now(s)];
    if (listEquals(kept, _shots)) return;
    if (kept.isEmpty) {
      _close();
      return;
    }
    final shown = _shots[_index];
    final keptBefore = _shots.take(_index).where((s) => now(s) != null).length;
    final index = min(keptBefore, kept.length - 1);
    final dropped = kept.length != _shots.length;
    setState(() {
      _shots
        ..clear()
        ..addAll(kept);
      _index = index;
      // A changed shot gets a new page (keyed by the shot), unzoomed.
      if (kept[index] != shown) _photoHeld = false;
    });
    if (dropped && _pages.hasClients) _pages.jumpToPage(index);
    if (kept[index] != shown) _onShown(kept[index]);
  }

  /// Closes the viewer's route, also when another route covers it.
  void _close() {
    setState(() => _closing = true);
    _setHeaderShown(true);
    final route = ModalRoute.of(context);
    if (route == null) return;
    final navigator = Navigator.of(context);
    if (route.isCurrent) {
      navigator.pop();
    } else {
      navigator.removeRoute(route);
    }
  }

  @override
  void _onShown(Shot shot) {
    if (shot.isVideo) _setHeaderShown(true);
  }

  @override
  Widget build(BuildContext context) {
    if (_closing) {
      return Scaffold(appBar: AppBar(leading: const BackButton()));
    }
    final serial = _serial;
    return _buildViewer(
      context,
      library: _library,
      serial: serial,
      shot: _shots[_index],
      pages: serial == null
          ? const SizedBox.shrink()
          : _buildPages(
              serial: serial,
              immersed: _immersed,
              headerVisibility: _headerVisibility,
              onPhotoTap: _onPhotoTap,
            ),
    );
  }
}

/// What the viewer and the Library's [ShotPane] with the whole window share:
/// the shot with or without its details, and the header over it.
mixin _ViewerChrome<W extends StatefulWidget> on _ShotPages<W>, TickerProvider {
  /// Keeps the pages' state (zoom, playback) when a fold comes or goes and
  /// the details change sides.
  final GlobalKey _shotKey = GlobalKey();

  bool _infoShown = false;

  /// Always true with the details ([_infoShown]), which are reached from the
  /// header, and on a movie, whose page takes taps for playback: a tap there
  /// could not bring the header back.
  bool _headerShown = true;

  /// 0 with the details in place, 1 once the shot has the whole screen
  /// (not [_infoShown]).
  late final AnimationController _immersion;
  late final CurvedAnimation _immersed;

  /// 0 with the header away, 1 with it in place ([_headerShown]).
  late final AnimationController _headerVisibility;

  /// The app's own status bar style, to give back when the shot leaves the
  /// whole screen: the Library has no app bar and would not set it itself.
  late SystemUiOverlayStyle _appStatusBar;

  @override
  void initState() {
    super.initState();
    _immersion = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 250),
      value: 1,
    );
    _immersed = CurvedAnimation(
      parent: _immersion,
      curve: Curves.easeInOutCubic,
    );
    _headerVisibility = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 150),
      value: 1,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final brightness = Theme.of(context).brightness;
    _appStatusBar = SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarBrightness: brightness,
      statusBarIconBrightness: brightness == Brightness.dark
          ? Brightness.light
          : Brightness.dark,
      systemStatusBarContrastEnforced: false,
    );
  }

  @override
  void dispose() {
    _immersed.dispose();
    _immersion.dispose();
    _headerVisibility.dispose();
    super.dispose();
  }

  void _giveBackSystemUi() {
    if (!_headerShown) _showSystemBars();
    SystemChrome.setSystemUIOverlayStyle(_appStatusBar);
  }

  void _onPhotoTap() {
    if (_infoShown) {
      _setInfoShown(false);
    } else {
      _setHeaderShown(!_headerShown);
    }
  }

  void _setInfoShown(bool shown) {
    if (shown == _infoShown) return;
    setState(() => _infoShown = shown);
    _animate(_immersion, forward: !shown);
  }

  /// Shows or hides the header and, with it, the system's bars, which are
  /// edge to edge when shown, as in the rest of the app.
  void _setHeaderShown(bool shown) {
    if (shown == _headerShown) return;
    setState(() => _headerShown = shown);
    _animate(_headerVisibility, forward: shown);
    if (shown) {
      _showSystemBars();
    } else {
      unawaited(
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky),
      );
    }
  }

  /// Runs [controller] to its end ([forward]) or back to its start, at once
  /// when the platform asks for less motion. Its status then says which it
  /// reached; `animateTo` would end completed at either.
  void _animate(AnimationController controller, {required bool forward}) {
    if (MediaQuery.disableAnimationsOf(context)) {
      controller.value = forward ? 1 : 0;
    } else if (forward) {
      controller.forward();
    } else {
      controller.reverse();
    }
  }

  void _showSystemBars() =>
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));

  Widget _inBar(Widget button) => FadeTransition(
    opacity: _headerVisibility,
    child: IgnorePointer(ignoring: !_headerShown, child: button),
  );

  /// The whole window for [shot], of the camera [serial]. [pages] are built
  /// with [_immersed] and [_headerVisibility], and [context] has the window's
  /// insets. With [onExitFullScreen], Back is Exit full screen.
  Widget _buildViewer(
    BuildContext context, {
    required LibraryContext library,
    required String? serial,
    required Shot shot,
    required Widget pages,
    VoidCallback? onExitFullScreen,
  }) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    final bar = VerticalBar.of(context);
    final book = bar == null ? null : pagesAtFold(context);
    final media = MediaQuery.of(context);
    // A window with a vertical bar has no inset at its top, where the
    // display's corners are rounded.
    final headerTop = bar == null
        ? media.padding.top
        : max(media.padding.top, StatusBandBar.cornerMargin);
    final headerHeight = headerTop + kToolbarHeight;
    return ListenableBuilder(
      listenable: Listenable.merge([library.model, library.engine]),
      builder: (context, _) {
        for (final f in shot.files) {
          unawaited(library.model.ensureInfo(f));
        }
        final download = serial == null
            ? null
            : _DownloadAction(
                key: const ValueKey('viewer-download'),
                serial: serial,
                shot: shot,
                engine: library.engine,
                look: bar == null ? _DownloadLook.header : _DownloadLook.bar,
              );
        final shotUnderHeader = Column(
          key: _shotKey,
          children: [
            // The header's room, which a shot with the whole screen
            // takes: the header lies over it then.
            AnimatedBuilder(
              animation: _immersed,
              builder: (context, _) =>
                  SizedBox(height: headerHeight * (1 - _immersed.value)),
            ),
            Expanded(child: pages),
          ],
        );
        final details = SafeArea(
          top: false,
          bottom: false,
          child: _Details(shot: shot, model: library.model),
        );
        final map = _ShotMap(serial: serial, shot: shot, model: library.model);
        return BarColumn(
          buttons: [
            if (bar != null) ...[
              _inBar(
                onExitFullScreen == null
                    ? RoundIconButton(
                        key: const Key('viewer-back'),
                        icon: Icons.arrow_back_ios_new_rounded,
                        iconSize: 16,
                        label: MaterialLocalizations.of(context)
                            .backButtonTooltip,
                        onTap: () => Navigator.of(context).maybePop(),
                      )
                    : RoundIconButton(
                        key: const Key('viewer-exit-full-screen'),
                        icon: Icons.fullscreen_exit_rounded,
                        iconSize: 20,
                        label: l10n.viewerExitFullScreen,
                        onTap: onExitFullScreen,
                      ),
              ),
              _inBar(
                Semantics(
                  selected: _infoShown,
                  child: RoundIconButton(
                    key: const Key('viewer-info'),
                    icon: _infoShown
                        ? Icons.info_rounded
                        : Icons.info_outline_rounded,
                    label: l10n.viewerInfo,
                    color: _infoShown ? c.invBg : null,
                    iconColor: _infoShown ? c.invFg : null,
                    onTap: () => _setInfoShown(!_infoShown),
                  ),
                ),
              ),
              if (download != null) _inBar(download),
            ],
          ],
          child: Scaffold(
            body: AnimatedBuilder(
              animation: _immersed,
              builder: (context, child) => ColoredBox(
                color: Colors.black.withValues(alpha: _immersed.value),
                child: child,
              ),
              child: MediaQuery(
                data: media.copyWith(
                  padding: media.padding.copyWith(top: headerTop),
                ),
                // Beside the vertical bar, not under it.
                child: SafeArea(
                  top: false,
                  bottom: false,
                  left: bar?.side == BarSide.left,
                  right: bar?.side == BarSide.right,
                  child: Stack(
                    children: [
                      if (book == null)
                        // With a map below the details the column is
                        // taller than the screen.
                        LayoutBuilder(
                          builder: (context, viewer) => SingleChildScrollView(
                            key: const Key('viewer-scroll'),
                            // A zoomed photo keeps drags to itself.
                            physics: _photoHeld
                                ? const NeverScrollableScrollPhysics()
                                : null,
                            child: ShotOverDetails(
                              height: viewer.maxHeight,
                              belowShown:
                                  MediaQuery.paddingOf(context).bottom +
                                  _mapPeek,
                              shot: shotUnderHeader,
                              details: _DetailsBar(
                                immersed: _immersed,
                                child: details,
                              ),
                              below: _DetailsBar(
                                immersed: _immersed,
                                child: map,
                              ),
                            ),
                          ),
                        )
                      else
                        _ShotBesideDetails(
                          immersed: _immersed,
                          book: book,
                          top: headerHeight,
                          shot: shotUnderHeader,
                          details: SingleChildScrollView(
                            key: const Key('viewer-details-scroll'),
                            child: Column(children: [details, map]),
                          ),
                        ),
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        child: _Header(
                          shown: _headerShown,
                          visibility: _headerVisibility,
                          immersed: _immersed,
                          shot: shot,
                          model: library.model,
                          buttonsInBar: bar != null,
                          infoShown: _infoShown,
                          onInfo: () => _setInfoShown(!_infoShown),
                          onExitFullScreen: onExitFullScreen,
                          download: bar == null ? download : null,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// What the viewer and the Library's pane ([ShotPane]) share: the pages
/// their shots are swiped through, and which of them shows.
mixin _ShotPages<W extends StatefulWidget> on State<W> {
  List<Shot> get _shots;

  int get _firstIndex;

  late final PageController _pages;

  late int _index;

  /// The photo shown keeps drags to itself ([PhotoPage.onHold]) instead of
  /// letting them swipe to another shot.
  bool _photoHeld = false;

  /// [shot] came to show instead of another.
  void _onShown(Shot shot);

  // Set here and not when first read: the pane's first index is its
  // controller's, which has moved on by the time a shot is swiped to.
  @override
  void initState() {
    super.initState();
    _index = _firstIndex;
    _pages = PageController(initialPage: _index);
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _onPhotoHold(bool held) {
    if (held == _photoHeld) return;
    // A swipe between shots that is under way goes on: stopped, it would
    // leave the pages between two shots.
    if (held &&
        _pages.hasClients &&
        _pages.position.isScrollingNotifier.value) {
      return;
    }
    setState(() => _photoHeld = held);
  }

  void _onPageChanged(int index) {
    // Also reported after a jump to [_index].
    if (index == _index) return;
    setState(() {
      _index = index;
      _photoHeld = false;
    });
    _onShown(_shots[index]);
  }

  Widget _buildPages({
    required String serial,
    required Animation<double> immersed,
    required Animation<double> headerVisibility,
    required VoidCallback? onPhotoTap,
  }) => PageView.builder(
    controller: _pages,
    physics: _photoHeld
        ? const NeverScrollableScrollPhysics()
        : const PageScrollPhysics(),
    itemCount: _shots.length,
    onPageChanged: _onPageChanged,
    // A page whose shot stays keeps its state (zoom, playback) when shots
    // before it come or go.
    findChildIndexCallback: (key) {
      final i = _shots.indexWhere((s) => ValueKey(s) == key);
      return i < 0 ? null : i;
    },
    itemBuilder: (context, i) {
      final s = _shots[i];
      return s.isVideo
          ? VideoPage(
              key: ValueKey(s),
              serial: serial,
              shot: s,
              active: i == _index,
              immersed: immersed,
            )
          : PhotoPage(
              key: ValueKey(s),
              serial: serial,
              shot: s,
              immersed: immersed,
              headerVisibility: headerVisibility,
              onHold: _onPhotoHold,
              onTap: onPhotoTap,
            );
    },
  );
}

/// The narrowest page put beside another at a fold \[design\]: a small
/// phone's width, for three columns of the grid or a shot with its details.
const _leastPageAtFold = 320.0;

/// The pages either side of an upright fold ([WindowFold.book]) in a window
/// with a [VerticalBar], each with the window's inset on its side unless that
/// is the bar's strip. Null in a window that is one page. [context] must have
/// the window's insets.
BookFold? pagesAtFold(BuildContext context) {
  final book = WindowFold.book(context, leastPage: _leastPageAtFold);
  if (book == null) return null;
  final insets = MediaQuery.paddingOf(context);
  final barSide = VerticalBar.of(context)?.side;
  final left = barSide == BarSide.left ? 0.0 : insets.left;
  final right = barSide == BarSide.right ? 0.0 : insets.right;
  final leftFirst = Directionality.of(context) == TextDirection.ltr;
  return BookFold(
    first: book.first + (leftFirst ? left : right),
    gap: book.gap,
    second: book.second + (leftFirst ? right : left),
  );
}

/// Which of the grid's shots the Library's [ShotPane] shows, and whether it
/// has the whole window.
final class ShotPaneController extends ChangeNotifier {
  List<Shot> _shots = const [];
  int _index = 0;
  bool _open = false;
  bool _fullScreen = false;

  /// The grid's shots as they were when the pane last followed them.
  List<Shot> get shots => _shots;

  /// Which of [shots] the pane shows, or showed last.
  int get index => _index;

  bool get isOpen => _open;

  /// The shot shown has the whole window, or is on its way there.
  bool get isFullScreen => _fullScreen;

  /// The shot the pane shows; null while it is closed.
  Shot? get shown => _open ? _shots[_index] : null;

  void show(List<Shot> shots, int index) {
    if (_open && identical(shots, _shots) && index == _index) return;
    _shots = shots;
    _index = index;
    _open = true;
    notifyListeners();
  }

  void moveTo(int index) {
    if (!_open || index == _index) return;
    _index = index;
    notifyListeners();
  }

  /// Takes [shots], the grid's as they are now. A shown shot that left the
  /// grid gives way to the next one that stayed, or else to the last one
  /// before it; the pane closes when none is left.
  void follow(List<Shot> shots) {
    if (!_open || identical(shots, _shots)) return;
    final place = nearestPlace(_shots, _index, placesByKey(shots));
    if (place == null) {
      _open = false;
      _fullScreen = false;
    } else {
      _shots = shots;
      _index = place;
    }
    notifyListeners();
  }

  void enterFullScreen() {
    if (!_open || _fullScreen) return;
    _fullScreen = true;
    notifyListeners();
  }

  void exitFullScreen() {
    if (!_fullScreen) return;
    _fullScreen = false;
    notifyListeners();
  }

  void close() {
    if (!_open) return;
    _open = false;
    _fullScreen = false;
    notifyListeners();
  }
}

/// The shape of the room [ShotPane] gives its shot \[design\]: the
/// sensor's, so a photo taken with the camera held level fills the page's
/// width.
const double _paneShotShape = 3 / 2;

/// A shot beside the Library's grid, on the second page at a fold
/// ([pagesAtFold]). A swipe moves through the grid's shots; a tap on a photo
/// does nothing, as a tap on a movie is for playback \[design\].
///
/// Full screen grows the shot from its place to the whole window and back
/// \[design\]. Its pages are the same ones all along, so zoom and playback
/// carry on. Where the window stops being two pages meanwhile ([besideGrid]
/// unset), the shot keeps the whole window, and leaving it closes the pane:
/// there is no page beside the grid to go back to.
class ShotPane extends StatefulWidget {
  const new({required this.controller, required this.besideGrid, super.key});

  /// Must stay the same one for as long as the pane is there.
  final ShotPaneController controller;

  /// The pane is the second of two pages, beside the grid; unset, it is
  /// there only for a shot with the whole window.
  final bool besideGrid;

  @override
  State<ShotPane> createState() => _ShotPaneState();
}

class _ShotPaneState extends State<ShotPane>
    with
        TickerProviderStateMixin,
        _ShotPages<ShotPane>,
        _ViewerChrome<ShotPane> {
  late final LibraryContext _library = Provided.of(context);

  /// The shot at [_index] when the controller last said which shows.
  late Shot? _shown = widget.controller.shown;

  /// What the controller last said of [ShotPaneController.isFullScreen].
  bool _fullScreen = false;

  /// Keeps the pages' state (zoom, playback) as they move between the pane
  /// and the whole window.
  final GlobalKey _pagesKey = GlobalKey();

  /// The pages' place in the pane, which keeps its size while they are away.
  final GlobalKey _placeKey = GlobalKey();

  final _wholeWindow = OverlayPortalController();

  /// 0 with the shot in its place in the pane, 1 with the whole window. The
  /// pane is rebuilt when the shot sets off and when it arrives, which is
  /// when its pages change parents.
  late final AnimationController _expansion;
  late final CurvedAnimation _expanded;

  /// Where the shot leaves the whole window from, in the overlay: beside its
  /// details, when they showed. Null while it grows.
  Rect? _leavingFrom;

  @override
  List<Shot> get _shots => widget.controller.shots;

  @override
  int get _firstIndex => widget.controller.index;

  @override
  void initState() {
    super.initState();
    _expansion = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    )..addStatusListener(_onExpansion);
    _expanded = CurvedAnimation(
      parent: _expansion,
      curve: Curves.easeInOutCubic,
    );
    widget.controller.addListener(_onController);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onController);
    // Closed while the shot had the whole window.
    if (_fullScreen) _giveBackSystemUi();
    _expanded.dispose();
    _expansion.dispose();
    super.dispose();
  }

  /// Shows the shot the controller is at. One that was not swiped to has its
  /// page jumped to, which ends a swipe under way.
  void _onController() {
    final controller = widget.controller;
    final shown = controller.shown;
    // Closed: the Library takes the pane away.
    if (shown == null) return;
    if (controller.isFullScreen != _fullScreen) {
      if (controller.isFullScreen) {
        _enterFullScreen();
      } else {
        _exitFullScreen();
      }
    }
    final index = controller.index;
    final moved = index != _index;
    setState(() {
      _index = index;
      // Another shot has another page (keyed by the shot), unzoomed.
      if (shown != _shown) _photoHeld = false;
      _shown = shown;
    });
    if (moved && _pages.hasClients) _pages.jumpToPage(index);
  }

  /// Grows the shot to the whole window, without its details; the header
  /// comes once it has arrived.
  void _enterFullScreen() {
    _fullScreen = true;
    _leavingFrom = null;
    _infoShown = false;
    _immersion.value = 1;
    _headerShown = true;
    _headerVisibility.value = 0;
    _wholeWindow.show();
    _animate(_expansion, forward: true);
  }

  void _exitFullScreen() {
    _fullScreen = false;
    if (_expansion.isCompleted) _leavingFrom = _inOverlay(_pagesKey);
    _giveBackSystemUi();
    _headerShown = true;
    _animate(_expansion, forward: false);
  }

  void _onExpansion(AnimationStatus status) {
    if (status.isCompleted) _animate(_headerVisibility, forward: true);
    if (status.isDismissed) _wholeWindow.hide();
    setState(() {});
  }

  /// The box of [key] in the overlay over the Library; null while it is not
  /// laid out.
  Rect? _inOverlay(GlobalKey key) {
    final box = key.currentContext?.findRenderObject();
    final overlay = Overlay.of(context).context.findRenderObject();
    if (box is! RenderBox || overlay is! RenderBox || !box.hasSize) {
      return null;
    }
    return box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
  }

  @override
  void _onShown(Shot shot) {
    widget.controller.moveTo(_index);
    if (shot.isVideo) _setHeaderShown(true);
  }

  @override
  Widget build(BuildContext context) {
    final library = _library;
    final serial = library.model.serial;
    final shot = widget.controller.shown;
    // Closed, or its camera gone: the Library is taking the pane away.
    if (shot == null || serial == null) return const SizedBox.shrink();
    final inPlace = _expansion.isDismissed;
    final arrived = _expansion.isCompleted;
    // The same under either parent, so that they keep their state when
    // they move between them.
    final pages = KeyedSubtree(
      key: _pagesKey,
      child: _buildPages(
        serial: serial,
        // In its place the details are always in place, and there is no
        // header.
        immersed: inPlace
            ? kAlwaysDismissedAnimation
            : arrived
            ? _immersed
            : _expanded,
        headerVisibility: inPlace
            ? kAlwaysCompleteAnimation
            : _headerVisibility,
        onPhotoTap: arrived ? _onPhotoTap : null,
      ),
    );
    return OverlayPortal(
      controller: _wholeWindow,
      overlayChildBuilder: (context) => MediaQuery(
        // The window's, as the viewer has them: not the pane's, nor the
        // Library's, which keeps room for its tab bar.
        data: MediaQuery.of(Overlay.of(context).context),
        child: Builder(
          builder: (context) => arrived
              ? _buildViewer(
                  context,
                  library: library,
                  serial: serial,
                  shot: shot,
                  pages: pages,
                  onExitFullScreen: widget.controller.exitFullScreen,
                )
              : _buildFlight(context, pages),
        ),
      ),
      // Keeps a screen reader to the shot while it is away from its place,
      // as a route would. The block is out here because the shot's semantics
      // hang off this portal: one in them would hide them with the Library.
      child: BlockSemantics(
        blocking: !inPlace,
        child: widget.besideGrid
            // Keeps the pane's state, its scroll offset above all.
            ? Offstage(
                offstage: arrived,
                child: _buildPane(
                  library: library,
                  serial: serial,
                  shot: shot,
                  inPlace: inPlace ? pages : null,
                ),
              )
            : const SizedBox.shrink(),
      ),
    );
  }

  /// [pages] between their [_placeKey] in the pane and the whole window, on a
  /// ground that covers the Library as the shot grows \[design\].
  Widget _buildFlight(BuildContext context, Widget pages) {
    final insets = MediaQuery.paddingOf(context);
    final barSide = VerticalBar.of(context)?.side;
    final ground = Color.alphaBlend(
      Colors.black.withValues(alpha: _immersed.value),
      Theme.of(context).scaffoldBackgroundColor,
    );
    return AbsorbPointer(
      child: AnimatedBuilder(
        animation: _expanded,
        // Laid out after the pane, so the place is where this frame has
        // it.
        builder: (context, _) => LayoutBuilder(
          builder: (context, box) {
            final grown = _expanded.value;
            // Beside the vertical bar, as the viewer has it.
            final whole =
                _leavingFrom ??
                Rect.fromLTRB(
                  barSide == BarSide.left ? insets.left : 0,
                  0,
                  box.maxWidth - (barSide == BarSide.right ? insets.right : 0),
                  box.maxHeight,
                );
            return ColoredBox(
              color: ground.withValues(alpha: grown),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Positioned.fromRect(
                    rect: Rect.lerp(
                      _inOverlay(_placeKey) ?? whole,
                      whole,
                      grown,
                    )!,
                    child: pages,
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  /// [inPlace] is the shot's pages while they are in the pane.
  Widget _buildPane({
    required LibraryContext library,
    required String serial,
    required Shot shot,
    required Widget? inPlace,
  }) {
    final c = GrColors.of(context);
    final leftFirst = Directionality.of(context) == TextDirection.ltr;
    // The window's inset on the side of the fold is the other page's.
    return MediaQuery.removePadding(
      context: context,
      removeLeft: leftFirst,
      removeRight: !leftFirst,
      child: ListenableBuilder(
        listenable: Listenable.merge([library.model, library.engine]),
        builder: (context, _) {
          for (final f in shot.files) {
            unawaited(library.model.ensureInfo(f));
          }
          return SafeArea(
            bottom: false,
            child: SingleChildScrollView(
              key: const Key('shot-pane-scroll'),
              // A zoomed photo keeps drags to itself.
              physics: _photoHeld ? const NeverScrollableScrollPhysics() : null,
              child: Column(
                children: [
                  AspectRatio(
                    key: _placeKey,
                    aspectRatio: _paneShotShape,
                    child: inPlace,
                  ),
                  Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(20, 12, 8, 0),
                    child: Row(
                      children: [
                        Expanded(
                          child: _ShotName(
                            shot: shot,
                            model: library.model,
                            color: c.t1,
                            detailColor: c.t2,
                            alignment: CrossAxisAlignment.start,
                          ),
                        ),
                        const SizedBox(width: 12),
                        _DownloadAction(
                          key: const ValueKey('pane-download'),
                          serial: serial,
                          shot: shot,
                          engine: library.engine,
                          look: _DownloadLook.labelled,
                        ),
                        IconButton(
                          key: const Key('pane-full-screen'),
                          tooltip: context.l10n.viewerFullScreen,
                          onPressed: widget.controller.enterFullScreen,
                          icon: const Icon(Icons.fullscreen_rounded),
                        ),
                      ],
                    ),
                  ),
                  _Details(shot: shot, model: library.model),
                  _ShotMap(serial: serial, shot: shot, model: library.model),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// The viewer's two pages at a fold ([pagesAtFold]): the [shot], and its
/// [details], which begin [top] down the window. As [immersed] goes to 1 the
/// shot grows across the fold and the details leave by the far edge. Away,
/// they are not built: they would ask the camera for the photo's Image
/// Control and draw a map that nothing shows.
class _ShotBesideDetails extends StatelessWidget {
  const new({
    required this.immersed,
    required this.book,
    required this.top,
    required this.shot,
    required this.details,
  });

  final Animation<double> immersed;
  final BookFold book;
  final double top;
  final Widget shot;
  final Widget details;

  @override
  Widget build(BuildContext context) {
    final leftFirst = Directionality.of(context) == TextDirection.ltr;
    final acrossFold = book.gap + book.second;
    final secondPage = Padding(
      padding: EdgeInsetsDirectional.only(start: book.gap, top: top),
      // The window's inset on the side of the fold is the first page's.
      child: MediaQuery.removePadding(
        context: context,
        removeLeft: leftFirst,
        removeRight: !leftFirst,
        child: details,
      ),
    );
    return AnimatedBuilder(
      animation: immersed,
      builder: (context, _) => Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: shot),
          if (!immersed.isCompleted)
            ClipRect(
              child: SizedBox(
                width: acrossFold * (1 - immersed.value),
                // At its full width whatever shows of it, so it slides
                // instead of being laid out again narrower.
                child: OverflowBox(
                  alignment: AlignmentDirectional.topStart,
                  minWidth: acrossFold,
                  maxWidth: acrossFold,
                  child: secondPage,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The viewer's header. Over a shot that has the whole screen ([immersed] at
/// 1) it is white on a scrim, so it reads on a bright photo and a dark one;
/// above a shot with its details it is the app's bar. Back is Exit full
/// screen where [onExitFullScreen] is given.
class _Header extends StatelessWidget {
  const new({
    required this.shown,
    required this.visibility,
    required this.immersed,
    required this.shot,
    required this.model,
    required this.buttonsInBar,
    required this.infoShown,
    required this.onInfo,
    required this.onExitFullScreen,
    required this.download,
  });

  /// Where [visibility] is heading: a header on its way out takes no taps.
  final bool shown;

  final Animation<double> visibility;

  final Animation<double> immersed;
  final Shot shot;
  final LibraryModel model;

  /// Back, Info and Download stand in the window's [VerticalBar], not
  /// here.
  final bool buttonsInBar;
  final bool infoShown;
  final VoidCallback onInfo;
  final VoidCallback? onExitFullScreen;
  final Widget? download;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    return IgnorePointer(
      ignoring: !shown,
      child: AnimatedBuilder(
        animation: Listenable.merge([visibility, immersed]),
        builder: (context, _) {
          final foreground = Color.lerp(c.t1, Colors.white, immersed.value);
          return Offstage(
            offstage: visibility.isDismissed,
            child: Opacity(
              opacity: visibility.value,
              child: AppBar(
                automaticallyImplyLeading: !buttonsInBar,
                leading: buttonsInBar
                    ? null
                    : onExitFullScreen == null
                    ? const BackButton()
                    : IconButton(
                        key: const Key('viewer-exit-full-screen'),
                        tooltip: context.l10n.viewerExitFullScreen,
                        onPressed: onExitFullScreen,
                        icon: const Icon(Icons.fullscreen_exit_rounded),
                      ),
                centerTitle: buttonsInBar ? false : null,
                titleSpacing: buttonsInBar ? 20 : null,
                foregroundColor: foreground,
                backgroundColor: Color.lerp(
                  c.bg,
                  GrColors.photoBadgeScrim,
                  immersed.value,
                ),
                title: _ShotName(
                  shot: shot,
                  model: model,
                  color: foreground,
                  detailColor: Color.lerp(c.t2, Colors.white70, immersed.value),
                  alignment: buttonsInBar
                      ? CrossAxisAlignment.start
                      : CrossAxisAlignment.center,
                ),
                actions: [
                  if (!buttonsInBar) ...[
                    IconButton(
                      key: const Key('viewer-info'),
                      tooltip: context.l10n.viewerInfo,
                      isSelected: infoShown,
                      onPressed: onInfo,
                      icon: const Icon(Icons.info_outline_rounded),
                      selectedIcon: const Icon(Icons.info_rounded),
                    ),
                    ?download,
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// A shot's name over when it was taken and where it is stored.
class _ShotName extends StatelessWidget {
  const new({
    required this.shot,
    required this.model,
    required this.color,
    required this.detailColor,
    required this.alignment,
  });

  final Shot shot;
  final LibraryModel model;
  final Color? color;

  final Color? detailColor;

  final CrossAxisAlignment alignment;

  @override
  Widget build(BuildContext context) {
    final taken = model.info(shot.primary)?.taken;
    final takenAndStorage = [
      if (taken != null) formatDayTime(context, taken, DateTime.now()),
      ?storageLabel(context, shot.storage),
    ].join(' · ');
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: alignment,
      children: [
        Text(
          shot.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: color,
          ),
        ),
        Text(
          takenAndStorage,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: GrFonts.monoStyle(context, size: 11, color: detailColor),
        ),
      ],
    );
  }
}

/// How much of the map below a shot's details shows before the viewer is
/// scrolled \[design\]: enough to tell that there is a map to scroll to.
const _mapPeek = 64.0;

const _mapHeight = 280.0;

/// The shot's details, or what is below them, which slide off the bottom of
/// the screen as [immersed] goes to 1. Away, they are not built, for the
/// reason [_ShotBesideDetails] gives.
class _DetailsBar extends StatelessWidget {
  const new({required this.immersed, required this.child});

  final Animation<double> immersed;
  final Widget child;

  @override
  Widget build(BuildContext context) => SizeTransition(
    sizeFactor: ReverseAnimation(immersed),
    // The edge next to the shot stays on the shot's.
    alignment: Alignment.topCenter,
    child: AnimatedBuilder(
      animation: immersed,
      builder: (context, child) =>
          immersed.isCompleted ? const SizedBox.shrink() : child!,
      child: child,
    ),
  );
}

/// A map of where the shot was taken: the location the camera saved with it,
/// or else the place background geotagging gives the photo when it is
/// downloaded ([GeotagController.backgroundPlace]), while that is on for the
/// camera. A shot with neither has no map.
class _ShotMap extends StatefulWidget {
  const new({required this.serial, required this.shot, required this.model});

  /// The camera of [shot]; null without one, which has no history to ask.
  final String? serial;
  final Shot shot;
  final LibraryModel model;

  @override
  State<_ShotMap> createState() => _ShotMapState();
}

class _ShotMapState extends State<_ShotMap> {
  late GeotagController _geotag;

  /// The camera, shot and capture time [_fromHistory] was asked for; null
  /// when the history is not asked.
  (String, String, DateTime)? _asked;

  GrPhotoLocation? _fromHistory;

  /// The location the camera saved with the shot: with the file shown, or
  /// with the other half of a pair.
  GrPhotoLocation? get _saved {
    final shot = widget.shot;
    for (final file in [shot.primary, ...shot.files]) {
      final location = widget.model.info(file)?.location;
      if (location != null) return location;
    }
    return null;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _geotag = Provided.of(context);
    _askHistory();
  }

  @override
  void didUpdateWidget(_ShotMap old) {
    super.didUpdateWidget(old);
    // Also when the camera's answer about the shot arrives: the viewer
    // builds again then.
    _askHistory();
  }

  /// Asks the location history where the shot was taken, once. Skips a shot
  /// the camera saved a location with, a movie (which gets none at download)
  /// and a shot whose capture time is not known yet.
  void _askHistory() {
    final shot = widget.shot;
    final serial = widget.serial;
    final taken = widget.model.info(shot.primary)?.taken;
    final asking =
        serial == null || taken == null || shot.isVideo || _saved != null
        ? null
        : (serial, shot.key, taken);
    if (asking == _asked) return;
    _asked = asking;
    _fromHistory = null;
    if (asking == null) return;
    unawaited(_lookUp(asking));
  }

  Future<void> _lookUp((String, String, DateTime) asking) async {
    final (serial, _, taken) = asking;
    final fix = await _geotag.backgroundPlace(serial, taken);
    if (!mounted || asking != _asked || fix == null) return;
    setState(() => _fromHistory = GrPhotoLocation(fix.latitude, fix.longitude));
  }

  @override
  Widget build(BuildContext context) {
    final saved = _saved;
    final place = saved ?? _fromHistory;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (place != null)
          SafeArea(
            top: false,
            bottom: false,
            child: GroupBox(
              key: const Key('viewer-map'),
              margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              children: [
                SizedBox(
                  height: _mapHeight,
                  child: PhotoMap(
                    place: place,
                    // \[design\] The streets around a location the camera
                    // saved; the part of town around one from the history,
                    // which records a place only now and then.
                    zoom: saved != null ? 14 : 12,
                  ),
                ),
              ],
            ),
          ),
        SizedBox(height: MediaQuery.paddingOf(context).bottom),
      ],
    );
  }
}

class _Details extends StatelessWidget {
  const new({required this.shot, required this.model});

  final Shot shot;
  final LibraryModel model;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    final facts = ShotFacts.of(context, shot, model);
    final label = TextStyle(fontSize: 11.5, color: c.t3);
    final value = GrFonts.monoStyle(context, size: 13.5, color: c.t1);
    Widget cell(String title, String text) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: label),
        const SizedBox(height: 3),
        Text(text, style: value),
      ],
    );
    return GroupBox(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          // Cells as wide as their text, which wrap: a third of the row each
          // would cut off a date.
          child: SizedBox(
            width: double.infinity,
            child: Wrap(
              spacing: 24,
              runSpacing: 10,
              children: [
                cell(l10n.viewerFormat, facts.format),
                if (facts.length case final length?)
                  cell(l10n.viewerLength, length)
                else
                  cell(l10n.viewerSize, facts.size),
                cell(l10n.viewerTaken, facts.taken),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  shot.files.map((f) => f.name).join(' + '),
                  style: GrFonts.monoStyle(context),
                ),
              ),
              if (shot.isVideo)
                Text(facts.size, style: GrFonts.monoStyle(context)),
            ],
          ),
        ),
        if (canReadImageControl(context, shot))
          // Read again when the primary changes: a pair whose JPEG left
          // the camera shows its RAW.
          ShotImageControl(
            key: ValueKey(shot.primary.key),
            shot: shot,
            loading: const _ImageControlSkeleton(),
            builder: (context, look, onSaveLook) =>
                _ImageControlRow(look: look, onSaveLook: onSaveLook),
          ),
      ],
    );
  }
}

/// The Image Control the photo was shot with, and Save look.
class _ImageControlRow extends StatelessWidget {
  const new({required this.look, required this.onSaveLook});

  final Look look;

  final VoidCallback? onSaveLook;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      child: Row(
        children: [
          const _ImageControlRowHeight(),
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: c.accent.withValues(alpha: .16),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(Icons.tune_rounded, size: 18, color: c.accent),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.viewerImageControl,
                  style: const TextStyle(fontSize: _imageControlTitleSize),
                ),
                Text(
                  lookSummary(l10n, look),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: _imageControlSummarySize,
                    color: c.t2,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton(
            key: const Key('viewer-save-look'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 36),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              textStyle: const TextStyle(
                fontFamily: GrFonts.ui,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
            onPressed: onSaveLook,
            child: Text(l10n.viewerSaveLook),
          ),
        ],
      ),
    );
  }
}

const _imageControlTitleSize = 14.5;
const _imageControlSummarySize = 12.0;

/// Keeps [_ImageControlRow] and its skeleton at the height of the title over
/// a summary of two lines, so the row replaces the skeleton without moving
/// the photo above.
class _ImageControlRowHeight extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) => const ExcludeSemantics(
    child: SizedBox(
      width: 0,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Spaces: a line without a glyph is laid out a little lower.
          Text(' ', style: TextStyle(fontSize: _imageControlTitleSize)),
          Text(' \n ', style: TextStyle(fontSize: _imageControlSummarySize)),
        ],
      ),
    ),
  );
}

/// [_ImageControlRow] while the camera is asked.
class _ImageControlSkeleton extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) => const Padding(
    key: Key('viewer-image-control-loading'),
    padding: EdgeInsets.fromLTRB(12, 10, 12, 12),
    child: Skeleton(
      child: Row(
        children: [
          _ImageControlRowHeight(),
          SkeletonBox(width: 34, height: 34, radius: 10),
          SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SkeletonLine(width: 96, fontSize: _imageControlTitleSize),
                SkeletonLine(width: 168, fontSize: _imageControlSummarySize),
              ],
            ),
          ),
          SizedBox(width: 8),
          SkeletonBox(width: 92, height: 36, radius: 18),
        ],
      ),
    ),
  );
}

/// Where a [_DownloadAction] stands, which decides its shape.
enum _DownloadLook {
  header,

  bar,

  /// Beside the shot's name in the Library's pane.
  labelled,
}

/// Downloads the shot, as [ShotDownload] says.
class _DownloadAction extends StatelessWidget {
  const new({
    required this.serial,
    required this.shot,
    required this.engine,
    required this.look,
    super.key,
  });

  final String serial;
  final Shot shot;
  final DownloadEngine engine;
  final _DownloadLook look;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final download = ShotDownload.of(
      l10n,
      engine: engine,
      serial: serial,
      shot: shot,
    );
    final ShotDownload(:running, :icon, :label) = download;
    final onTap = download.starter(choose: () => _choose(context));
    Widget ring(Color? color) => ValueListenableBuilder(
      valueListenable: engine.progress,
      builder: (context, p, _) => CircularProgressIndicator(
        value: p.fraction,
        strokeWidth: 2,
        color: color,
        backgroundColor: color?.withValues(alpha: .24),
      ),
    );
    switch (look) {
      case _DownloadLook.header:
        final color = IconTheme.of(context).color;
        return IconButton(
          tooltip: label,
          // The header's colour: the app's own is dark over a photo in
          // the light theme. Fainter, except while downloading: the ring
          // is to be read, though nothing is left to tap for.
          disabledColor: running ? color : color?.withValues(alpha: .38),
          onPressed: onTap,
          icon: running
              ? Stack(
                  alignment: Alignment.center,
                  children: [
                    const Icon(Icons.arrow_downward_rounded, size: 14),
                    SizedBox.square(dimension: 24, child: ring(color)),
                  ],
                )
              : Icon(icon),
        );
      case _DownloadLook.bar:
        final c = GrColors.of(context);
        return Stack(
          alignment: Alignment.center,
          children: [
            RoundIconButton(
              icon: running ? Icons.arrow_downward_rounded : icon,
              iconSize: running ? 14 : 18,
              label: label,
              onTap: onTap,
              iconColor: onTap == null && !running ? c.t3 : null,
            ),
            if (running)
              IgnorePointer(
                child: SizedBox.square(dimension: 24, child: ring(c.t1)),
              ),
          ],
        );
      case _DownloadLook.labelled:
        final c = GrColors.of(context);
        return FilledButton.icon(
          onPressed: onTap,
          style: FilledButton.styleFrom(
            backgroundColor: c.invBg,
            foregroundColor: c.invFg,
            minimumSize: const Size(0, 40),
            padding: const EdgeInsets.symmetric(horizontal: 16),
          ),
          icon: running
              ? Builder(
                  builder: (context) => SizedBox.square(
                    dimension: 16,
                    child: ring(IconTheme.of(context).color),
                  ),
                )
              : Icon(icon, size: 18),
          label: Text(label),
        );
    }
  }

  Future<void> _choose(BuildContext context) async {
    final model = Provided.of<LibraryContext>(context).model;
    final picked = await showModalBottomSheet<List<CameraFile>>(
      context: context,
      showDragHandle: true,
      builder: (context) {
        final l10n = context.l10n;
        final choices = downloadChoices(
          context,
          engine: engine,
          model: model,
          serial: serial,
          shot: shot,
        );
        return SafeArea(
          child: ListView(
            key: const Key('viewer-download-sheet'),
            shrinkWrap: true,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                child: Text(
                  l10n.viewerDownload,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              for (final choice in choices)
                ListTile(
                  key: Key('viewer-download-choice:${choice.name}'),
                  leading: Icon(choice.icon),
                  title: Text(choice.label),
                  subtitle: switch (choice.detail) {
                    final detail? => Text(detail),
                    null => null,
                  },
                  enabled: choice.wanted.isNotEmpty,
                  onTap: () => Navigator.of(context).pop(choice.wanted),
                ),
            ],
          ),
        );
      },
    );
    if (picked == null || picked.isEmpty) return;
    await engine.enqueueFiles(serial, shot, picked);
  }
}
