import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/connection/domain/connection_controller.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';
import 'package:grphoto/src/connection/presentation/desktop_not_connected.dart';
import 'package:grphoto/src/navigation/domain/desktop_navigation.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/widgets/desktop_scaffold.dart';
import 'package:grphoto/src/shoot/domain/shoot_model.dart';
import 'package:grphoto/src/shoot/presentation/shoot_screen.dart';
import 'package:material_ui/material_ui.dart';

/// Shoot in the desktop window: the phone's. Its model lasts as long as the
/// window, so each time the page is shown counts as a visit, which turns
/// the camera on.
class DesktopShootPage extends StatefulWidget {
  const new({super.key});

  @override
  State<DesktopShootPage> createState() => _DesktopShootPageState();
}

class _DesktopShootPageState extends State<DesktopShootPage> {
  late final DesktopNavigation _navigation = Provided.of(context);
  late final ConnectionController _connection = Provided.of(context);
  late final ShootModel _model = ShootModel(
    connection: _connection,
    settings: Provided.of(context),
    idle: Provided.of(context),
  );

  @override
  void initState() {
    super.initState();
    // At once, not with the next frame: live view has to stop before the
    // connection hears that nothing needs the camera's Wi-Fi.
    _navigation.addListener(_onNavigation);
    _onNavigation();
  }

  void _onNavigation() {
    final shown = _navigation.page == DesktopPage.shoot;
    if (shown && !_model.visible) _model.turnOn();
    _model.visible = shown;
  }

  @override
  void dispose() {
    _navigation.removeListener(_onNavigation);
    _model.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => DesktopScaffold(
    title: context.l10n.cameraBarShoot,
    body: ListenableBuilder(
      listenable: Listenable.merge([_model, _connection]),
      builder: (context, _) => _notConnected
          ? SingleChildScrollView(
              child: DesktopNotConnected(onConnect: _connect),
            )
          : ShootScreen(model: _model),
    ),
  );

  /// Live view says itself that joining the Wi-Fi failed, beside the switch
  /// back to Remote.
  bool get _notConnected {
    if (_connection.status == ConnectionStatus.bluetooth &&
        _connection.failure != null) {
      return false;
    }
    return _connection.needsConnect(wifi: _model.liveView.wanted);
  }

  void _connect() {
    _navigation.show(DesktopPage.shoot);
    // Live view asks for the Wi-Fi by itself once a visit.
    _model.liveView.retryJoin();
  }
}
