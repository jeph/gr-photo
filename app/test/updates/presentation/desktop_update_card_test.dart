import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grphoto/src/navigation/domain/desktop_navigation.dart';
import 'package:grphoto/src/settings/presentation/settings_l10n.dart';
import 'package:grphoto/src/shared/widgets/desktop_card.dart';
import 'package:grphoto/src/shared/widgets/desktop_switch.dart';
import 'package:grphoto/src/shared/window/desktop_window.dart';
import 'package:grphoto/src/updates/data/platform_app_updater.dart';
import 'package:grphoto/src/updates/domain/app_updates.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/test_app.dart';

const _channel = MethodChannel('io.jeph.grphoto/updates');

/// The Mac's side of the channel, which answers with [state].
final class _Mac {
  new(this._tester, this.state) {
    _tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (
      call,
    ) async {
      calls.add(call.method);
      if (call.method == 'configure') {
        state.addAll((call.arguments as Map).cast<String, Object?>());
      }
      return state;
    });
    addTearDown(
      () => _tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        _channel,
        null,
      ),
    );
  }

  final WidgetTester _tester;
  final Map<String, Object?> state;
  final List<String> calls = [];

  /// The status becomes [now] by itself.
  Future<void> become(Map<String, Object?> now) async {
    state
      ..clear()
      ..addAll(now);
    await _tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      _channel.name,
      _channel.codec.encodeMethodCall(const MethodCall('changed')),
      null,
    );
    await pumpRounds(_tester, 3);
  }
}

Future<TestApp> _open(WidgetTester tester, {Size? size}) async {
  final updates = AppUpdates.forBuild('prod', const PlatformAppUpdater())!;
  addTearDown(updates.dispose);
  final app = (await tester.runAsync(
    () => createTestApp(saveCamera: true, updates: updates),
  ))!;
  app.models.settings.connectWhenNearby = false;
  await app.pumpDesktop(tester, size: size ?? const Size(1280, 800));
  await pumpRounds(tester, 3);
  return app;
}

({String title, String? subtitle}) _status(WidgetTester tester) {
  final row = tester.widget<DesktopRow>(find.byKey(const Key('update-status')));
  return (title: row.title, subtitle: row.subtitle);
}

double _height(WidgetTester tester) =>
    tester.getSize(find.byKey(const Key('update-status'))).height;

Finder _dotOn(String key) => find.descendant(
  of: find.byKey(Key(key)),
  matching: find.byWidgetPredicate((w) => w is Badge && w.isLabelVisible),
);

