import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/app/app_models.dart';
import 'package:grphoto/src/app/app_scope.dart';
import 'package:grphoto/src/app/desktop_shell.dart';
import 'package:grphoto/src/app/root_screen.dart';
import 'package:grphoto/src/connection/presentation/idle_input.dart';
import 'package:grphoto/src/downloads/presentation/download_background.dart';
import 'package:grphoto/src/settings/presentation/settings_l10n.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/toast.dart';
import 'package:grphoto/src/shared/widgets/window_layout.dart';
import 'package:grphoto/src/shared/window/desktop_layout.dart';
import 'package:grphoto/src/updates/presentation/update_host.dart';
import 'package:grphoto/src/updates/presentation/update_screen.dart';
import 'package:material_ui/material_ui.dart';

class GrPhotoApp extends StatelessWidget {
  const new({required this.models, super.key});

  final AppModels models;

  @override
  Widget build(BuildContext context) => AppScope(
    models: models,
    child: ListenableBuilder(
      listenable: models.settings,
      builder: (context, _) {
        final chosen = models.settings.theme.colors;
        final root = usesDesktopLayout
            ? const DesktopShell()
            : const RootScreen();
        return MaterialApp(
          onGenerateTitle: (context) => context.l10n.appTitle,
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          // Null follows the phone's.
          locale: models.settings.language,
          localeListResolutionCallback: resolveAppLocale,
          debugShowCheckedModeBanner: false,
          // Without a dark theme, the app keeps the chosen one when the
          // phone is in dark mode.
          theme: grTheme(chosen ?? GrColors.light),
          darkTheme: chosen == null ? grTheme(GrColors.dark) : null,
          navigatorObservers: [models.routes, models.idleObserver],
          builder: (context, child) => WindowPoseScope(
            pose: models.services.windowPose,
            child: IdleInput(
              idle: models.idle,
              child: DownloadBackground(child: ToastHost(child: child!)),
            ),
          ),
          home: switch (models.services.updates) {
            final updates? when offersUpdates => UpdateHost(
              updates: updates,
              child: root,
            ),
            _ => root,
          },
        );
      },
    ),
  );
}
