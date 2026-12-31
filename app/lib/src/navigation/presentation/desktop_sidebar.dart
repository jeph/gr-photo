import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/cameras/domain/camera_presence.dart';
import 'package:grphoto/src/cameras/domain/camera_store.dart';
import 'package:grphoto/src/cameras/domain/saved_camera.dart';
import 'package:grphoto/src/cameras/presentation/camera_drawing.dart';
import 'package:grphoto/src/cameras/presentation/camera_identity.dart';
import 'package:grphoto/src/connection/domain/connection_controller.dart';
import 'package:grphoto/src/connection/presentation/desktop_camera_state.dart';
import 'package:grphoto/src/navigation/domain/desktop_navigation.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_pressable.dart';
import 'package:grphoto/src/shared/widgets/desktop_sidebar_mode.dart';
import 'package:grphoto/src/shared/widgets/window_drag_area.dart';
import 'package:grphoto/src/updates/domain/app_updates.dart';
import 'package:material_ui/material_ui.dart';

/// The desktop window's pages and saved cameras, the active one, which the
/// pages are for, apart from the others. Collapsed or in a narrow window it
/// is a rail of icons ([DesktopSidebarMode.rail]).
class DesktopSidebar extends StatelessWidget {
  const new({
    required this.presence,
    required this.onSelectCamera,
    required this.onAddCamera,
    required this.foot,
    super.key,
  });

  final CameraPresence presence;
  final ValueChanged<SavedCamera> onSelectCamera;
  final VoidCallback onAddCamera;

  /// What goes on now, above Settings: each a `DesktopSidebarBox`, or
  /// nothing.
  final List<Widget> foot;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final navigation = Provided.of<DesktopNavigation>(context);
    final cameras = Provided.of<CameraStore>(context);
    final connection = Provided.of<ConnectionController>(context);
    final updates = Provided.of<AppUpdates?>(context);
    final mode = DesktopSidebarMode.of(context);
    return Container(
      width: mode.width,
      decoration: BoxDecoration(
        color: c.brightness == Brightness.light ? c.s2 : c.s1,
        border: BorderDirectional(end: BorderSide(color: c.line)),
      ),
      child: Material(
        type: MaterialType.transparency,
        textStyle: TextStyle(
          fontFamily: GrFonts.ui,
          fontSize: 13,
          height: 1.4,
          color: c.t1,
        ),
        child: WindowDragArea(
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: ListenableBuilder(
              listenable: Listenable.merge([
                navigation,
                cameras,
                connection,
                presence,
                ?updates,
              ]),
              builder: (context, _) => _content(
                context,
                navigation: navigation,
                cameras: cameras,
                connection: connection,
                update: switch (updates?.status) {
                  final status? when status.waiting => status.version,
                  _ => null,
                },
                rail: mode.rail,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _content(
    BuildContext context, {
    required DesktopNavigation navigation,
    required CameraStore cameras,
    required ConnectionController connection,
    required String? update,
    required bool rail,
  }) {
    final l10n = context.l10n;
    _PageItem item(DesktopPage page, {String? news}) => _PageItem(
      key: Key('sidebar-${page.name}'),
      icon: desktopPageIcon(page),
      label: desktopPageName(l10n, page),
      shortcut: _shortcuts[page],
      selected: navigation.page == page,
      news: news,
      onPressed: () => navigation.show(page),
    );
    final active = cameras.current;
    // The store has the one used last first; here each keeps its place.
    final others = [
      for (final camera in cameras.cameras)
        if (camera.serial != active?.serial) camera,
    ]..sort((a, b) => a.pairedAt.compareTo(b.pairedAt));
    _CameraItem cameraItem(SavedCamera camera) => _CameraItem(
      key: Key('sidebar-camera-${camera.serial}'),
      camera: camera,
      state: DesktopCameraState.of(
        context,
        camera: camera,
        connection: connection,
        presence: presence,
      ),
      selected:
          navigation.page == DesktopPage.camera &&
          navigation.cameraSerial == camera.serial,
      onPressed: () => onSelectCamera(camera),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        item(DesktopPage.library),
        item(DesktopPage.shoot),
        item(DesktopPage.looks),
        Expanded(
          child: Align(
            alignment: Alignment.topCenter,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _Heading(
                    others.isEmpty
                        ? l10n.camerasTitle
                        : l10n.camerasActiveCamera,
                  ),
                  if (active != null) cameraItem(active),
                  if (others.isNotEmpty) _Heading(l10n.camerasOtherCameras),
                  ...others.map(cameraItem),
                  _PageItem(
                    key: const Key('sidebar-add-camera'),
                    icon: Icons.add_rounded,
                    label: l10n.camerasAddCamera,
                    onPressed: onAddCamera,
                  ),
                ],
              ),
            ),
          ),
        ),
        for (final box in foot)
          Padding(padding: const EdgeInsets.only(top: 8), child: box),
        const SizedBox(height: 8),
        item(
          DesktopPage.settings,
          news: update == null ? null : l10n.updateAvailable(update),
        ),
      ],
    );
  }

  static const Map<DesktopPage, String> _shortcuts = {
    DesktopPage.library: '⌘1',
    DesktopPage.shoot: '⌘2',
    DesktopPage.looks: '⌘3',
    DesktopPage.settings: '⌘,',
  };
}

IconData desktopPageIcon(DesktopPage page) => switch (page) {
  DesktopPage.library => Icons.photo_library_outlined,
  DesktopPage.shoot || DesktopPage.camera => Icons.photo_camera_outlined,
  DesktopPage.looks => Icons.palette_outlined,
  DesktopPage.settings => Icons.settings_outlined,
};

/// The page's name in the sidebar, on its toolbar and in the menu bar. A
/// camera's page is called by the camera's own name instead.
String desktopPageName(AppLocalizations l10n, DesktopPage page) =>
    switch (page) {
      DesktopPage.library => l10n.cameraBarLibrary,
      DesktopPage.shoot => l10n.cameraBarShoot,
      DesktopPage.looks => l10n.cameraBarLooks,
      DesktopPage.camera => l10n.camerasDetailsTooltip,
      DesktopPage.settings => l10n.settingsTitle,
    };

/// On the rail, which has no room for [text], a line.
class _Heading extends StatelessWidget {
  const new(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    if (DesktopSidebarMode.of(context).rail) {
      return Semantics(
        header: true,
        label: text,
        child: const Padding(
          padding: EdgeInsets.symmetric(vertical: 8),
          child: Divider(),
        ),
      );
    }
    return Semantics(
      header: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 18, 10, 6),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: GrColors.of(context).t3,
          ),
        ),
      ),
    );
  }
}