void main() {
  testWidgets('Check for Updates opens About, wherever the window is, and '
      'checks', (tester) async {
    final mac = _Mac(tester, {'current': true});
    final app = await _open(tester);
    expect(mac.calls, ['resume']);
    app.desktopWindow!.actions.clear();

    await chooseMenuItem(tester, 'Check for Updates…');
    await pumpUntilFound(tester, find.byKey(const Key('update-status')));

    expect(mac.calls, ['resume', 'check']);
    expect(app.desktopWindow!.actions, contains(WindowAction.show));
    expect(_status(tester), (
      title: 'GR Photo is up to date',
      subtitle: 'Version 1.2.3',
    ));

    // Settings is where it was left when it is opened the usual way.
    await tapWhenReady(tester, find.byKey(const Key('settings-back')));
    app.models.desktopNavigation.show(DesktopPage.library);
    await pumpRounds(tester, 3);
    app.models.desktopNavigation.show(DesktopPage.settings);
    await pumpUntilFound(tester, find.byKey(const Key('setting-about')));
    await app.dispose();
  }, variant: onMac);

  testWidgets('an update downloads in the background, then a dot leads to it '
      'and it installs only when asked', (tester) async {
    final mac = _Mac(tester, {'current': true});
    final app = await _open(tester);
    await chooseMenuItem(tester, 'Check for Updates…');
    await pumpUntilFound(tester, find.byKey(const Key('update-status')));
    final height = _height(tester);
    const release = {'version': '1.3.0', 'size': 48000000};

    await mac.become({...release, 'action': 'DOWNLOAD', 'percent': 43});
    expect(_status(tester), (
      title: 'GR Photo 1.3.0 is available',
      subtitle: 'Downloading update… 43%',
    ));
    expect(_height(tester), height);
    expect(_dotOn('sidebar-settings'), findsNothing);

    await mac.become({...release, 'ready': true});
    expect(
      _status(tester).subtitle,
      'Will be installed when you quit GR Photo',
    );
    expect(_dotOn('sidebar-settings'), findsOneWidget);
    await tapWhenReady(tester, find.byKey(const Key('settings-back')));
    expect(_dotOn('setting-about'), findsOneWidget);
    expect(mac.calls, isNot(contains('install')));

    await tapWhenReady(tester, find.byKey(const Key('setting-about')));
    await tapWhenReady(tester, find.byKey(const Key('update-install')));
    expect(mac.calls, contains('install'));
    await app.dispose();
  }, variant: onMac);

  testWidgets('without automatic checks nothing is downloaded by itself, and '
      'a failure says what to do', (tester) async {
    final mac = _Mac(tester, {});
    final app = await _open(tester);
    await chooseMenuItem(tester, 'Check for Updates…');
    final downloads = find.descendant(
      of: find.byKey(const Key('update-downloads')),
      matching: find.byType(DesktopSwitch),
    );
    await pumpUntilFound(tester, downloads);
    expect(tester.widget<DesktopSwitch>(downloads).value, isTrue);

    await tapWhenReady(
      tester,
      find.descendant(
        of: find.byKey(const Key('update-checks')),
        matching: find.byType(DesktopSwitch),
      ),
    );
    await pumpRounds(tester, 3);
    expect(mac.state['checks'], isFalse);
    expect(tester.widget<DesktopSwitch>(downloads).value, isFalse);
    expect(tester.widget<DesktopSwitch>(downloads).onChanged, isNull);

    await mac.become({'version': '1.3.0', 'size': 1000});
    await tapWhenReady(tester, find.byKey(const Key('update-download')));
    expect(mac.calls.last, 'download');
    await mac.become({'error': 'LOCATION'});
    expect(_status(tester).subtitle, contains('Applications folder'));
    await app.dispose();
  }, variant: onMac);

  testWidgets('the card fits the smallest window in every language', (
    tester,
  ) async {
    final mac = _Mac(tester, {'current': true});
    final app = await _open(tester, size: const Size(960, 640));
    await chooseMenuItem(tester, 'Check for Updates…');
    await pumpUntilFound(tester, find.byKey(const Key('update-status')));
    for (final language in ['de', 'el', 'hu', 'pl', 'ru', 'th', 'ja']) {
      app.models.settings.language = Locale(language);
      await mac.become({'version': '1.3.0', 'size': 1000, 'ready': true});
      final row = tester.getRect(find.byKey(const Key('update-status')));
      final button = tester.getRect(find.byKey(const Key('update-install')));
      expect(row.contains(button.topLeft), isTrue, reason: language);
      expect(row.contains(button.bottomRight), isTrue, reason: language);
    }
    await app.dispose();
  }, variant: onMac);

  testWidgets('a build that a store updates has no sign of the updater', (
    tester,
  ) async {
    final app = (await tester.runAsync(() => createTestApp(saveCamera: true)))!;
    app.models.settings.connectWhenNearby = false;
    await app.pumpDesktop(tester);
    expect(
      () => menuItem(tester, 'Check for Updates…'),
      throwsA(isA<StateError>()),
    );
    app.models.desktopNavigation.show(DesktopPage.settings);
    await tapWhenReady(tester, find.byKey(const Key('setting-about')));
    expect(find.byKey(const Key('update-status')), findsNothing);
    expect(find.text('Version 1.2.3'), findsOneWidget);
    await app.dispose();
  }, variant: onMac);
}
