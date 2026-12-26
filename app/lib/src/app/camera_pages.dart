import 'package:grphoto/src/connection/domain/camera_tab.dart';
import 'package:grphoto/src/connection/domain/connection_controller.dart';
import 'package:grphoto/src/downloads/presentation/download_bar.dart';
import 'package:grphoto/src/library/presentation/library_screen.dart';
import 'package:grphoto/src/looks/domain/looks_model.dart';
import 'package:grphoto/src/looks/presentation/looks_screen.dart';
import 'package:grphoto/src/navigation/presentation/camera_tab_bar.dart';
import 'package:grphoto/src/settings/domain/settings.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/widgets/dock.dart';
import 'package:grphoto/src/shoot/domain/shoot_model.dart';
import 'package:grphoto/src/shoot/presentation/shoot_screen.dart';
import 'package:material_ui/material_ui.dart';

/// The camera's pages, Library, Shoot and Looks (when the camera has
/// Custom slots to load looks into, [ConnectionController.tabs]), switched
/// with the floating tab bar ([ConnectionController.tab]). A page is built
/// the first time it is shown and kept while the pages are open, so
/// switching keeps the Library's scroll position and Shoot's state.
class CameraPages extends StatefulWidget {
  const new({super.key});

  @override
  State<CameraPages> createState() => _CameraPagesState();
}

class _CameraPagesState extends State<CameraPages> {
  late final ConnectionController _connection = Provided.of(context);
  late final ShootModel _shoot = ShootModel(
    connection: _connection,
    settings: Provided.of(context),
  );
  late final LooksModel _looks = LooksModel.camera(
    connection: _connection,
    store: Provided.of(context),
  );
  final Set<CameraTab> _built = {};

  /// The tab last shown; kept while the pages close
  /// ([ConnectionController.tab] is then null).
  CameraTab _tab = CameraTab.library;

  /// Whether the Library's shot beside the grid has the whole window: it
  /// covers the tab bar, which a screen reader then does not reach.
  bool _libraryShotWholeWindow = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_built.isEmpty) {
      _connection.addListener(_onConnection);
      _onConnection();
    }
  }

  void _onConnection() {
    final tab = _connection.tab;
    if (tab != null && (tab != _tab || _built.isEmpty)) {
      _built.add(tab);
      if (mounted) setState(() => _tab = tab);
    }
    _shoot.visible = tab == CameraTab.shoot;
    _looks.visible = tab == CameraTab.looks;
  }

  @override
  void dispose() {
    _connection.removeListener(_onConnection);
    _shoot.dispose();
    _looks.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _shoot,
    builder: (context, _) {
      // Live view is laid out like a camera app: the bar steps aside.
      final bar =
          !(_tab == CameraTab.shoot && _shoot.mode == ShootMode.liveView);
      return DockLayout(
        dock: bar
            ? ExcludeSemantics(
                excluding: _libraryShotWholeWindow,
                child: CameraTabBar(
                  tabs: _connection.tabs,
                  tab: _tab,
                  onSelect: _connection.selectTab,
                ),
              )
            : null,
        child: IndexedStack(
          index: _tab.index,
          children: [
            for (final tab in CameraTab.values)
              TickerMode(
                enabled: tab == _tab,
                child: !_built.contains(tab)
                    ? const SizedBox.shrink()
                    : switch (tab) {
                        CameraTab.library => LibraryScreen(
                          downloadBar: const DownloadBar(),
                          onShotWholeWindow: (wholeWindow) => setState(
                            () => _libraryShotWholeWindow = wholeWindow,
                          ),
                        ),
                        CameraTab.shoot => ShootScreen(model: _shoot),
                        CameraTab.looks => LooksScreen(model: _looks),
                      },
              ),
          ],
        ),
      );
    },
  );
}