class _PageItem extends StatelessWidget {
  const new({
    required this.icon,
    required this.label,
    required this.onPressed,
    super.key,
    this.shortcut,
    this.selected,
    this.news,
  });

  final IconData icon;
  final String label;
  final String? shortcut;
  final bool? selected;

  /// What a dot on the icon stands for; null without one.
  final String? news;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final rail = DesktopSidebarMode.of(context).rail;
    final on = selected ?? false;
    final color = on ? c.invFg : c.t2;
    final label = [this.label, ?news].join('\n');
    final icon = Badge(
      isLabelVisible: news != null,
      smallSize: 7,
      backgroundColor: c.accent,
      child: Icon(this.icon, size: 19, color: color),
    );
    return DesktopPressable(
      onPressed: onPressed,
      label: label,
      tooltip: rail ? label : null,
      selected: selected,
      builder: (context, press) => Container(
        height: rail ? 44 : 34,
        padding: EdgeInsets.symmetric(horizontal: rail ? 0 : 10),
        decoration: BoxDecoration(
          color: on ? c.invBg : (press.hovered ? c.line : null),
          borderRadius: BorderRadius.circular(9),
        ),
        child: rail
            ? Center(child: icon)
            : Row(
                spacing: 10,
                children: [
                  icon,
                  Expanded(
                    child: Text(
                      this.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: FontWeight.w500,
                        color: color,
                      ),
                    ),
                  ),
                  if (shortcut case final shortcut?)
                    Text(
                      shortcut,
                      style: TextStyle(
                        fontSize: 11,
                        color: on ? c.invFg2 : c.t3,
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}

class _CameraItem extends StatelessWidget {
  const new({
    required this.camera,
    required this.state,
    required this.selected,
    required this.onPressed,
    super.key,
  });

  final SavedCamera camera;
  final DesktopCameraState state;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final rail = DesktopSidebarMode.of(context).rail;
    final l10n = context.l10n;
    final label = [
      l10n.connectionPillSemantics(camera.name, state.text),
      if (camera.isExperimental) l10n.camerasExperimentalBadge,
    ].join(', ');
    final drawing = SizedBox(
      width: 38,
      child: CameraDrawing(body: camera.body, strokeWidth: .9),
    );
    return DesktopPressable(
      onPressed: onPressed,
      radius: 10,
      label: label,
      tooltip: rail ? label : null,
      selected: selected,
      builder: (context, press) => Container(
        padding: rail
            ? const EdgeInsets.symmetric(vertical: 8)
            : const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: selected || press.hovered ? c.s3 : null,
          borderRadius: BorderRadius.circular(10),
        ),
        child: rail
            ? Center(child: drawing)
            : Row(
                spacing: 10,
                children: [
                  drawing,
                  Expanded(child: _words(c)),
                ],
              ),
      ),
    );
  }

  Widget _words(GrColors c) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Wrap(
        spacing: 6,
        runSpacing: 2,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            camera.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontWeight: FontWeight.w600, color: c.t1),
          ),
          if (camera.isExperimental) const ExperimentalBadge(small: true),
        ],
      ),
      Row(
        spacing: 5,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: state.color,
            ),
          ),
          Expanded(
            child: Text(
              state.text,
              key: Key('sidebar-camera-state-${camera.serial}'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: c.t2),
            ),
          ),
        ],
      ),
    ],
  );
}
