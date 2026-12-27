import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grphoto/src/downloads/domain/media_saver.dart';
import 'package:grphoto/src/downloads/domain/save_destination.dart';
import 'package:grphoto/src/navigation/domain/desktop_navigation.dart';
import 'package:grphoto/src/settings/domain/settings.dart';
import 'package:grphoto/src/settings/presentation/privacy_policy_screen.dart';
import 'package:grphoto/src/shared/theme/app_theme.dart';
import 'package:grphoto/src/shared/widgets/desktop_card.dart';
import 'package:grphoto/src/shared/widgets/desktop_switch.dart';

import '../../support/test_app.dart';

Future<TestApp> _open(WidgetTester tester) async {
  final app = (await tester.runAsync(() => createTestApp(saveCamera: true)))!;
  app.models.settings.connectWhenNearby = false;
  app.models.desktopNavigation.show(DesktopPage.settings);
  await app.pumpDesktop(tester);
  return app;
}

Future<void> _click(WidgetTester tester, String key) =>
    tapWhenReady(tester, find.byKey(Key(key)));

Finder _switchOf(String key) => find.descendant(
  of: find.byKey(Key(key)),
  matching: find.byType(DesktopSwitch),
);

String? _folder(WidgetTester tester) => tester
    .widget<DesktopRow>(find.byKey(const Key('setting-save-to')))
    .subtitle;

void main() {
  testWidgets('theme, language and the camera settings take effect', (
    tester,
  ) async {
    final app = await _open(tester);
    final settings = app.models.settings;

    await tapWhenReady(tester, find.byKey(const ValueKey('theme:cyanotype')));
    expect(settings.theme, AppTheme.cyanotype);
    await tapWhenReady(tester, _switchOf('setting-connect-nearby'));
    expect(settings.connectWhenNearby, isTrue);
    await tapWhenReady(tester, _switchOf('setting-ask-before-offline'));
    expect(settings.askBeforeOffline, isFalse);
    await _click(tester, 'setting-auto-disconnect');
    await tapWhenReady(tester, find.text('Never'));
    expect(settings.autoDisconnect, AutoDisconnect.never);

    await _click(tester, 'setting-language');
    await tapWhenReady(tester, find.text('Deutsch'));
    await pumpUntilFound(tester, find.text('Im Finder zeigen'));
    expect(settings.languageTag, 'de');
    await app.dispose();
  }, variant: onMac);

  testWidgets('downloads go to Pictures, to a folder the user picks, and back; '
      'the Finder shows the one in use', (tester) async {
    final app = await _open(tester);
    final album = app.models.downloadAlbum.name;
    expect(_folder(tester), 'Pictures/$album');
    expect(find.byKey(const Key('setting-default-folder')), findsNothing);
    await _click(tester, 'setting-show-folder');

    app.media.picks = const SaveFolder(id: '/x/Card', name: 'Documents/Card');
    await _click(tester, 'setting-change-folder');
    await pumpRounds(tester, 3);
    expect(_folder(tester), 'Documents/Card');
    await _click(tester, 'setting-show-folder');
    expect(app.media.shown, [album, '/x/Card']);

    app.media.showFailsWith = const MediaSaveException(
      MediaSaveFailure.folderUnavailable,
      'gone',
    );
    await _click(tester, 'setting-show-folder');
    await pumpUntilFound(
      tester,
      find.text("The folder for downloads can't be used"),
    );

    await _click(tester, 'setting-default-folder');
    await pumpRounds(tester, 3);
    expect(_folder(tester), 'Pictures/$album');
    expect(app.media.forgotten, ['/x/Card']);
    await app.dispose();
  }, variant: onMac);

  testWidgets('About has the debug log and the privacy policy; Esc goes back '
      'a step at a time', (tester) async {
    final app = await _open(tester);
    final log = app.models.debugLog;
    await _click(tester, 'setting-about');
    await pumpUntilFound(tester, find.text('Version 1.2.3'));

    final before = log.enabled;
    await tapWhenReady(tester, _switchOf('setting-debug-log'));
    expect(log.enabled, !before);
    await _click(tester, 'setting-debug-log-clear');
    await pumpUntilFound(tester, find.textContaining('from this Mac'));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await pumpRounds(tester, 20);

    await _click(tester, 'setting-privacy-policy');
    await pumpUntilFound(tester, find.text('GR Photo privacy policy'));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.byType(PrivacyPolicyText), findsNothing);
    expect(find.text('Version 1.2.3'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.byKey(const Key('setting-about')), findsOneWidget);
    await app.dispose();
  }, variant: onMac);

  testWidgets('the licenses open in the page beside the sidebar; Esc goes back '
      'to the packages', (tester) async {
    LicenseRegistry.addLicense(
      () => Stream.value(
        const LicenseEntryWithLineBreaks(['!First package'], 'Synthetic terms'),
      ),
    );
    addTearDown(LicenseRegistry.reset);
    final app = await _open(tester);
    await _click(tester, 'setting-about');
    await _click(tester, 'setting-licenses');
    await pumpUntilFound(tester, find.text('!First package'));
    expect(find.byKey(const Key('sidebar-library')).hitTestable(), findsOne);

    await tester.tap(find.text('!First package'));
    await tester.pump();
    expect(find.text('Synthetic terms'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.text('Synthetic terms'), findsNothing);
    expect(find.text('!First package'), findsOneWidget);
    await app.dispose();
  }, variant: onMac);
}
