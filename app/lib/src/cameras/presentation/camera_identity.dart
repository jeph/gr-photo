import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/cameras/domain/saved_camera.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:material_ui/material_ui.dart';

/// Marks experimental camera support (GR II: built from firmware analysis
/// and verified with an emulator, not yet tested on physical hardware).
class ExperimentalBadge extends StatelessWidget {
  const new({super.key, this.label, this.small = false});

  /// Defaults to [AppLocalizations.camerasExperimentalBadge].
  final String? label;

  /// In the desktop window's sidebar.
  final bool small;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    return Container(
      key: const Key('experimental-badge'),
      padding: small
          ? const EdgeInsets.symmetric(horizontal: 5, vertical: 1)
          : const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: c.accent.withValues(alpha: .14),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: c.accent.withValues(alpha: .34)),
      ),
      child: Text(
        label ?? context.l10n.camerasExperimentalBadge,
        style: TextStyle(
          fontSize: small ? 9.5 : 10.5,
          fontWeight: FontWeight.w600,
          letterSpacing: .2,
          color: c.accent,
        ),
      ),
    );
  }
}

extension CameraIdentity on SavedCamera {
  /// `GR IV · No. 1234567 · fw 1.20`, leaving out the model when [name]
  /// already says it. Without [firmware], Wi-Fi-only cameras show `Wi-Fi
  /// only` in its place.
  String identityLine(AppLocalizations l10n, {bool firmware = true}) {
    final model = modelName;
    final shownModel = model == null || model == name ? null : model;
    final version = firmware ? this.firmware : null;
    if (!firmware && isWifiOnly) {
      return shownModel == null
          ? l10n.camerasIdentitySerialWifiOnly(serial)
          : l10n.camerasIdentityModelSerialWifiOnly(shownModel, serial);
    }
    return switch ((shownModel, version)) {
      (null, null) => l10n.camerasIdentitySerial(serial),
      (null, final version?) => l10n.camerasIdentitySerialFirmware(
        serial,
        version,
      ),
      (final model?, null) => l10n.camerasIdentityModelSerial(model, serial),
      (final model?, final version?) => l10n.camerasIdentityModelSerialFirmware(
        model,
        serial,
        version,
      ),
    };
  }
}
