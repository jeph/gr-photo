import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grphoto/src/updates/data/platform_app_updater.dart';
import 'package:grphoto/src/updates/domain/app_updates.dart';
import 'package:grphoto/src/updates/presentation/update_host.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/test_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const updater = PlatformAppUpdater();
  test('only the builds that no store updates offer updates', () {
    const offering = {
      TargetPlatform.android: 'standalone',
      TargetPlatform.macOS: 'prod',
      TargetPlatform.iOS: 'none',
    };
    try {
      for (final MapEntry(key: platform, value: own) in offering.entries) {
        debugDefaultTargetPlatformOverride = platform;
        for (final flavor in ['dev', 'prod', 'standalone', null]) {
          final updates = AppUpdates.forBuild(flavor, updater);
          expect(updates != null, flavor == own, reason: '$platform $flavor');
          updates?.dispose();
        }
      }
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  const channel = MethodChannel('io.jeph.grphoto/updates');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  testWidgets('a release can be deferred without installing or downloading', (
    tester,
  ) async {
    final app = (await tester.runAsync(createTestApp))!;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final updates = AppUpdates.forBuild('standalone', updater)!;
    var seen = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, anyOf('resume', 'seen'));
      if (call.method == 'seen') seen = true;
      return {'announce': !seen, 'version': '0.0.42', 'size': 1000};
    });
    await app.pumpWithin(
      tester,
      UpdateHost(updates: updates, child: const Scaffold()),
    );
    await tester.pumpAndSettle();
    expect(find.text('GR Photo 0.0.42 is available'), findsOneWidget);
    await tester.tap(find.text('Later'));
    await tester.pumpAndSettle();
    expect(find.text('GR Photo 0.0.42 is available'), findsNothing);
    expect(seen, isTrue);
    await app.dispose();
    updates.dispose();
  });

  testWidgets('manual updates work with automatic checks off, and only '
      'verified downloads offer installation', (tester) async {
    final app = (await tester.runAsync(createTestApp))!;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final updates = AppUpdates.forBuild('standalone', updater)!;
    final state = <String, Object?>{'open': true, 'current': true};
    var attempts = 0;
    var installs = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'seen':
          state['open'] = false;
        case 'configure':
          state.addAll((call.arguments as Map).cast<String, Object?>());
        case 'check':
          state.addAll({
            'current': false,
            'version': '0.0.43',
            'size': 12000000,
          });
        case 'download':
          attempts++;
          state['error'] = attempts == 1 ? 'INVALID' : null;
          state['ready'] = attempts > 1;
        case 'install':
          installs++;
          state['error'] = 'PERMISSION';
      }
      return state;
    });
    await app.pumpWithin(
      tester,
      UpdateHost(updates: updates, child: const Scaffold()),
    );
    await tester.pumpAndSettle();
    Future<void> tap(String label) async {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    expect(find.text('GR Photo is up to date'), findsOneWidget);
    await tap('Check automatically');
    expect(tester.widget<Switch>(find.byType(Switch).last).onChanged, isNull);
    await tap('Check now');
    expect(find.text('GR Photo 0.0.43 is available'), findsOneWidget);
    await tap('Download update');
    expect(find.textContaining('could not be verified'), findsOneWidget);
    expect(find.text('Install update'), findsNothing);
    await tap('Download update');
    expect(installs, 0);
    await tap('Install update');
    expect(installs, 1);
    expect(find.textContaining('Allow GR Photo'), findsOneWidget);
    await app.dispose();
    updates.dispose();
  });
}
