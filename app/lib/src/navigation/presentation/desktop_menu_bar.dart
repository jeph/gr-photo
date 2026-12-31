import 'dart:async';

import 'package:flutter/services.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/navigation/domain/desktop_navigation.dart';
import 'package:grphoto/src/navigation/presentation/desktop_sidebar.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/window/desktop_window.dart';
import 'package:material_ui/material_ui.dart';

/// The system's menu bar, in the app's language. Flutter's own items for the
/// system's commands (`PlatformProvidedMenuItem`) take their words from the
/// runner's nib, which follows the system's language, so these are items of
/// the app that ask the window.
class DesktopMenuBar extends StatelessWidget {
  const new({
    required this.navigation,
    required this.pagesShown,
    required this.onRefreshLibrary,
    required this.child,
    super.key,
    this.onCheckForUpdates,
  });

  final DesktopNavigation navigation;

  /// The window shows its pages, rather than the welcome screen.
  final bool pagesShown;

  final VoidCallback onRefreshLibrary;

  /// Null where a store updates the app, which then has no item for it.
  final VoidCallback? onCheckForUpdates;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final window = Provided.of<DesktopWindow>(context);
    return ListenableBuilder(
      listenable: Listenable.merge([navigation, window.fullScreen]),
      builder: (context, child) =>
          PlatformMenuBar(menus: _menus(context.l10n, window), child: child),
      child: child,
    );
  }

  List<PlatformMenu> _menus(AppLocalizations l10n, DesktopWindow window) {
    PlatformMenuItem command(
      String label,
      WindowAction action, [
      MenuSerializableShortcut? shortcut,
    ]) => PlatformMenuItem(
      label: label,
      shortcut: shortcut,
      onSelected: () => unawaited(window.perform(action)),
    );
    final pagesOpen = pagesShown && !navigation.covered;
    PlatformMenuItem page(DesktopPage page, LogicalKeyboardKey key) =>
        PlatformMenuItem(
          label: page == DesktopPage.settings
              ? l10n.menuSettings
              : desktopPageName(l10n, page),
          shortcut: SingleActivator(key, meta: true),
          onSelected: pagesOpen
              ? () {
                  // It may be closed or minimised.
                  unawaited(window.perform(WindowAction.show));
                  navigation.show(page);
                }
              : null,
        );
    return [
      PlatformMenu(
        // macOS shows the app's name instead.
        label: l10n.appTitle,
        menus: [
          _group([
            command(l10n.menuAbout, WindowAction.about),
            if (onCheckForUpdates case final check?)
              PlatformMenuItem(
                label: l10n.menuCheckForUpdates,
                onSelected: pagesOpen ? check : null,
              ),
          ]),
          _group([page(DesktopPage.settings, LogicalKeyboardKey.comma)]),
          _group([
            command(
              l10n.menuHide,
              WindowAction.hide,
              const SingleActivator(LogicalKeyboardKey.keyH, meta: true),
            ),
            command(
              l10n.menuHideOthers,
              WindowAction.hideOthers,
              const SingleActivator(
                LogicalKeyboardKey.keyH,
                meta: true,
                alt: true,
              ),
            ),
            command(l10n.menuShowAll, WindowAction.showAll),
          ]),
          _group([
            command(
              l10n.menuQuit,
              WindowAction.quit,
              const SingleActivator(LogicalKeyboardKey.keyQ, meta: true),
            ),
          ]),
        ],
      ),
      PlatformMenu(label: l10n.menuEdit, menus: _edit(l10n)),
      PlatformMenu(
        label: l10n.menuView,
        menus: [
          _group([
            page(DesktopPage.library, LogicalKeyboardKey.digit1),
            page(DesktopPage.shoot, LogicalKeyboardKey.digit2),
            page(DesktopPage.looks, LogicalKeyboardKey.digit3),
          ]),
          _group([
            PlatformMenuItem(
              label: l10n.menuRefresh,
              shortcut: const SingleActivator(
                LogicalKeyboardKey.keyR,
                meta: true,
              ),
              onSelected: pagesOpen && navigation.page == DesktopPage.library
                  ? onRefreshLibrary
                  : null,
            ),
          ]),
          _group([
            command(
              window.fullScreen.value
                  ? l10n.menuExitFullScreen
                  : l10n.menuEnterFullScreen,
              WindowAction.toggleFullScreen,
              const SingleActivator(
                LogicalKeyboardKey.keyF,
                meta: true,
                control: true,
              ),
            ),
          ]),
        ],
      ),
      PlatformMenu(
        label: l10n.menuWindow,
        menus: [
          _group([
            command(
              l10n.menuClose,
              WindowAction.requestClose,
              const SingleActivator(LogicalKeyboardKey.keyW, meta: true),
            ),
            command(
              l10n.menuMinimize,
              WindowAction.minimize,
              const SingleActivator(LogicalKeyboardKey.keyM, meta: true),
            ),
            command(l10n.menuZoom, WindowAction.zoom),
          ]),
          _group([
            command(l10n.menuBringAllToFront, WindowAction.bringAllToFront),
          ]),
        ],
      ),
    ];
  }

  /// What the text field with the focus does. Its own shortcuts are the
  /// same and come first; these are for the pointer.
  static List<PlatformMenuItem> _edit(AppLocalizations l10n) {
    const cause = SelectionChangedCause.toolbar;
    PlatformMenuItem item(
      String label,
      LogicalKeyboardKey key,
      Intent intent, {
      bool shift = false,
    }) => PlatformMenuItem(
      label: label,
      shortcut: SingleActivator(key, meta: true, shift: shift),
      onSelected: () => _invoke(intent),
    );
    return [
      _group([
        item(
          l10n.menuUndo,
          LogicalKeyboardKey.keyZ,
          const UndoTextIntent(cause),
        ),
        item(
          l10n.menuRedo,
          LogicalKeyboardKey.keyZ,
          const RedoTextIntent(cause),
          shift: true,
        ),
      ]),
      _group([
        item(
          l10n.menuCut,
          LogicalKeyboardKey.keyX,
          const CopySelectionTextIntent.cut(cause),
        ),
        item(
          l10n.menuCopy,
          LogicalKeyboardKey.keyC,
          CopySelectionTextIntent.copy,
        ),
        item(
          l10n.menuPaste,
          LogicalKeyboardKey.keyV,
          const PasteTextIntent(cause),
        ),
        item(
          l10n.menuSelectAll,
          LogicalKeyboardKey.keyA,
          const SelectAllTextIntent(cause),
        ),
      ]),
    ];
  }

  static void _invoke(Intent intent) {
    final focused = FocusManager.instance.primaryFocus?.context;
    if (focused != null) Actions.maybeInvoke(focused, intent);
  }

  static PlatformMenuItemGroup _group(List<PlatformMenuItem> members) =>
      PlatformMenuItemGroup(members: members);
}
