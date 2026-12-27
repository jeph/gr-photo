import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/cameras/presentation/camera_drawing.dart';
import 'package:grphoto/src/connection/domain/connection_controller.dart';
import 'package:grphoto/src/settings/domain/settings.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_button.dart';
import 'package:grphoto/src/shared/widgets/desktop_card.dart';
import 'package:grphoto/src/shared/widgets/desktop_pressable.dart';
import 'package:material_ui/material_ui.dart';

/// Asks on a page that needs the camera's Wi-Fi whether to join it, for the
/// page to show alone while [ConnectionController.offlineQuestion]. It says
/// what that does to the Mac's internet, also when a cable is plugged in or
/// pulled out meanwhile.
class DesktopWifiQuestion extends StatefulWidget {
  const new({super.key});

  @override
  State<DesktopWifiQuestion> createState() => _DesktopWifiQuestionState();
}

class _DesktopWifiQuestionState extends State<DesktopWifiQuestion> {
  bool _dontAskAgain = false;

  /// Not asking again goes with joining: without that, every page would join
  /// from now on although the user just said no.
  void _join(ConnectionController connection) {
    if (_dontAskAgain) {
      Provided.of<SettingsController>(context).askBeforeOffline = false;
    }
    connection.answerOfflineQuestion(join: true);
  }

  @override
  Widget build(BuildContext context) {
    final connection = Provided.of<ConnectionController>(context);
    return Center(
      child: SingleChildScrollView(
        key: const Key('wifi-question'),
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: ValueListenableBuilder(
            valueListenable: connection.environment.computerNetwork,
            builder: (context, network, _) => DesktopCard(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 24, 24, 18),
                  child: _content(
                    context,
                    connection,
                    online: network?.staysOnline ?? false,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _content(
    BuildContext context,
    ConnectionController connection, {
    required bool online,
  }) {
    final l10n = context.l10n;
    final c = GrColors.of(context);
    return Column(
      spacing: 16,
      children: [
        Semantics(
          header: true,
          child: Text(
            l10n.connectionWifiConsentTitle(connection.camera?.name ?? ''),
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              letterSpacing: -.3,
            ),
          ),
        ),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Text(
            online
                ? l10n.connectionDesktopQuestionOnline
                : l10n.connectionDesktopQuestionOffline,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 14, height: 1.5, color: c.t2),
          ),
        ),
        // The text above says the same.
        ExcludeSemantics(
          child: _Hop(
            online: online,
            camera: connection.camera?.name ?? '',
            body: connection.body,
          ),
        ),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: [
            DesktopButton(
              key: const Key('wifi-question-not-now'),
              label: l10n.connectionWifiConsentNotNow,
              size: DesktopButtonSize.large,
              onPressed: () => connection.answerOfflineQuestion(join: false),
            ),
            DesktopButton.primary(
              key: const Key('wifi-question-join'),
              label: l10n.connectionFailureJoinWifi,
              size: DesktopButtonSize.large,
              onPressed: () => _join(connection),
            ),
          ],
        ),
        _Checkbox(
          key: const Key('wifi-question-dont-ask'),
          label: l10n.connectionDesktopDontAskAgain,
          checked: _dontAskAgain,
          onChanged: (on) => setState(() => _dontAskAgain = on),
        ),
      ],
    );
  }
}

/// The Mac between its own network and the camera's.
class _Hop extends StatelessWidget {
  const new({required this.online, required this.camera, required this.body});

  final bool online;
  final String camera;
  final CameraBody body;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    Widget icon(IconData icon) => Icon(icon, size: 44, color: c.t1);
    Widget link(IconData icon) => SizedBox(
      height: _Place.pictureHeight,
      child: Icon(icon, size: 24, color: c.t2),
    );
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 14,
        children: [
          _Place(
            icon(online ? Icons.lan_outlined : Icons.public_off_rounded),
            online
                ? l10n.connectionDesktopStaysOnline
                : l10n.connectionDesktopNoInternet,
          ),
          link(Icons.swap_horiz_rounded),
          _Place(icon(Icons.laptop_mac_rounded), l10n.connectionDesktopMac),
          link(Icons.wifi_rounded),
          _Place(SizedBox(width: 64, child: CameraDrawing(body: body)), camera),
        ],
      ),
    );
  }
}

class _Place extends StatelessWidget {
  const new(this.picture, this.label);

  static const double pictureHeight = 52;

  final Widget picture;
  final String label;

  @override
  Widget build(BuildContext context) => Expanded(
    child: Column(
      spacing: 8,
      children: [
        SizedBox(
          height: pictureHeight,
          child: Center(child: picture),
        ),
        Text(
          label,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12, color: GrColors.of(context).t2),
        ),
      ],
    ),
  );
}

class _Checkbox extends StatelessWidget {
  const new({
    required this.label,
    required this.checked,
    required this.onChanged,
    super.key,
  });

  final String label;
  final bool checked;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    return DesktopPressable(
      onPressed: () => onChanged(!checked),
      radius: 6,
      label: label,
      toggled: checked,
      builder: (context, press) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            Container(
              width: 16,
              height: 16,
              decoration: BoxDecoration(
                color: checked ? c.accent : (press.hovered ? c.s3 : c.s2),
                borderRadius: BorderRadius.circular(5),
                border: Border.all(color: checked ? c.accent : c.t3),
              ),
              child: checked
                  ? Icon(Icons.check_rounded, size: 13, color: c.accentInk)
                  : null,
            ),
            Flexible(
              child: Text(label, style: TextStyle(fontSize: 13, color: c.t2)),
            ),
          ],
        ),
      ),
    );
  }
}
