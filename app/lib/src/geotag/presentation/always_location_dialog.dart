import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/shared/widgets/gr_dialog.dart';
import 'package:material_ui/material_ui.dart';

/// Says why background geotagging needs location all the time and which
/// choice allows it, before Android opens GR Photo's location settings:
/// that page says nothing about why it opened.
///
/// Never shown on iOS, which asks in an alert of its own that shows GR
/// Photo's reason (`PhoneLocation.alwaysSettingsChoice`).
class AlwaysLocationDialog extends StatelessWidget {
  const new({required this.choice, super.key});

  /// As the phone's settings word it.
  final String choice;

  /// True when the user wants the settings opened.
  static Future<bool> show(BuildContext context, String choice) async =>
      await showDialog<bool>(
        context: context,
        builder: (_) => AlwaysLocationDialog(choice: choice),
      ) ??
      false;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return GrDialog(
      key: const Key('always-location'),
      title: l10n.geotagAlwaysTitle,
      message: l10n.geotagAlwaysBody(choice),
      actions: [
        GrDialogAction(
          key: const Key('always-location-later'),
          label: l10n.geotagAlwaysNotNow,
          onPressed: () => Navigator.of(context).pop(false),
        ),
        GrDialogAction.answer(
          key: const Key('always-location-settings'),
          label: l10n.geotagOpenSettings,
          onPressed: () => Navigator.of(context).pop(true),
        ),
      ],
    );
  }
}
