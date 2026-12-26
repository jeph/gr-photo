import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/cameras/domain/camera_store.dart';
import 'package:grphoto/src/cameras/domain/saved_camera.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/gr_dialog.dart';
import 'package:grphoto/src/shared/widgets/gr_text_field.dart';
import 'package:material_ui/material_ui.dart';

/// Edits the saved Wi-Fi SSID and password of a Wi-Fi-only camera (GR II).
/// Returns true when the user saved updated credentials.
Future<bool> showEditWifiDialog(
  BuildContext context,
  SavedCamera camera,
) async {
  final cameras = Provided.of<CameraStore>(context);
  final result = await showDialog<({String ssid, String passphrase})>(
    context: context,
    builder: (_) => _EditWifiDialog(
      initialSsid: camera.wifiSsid ?? '',
      initialPassphrase: camera.wifiPassphrase ?? '',
    ),
  );
  if (result == null) return false;
  await cameras.updateWifi(
    camera.serial,
    ssid: result.ssid,
    passphrase: result.passphrase,
  );
  return true;
}

class _EditWifiDialog extends StatefulWidget {
  const new({required this.initialSsid, required this.initialPassphrase});

  final String initialSsid;
  final String initialPassphrase;

  @override
  State<_EditWifiDialog> createState() => _EditWifiDialogState();
}

class _EditWifiDialogState extends State<_EditWifiDialog> {
  late final TextEditingController _ssid = TextEditingController(
    text: widget.initialSsid,
  );
  late final TextEditingController _pass = TextEditingController(
    text: widget.initialPassphrase,
  );
  bool _obscure = true;

  @override
  void dispose() {
    _ssid.dispose();
    _pass.dispose();
    super.dispose();
  }

  bool get _valid => _ssid.text.trim().isNotEmpty && _pass.text.isNotEmpty;

  void _save() {
    if (!_valid) return;
    Navigator.of(context)
        .pop((ssid: _ssid.text.trim(), passphrase: _pass.text));
  }

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    return ListenableBuilder(
      listenable: Listenable.merge([_ssid, _pass]),
      builder: (context, _) => GrDialog(
        title: l10n.camerasDetailsEditWifiTitle,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              l10n.wifiSetupSsidLabel,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: c.t2,
              ),
            ),
            const SizedBox(height: 6),
            GrTextField(
              key: const Key('camera-wifi-ssid-field'),
              controller: _ssid,
              autofocus: true,
              autocorrect: false,
              enableSuggestions: false,
              monospace: true,
              textInputAction: TextInputAction.next,
            ),
            const SizedBox(height: 14),
            Text(
              l10n.wifiSetupPasswordLabel,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: c.t2,
              ),
            ),
            const SizedBox(height: 6),
            GrTextField(
              key: const Key('camera-wifi-password-field'),
              controller: _pass,
              obscureText: _obscure,
              autocorrect: false,
              enableSuggestions: false,
              monospace: true,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _save(),
              suffix: IconButton(
                key: const Key('camera-wifi-password-toggle'),
                tooltip: _obscure
                    ? l10n.wifiSetupShowPassword
                    : l10n.wifiSetupHidePassword,
                onPressed: () => setState(() => _obscure = !_obscure),
                icon: Icon(
                  _obscure
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                  size: 18,
                  color: c.t2,
                ),
              ),
            ),
          ],
        ),
        actions: [
          GrDialogAction(
            label: l10n.connectionRenameCancel,
            onPressed: () => Navigator.of(context).pop(),
          ),
          GrDialogAction.answer(
            key: const Key('camera-wifi-save'),
            label: l10n.camerasDetailsEditWifiSave,
            onPressed: _valid ? _save : null,
          ),
        ],
      ),
    );
  }
}
