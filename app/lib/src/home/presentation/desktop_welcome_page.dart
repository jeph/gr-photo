import 'package:grphoto/src/home/presentation/cameras_screen.dart';
import 'package:grphoto/src/shared/widgets/window_drag_area.dart';
import 'package:material_ui/material_ui.dart';

/// The desktop window until a camera is paired, without the sidebar.
class DesktopWelcomePage extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) => const Stack(
    children: [
      CamerasScreen(shown: false),
      Positioned(
        top: 0,
        left: 0,
        right: 0,
        height: WindowDragArea.titleBarHeight,
        child: WindowDragArea(),
      ),
    ],
  );
}
