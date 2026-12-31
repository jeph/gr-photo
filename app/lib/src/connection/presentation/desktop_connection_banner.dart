import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/connection/domain/connection_controller.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_button.dart';
import 'package:material_ui/material_ui.dart';

/// Across a page that shows what it kept of a camera whose Wi-Fi it is not
/// on: that it isn't, or that it is being joined, and [note] on what is seen
/// instead.
class DesktopConnectionBanner extends StatelessWidget {
  const new({
    required this.connection,
    required this.note,
    super.key,
    this.onConnect,
    this.onCancel,
  });

  /// The page rebuilds this with it.
  final ConnectionController connection;
  final String note;

  /// Null while something else on the page asks for it.
  final VoidCallback? onConnect;
  final VoidCallback? onCancel;

  static bool isNeeded(ConnectionController connection) =>
      connection.status != ConnectionStatus.connected ||
      connection.reconnecting;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    final waits = connection.needsConnect(wifi: true);
    final text = waits
        ? l10n.connectionDesktopNotOnWifi
        : connection.reconnecting
        ? l10n.connectionPillReconnecting
        : connection.status == ConnectionStatus.bluetooth
        ? l10n.connectionPillConnectingWifi
        : l10n.connectionPillConnecting;
    return Semantics(
      container: true,
      liveRegion: true,
      child: Container(
        constraints: const BoxConstraints(minHeight: 40),
        padding: const EdgeInsetsDirectional.fromSTEB(18, 4, 14, 4),
        decoration: BoxDecoration(
          color: c.accentSoft,
          border: Border(bottom: BorderSide(color: c.line)),
        ),
        child: Row(
          spacing: 10,
          children: [
            if (waits)
              Icon(Icons.wifi_off_rounded, size: 17, color: c.accent)
            else
              const SizedBox.square(
                dimension: 14,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            Expanded(
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: text,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    TextSpan(
                      text: '   $note',
                      style: TextStyle(color: c.t2),
                    ),
                  ],
                ),
                // A note can be what to do at the camera first.
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (waits && onConnect != null)
              DesktopButton.primary(
                key: const Key('banner-connect'),
                size: DesktopButtonSize.small,
                label: l10n.camerasConnect,
                onPressed: onConnect,
              )
            else if (!waits && onCancel != null)
              DesktopButton(
                key: const Key('banner-cancel'),
                size: DesktopButtonSize.small,
                label: MaterialLocalizations.of(context).cancelButtonLabel,
                onPressed: onCancel,
              ),
          ],
        ),
      ),
    );
  }
}
