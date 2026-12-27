import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/settings/presentation/settings_screen.dart';
import 'package:grphoto/src/shared/widgets/desktop_scaffold.dart';
import 'package:material_ui/material_ui.dart';

/// Settings in the desktop window: the phone's.
class DesktopSettingsPage extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) => DesktopScaffold(
    title: context.l10n.settingsTitle,
    body: const SettingsScreen(),
  );
}
