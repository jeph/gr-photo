import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:material_ui/material_ui.dart';

/// What the user can do about [error] while adding the camera on the network
/// [ssid].
String wifiSetupErrorText(
  AppLocalizations l10n,
  WifiSetupException error,
  String ssid,
) => switch (error.reason) {
  WifiSetupFailure.declined => l10n.wifiSetupErrorDeclined,
  WifiSetupFailure.vpnSuspected => l10n.wifiSetupErrorVpn,
  WifiSetupFailure.joinFailed ||
  WifiSetupFailure.cancelled => l10n.wifiSetupErrorJoinFailed(ssid),
  WifiSetupFailure.unreachable => l10n.wifiSetupErrorUnreachable(ssid),
  WifiSetupFailure.notGr2 => l10n.wifiSetupErrorNotGr2,
  WifiSetupFailure.unsupportedFirmware =>
    l10n.wifiSetupErrorUnsupportedFirmware(error.firmwareVersion ?? '—'),
};

class WifiSetupErrorBox extends StatelessWidget {
  new({required String name, required this.message})
    : super(key: Key('wifi-setup-error-$name'));

  final String message;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.danger.withValues(alpha: .12),
        borderRadius: BorderRadius.circular(GrRadii.md),
        border: Border.all(color: c.danger.withValues(alpha: .34)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline_rounded, size: 18, color: c.danger),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: TextStyle(fontSize: 13.5, height: 1.4, color: c.t1),
            ),
          ),
        ],
      ),
    );
  }
}

/// A GR II's rear LCD showing its Wi-Fi Information screen.
class WifiInfoScreen extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    const labelStyle = TextStyle(
      fontFamily: GrFonts.mono,
      fontSize: 9,
      fontWeight: FontWeight.w500,
      color: Color(0xFF9A9AA0),
    );
    const valueStyle = TextStyle(
      fontFamily: GrFonts.mono,
      fontSize: 9.5,
      fontWeight: FontWeight.w500,
      color: Color(0xFFEDEDED),
    );
    return Container(
      width: 210,
      height: 120,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
      decoration: BoxDecoration(
        color: const Color(0xFF0A0A0C),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: c.line2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            l10n.upperCase(l10n.wifiSetupCredentialsTitle),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: GrFonts.mono,
              fontSize: 9,
              fontWeight: FontWeight.w600,
              letterSpacing: l10n.capitalSpacing(.5),
              color: const Color(0xFF8C8C92),
            ),
          ),
          Column(
            spacing: 4,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                decoration: BoxDecoration(
                  color: c.accent.withValues(alpha: .16),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: const Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'SSID', // not-translated: camera LCD field label
                      style: labelStyle,
                    ),
                    Text(
                      // not-translated: masked SSID placeholder
                      'RICOH_••••••',
                      style: valueStyle,
                    ),
                  ],
                ),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'PASS', // not-translated: camera LCD field label
                      style: labelStyle,
                    ),
                    Text('••••••••', style: valueStyle),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
        ],
      ),
    );
  }
}
