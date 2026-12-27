import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/connection/domain/connection_controller.dart';
import 'package:grphoto/src/connection/presentation/desktop_not_connected.dart';
import 'package:grphoto/src/library/presentation/library_screen.dart';
import 'package:grphoto/src/navigation/domain/desktop_navigation.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/widgets/desktop_scaffold.dart';
import 'package:material_ui/material_ui.dart';

/// The Library in the desktop window: the phone's, whose downloads the
/// sidebar shows.
class DesktopLibraryPage extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    final connection = Provided.of<ConnectionController>(context);
    final navigation = Provided.of<DesktopNavigation>(context);
    return DesktopScaffold(
      title: context.l10n.cameraBarLibrary,
      body: ListenableBuilder(
        listenable: connection,
        builder: (context, _) => LibraryScreen(
          downloadBar: const SizedBox.shrink(),
          notConnected: connection.needsConnect(wifi: true)
              ? DesktopNotConnected(
                  onConnect: () => navigation.show(DesktopPage.library),
                )
              : null,
        ),
      ),
    );
  }
}
