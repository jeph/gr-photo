import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/connection/domain/camera_tab.dart';
import 'package:grphoto/src/connection/domain/connection_controller.dart';
import 'package:grphoto/src/connection/presentation/desktop_not_connected.dart';
import 'package:grphoto/src/looks/domain/looks_model.dart';
import 'package:grphoto/src/looks/presentation/looks_screen.dart';
import 'package:grphoto/src/navigation/domain/desktop_navigation.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/widgets/desktop_scaffold.dart';
import 'package:material_ui/material_ui.dart';

/// Looks in the desktop window: the phone's, with the camera's slots while a
/// camera that has them is connected.
class DesktopLooksPage extends StatefulWidget {
  const new({super.key});

  @override
  State<DesktopLooksPage> createState() => _DesktopLooksPageState();
}

class _DesktopLooksPageState extends State<DesktopLooksPage> {
  late final DesktopNavigation _navigation = Provided.of(context);
  late final ConnectionController _connection = Provided.of(context);
  late bool _hasSlots = _slotsReachable;
  late LooksModel _model = _createModel();

  @override
  void initState() {
    super.initState();
    _navigation.addListener(_onNavigation);
    _connection.addListener(_onConnection);
    _onNavigation();
  }

  bool get _slotsReachable =>
      _connection.tabs.contains(CameraTab.looks) &&
      !_connection.needsConnect(wifi: false);

  LooksModel _createModel() => _hasSlots
      ? LooksModel.camera(connection: _connection, store: Provided.of(context))
      : LooksModel.phone(store: Provided.of(context));

  void _onNavigation() =>
      _model.visible = _navigation.page == DesktopPage.looks;

  /// The camera came or went, or another one was chosen.
  void _onConnection() {
    final hasSlots = _slotsReachable;
    if (hasSlots == _hasSlots) return;
    final old = _model;
    setState(() {
      _hasSlots = hasSlots;
      _model = _createModel();
    });
    _onNavigation();
    WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
  }

  @override
  void dispose() {
    _navigation.removeListener(_onNavigation);
    _connection.removeListener(_onConnection);
    _model.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => DesktopScaffold(
    title: context.l10n.cameraBarLooks,
    body: Column(
      children: [
        ListenableBuilder(
          listenable: _connection,
          builder: (context, _) =>
              _connection.tabs.contains(CameraTab.looks) &&
                  _connection.needsConnect(wifi: false)
              ? DesktopNotConnected(
                  onConnect: () => _navigation.show(DesktopPage.looks),
                )
              : const SizedBox.shrink(),
        ),
        Expanded(
          child: LooksScreen(key: ObjectKey(_model), model: _model),
        ),
      ],
    ),
  );
}
