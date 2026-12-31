import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';
import 'package:grphoto/src/shoot/presentation/shoot_format.dart';
import 'package:material_ui/material_ui.dart';

import '../support/gr2_test_app.dart';
import '../support/test_app.dart';

void main() {
  testWidgets(
    'Welcome shows GR II experimental chip and full Wi-Fi setup adds GR II',
    (tester) async {
      final h = await Gr2TestApp.create(tester);
      try {
        await h.pumpApp(tester);
        await pumpUntilFound(tester, find.byKey(const Key('cameras-welcome')));

        // Welcome screen lists GR II with an Experimental pill.
        expect(find.text('GR II'), findsOneWidget);
        expect(find.byKey(const Key('experimental-badge')), findsOneWidget);

        // Step 1: Add a camera shows Ricoh GR II even with Bluetooth off.
        await tapWhenReady(tester, find.byKey(const Key('cameras-add')));
        await pumpUntilFound(tester, find.byKey(const Key('pairing-find')));
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byKey(const Key('pairing-add-gr2')), findsOneWidget);

        // Step 2: Turn on camera Wi-Fi.
        await tester.ensureVisible(find.byKey(const Key('pairing-add-gr2')));
        await tester.pump();
        await tapWhenReady(tester, find.byKey(const Key('pairing-add-gr2')));
        await pumpUntilFound(
          tester,
          find.byKey(const Key('wifi-setup-turn-on')),
        );
        await tester.pump(const Duration(milliseconds: 400));
        await tapWhenReady(tester, find.byKey(const Key('wifi-setup-next')));

        // Step 3: Enter SSID & password and verify against /v1/props.
        await pumpUntilFound(
          tester,
          find.byKey(const Key('wifi-setup-credentials')),
        );
        await tester.enterText(
          find.byKey(const Key('wifi-setup-ssid')),
          'RICOH_005301',
        );
        await tester.enterText(
          find.byKey(const Key('wifi-setup-password')),
          '5E005301',
        );
        await tester.pump();
        await tapWhenReady(tester, find.byKey(const Key('wifi-setup-connect')));

        // Step 4: Added summary confirms serial, firmware, SSID and badge.
        await pumpUntilFound(tester, find.byKey(const Key('wifi-setup-done')));
        expect(find.textContaining('1234567'), findsOneWidget);
        expect(find.textContaining('03.00'), findsOneWidget);
        expect(find.textContaining('RICOH_005301'), findsOneWidget);

        // Done returns to Cameras screen with the saved GR II card.
        await tapWhenReady(
          tester,
          find.byKey(const Key('wifi-setup-done-button')),
        );
        await pumpUntilFound(tester, find.byKey(const Key('camera-card')));
        expect(h.models.cameras.current?.isWifiOnly, isTrue);
        expect(h.models.cameras.current?.isExperimental, isTrue);
      } finally {
        await h.dispose(tester);
      }
    },
  );

  testWidgets(
    'Wi-Fi setup reports a wrong model, old firmware and a failed save',
    (tester) async {
      final h = await Gr2TestApp.create(tester);
      try {
        await h.pumpApp(tester);
        await pumpUntilFound(tester, find.byKey(const Key('cameras-welcome')));
        await tapWhenReady(tester, find.byKey(const Key('cameras-add')));
        await pumpUntilFound(tester, find.byKey(const Key('pairing-add-gr2')));
        await tester.pump(const Duration(milliseconds: 400));
        await tester.ensureVisible(find.byKey(const Key('pairing-add-gr2')));
        await tester.pump();
        await tapWhenReady(tester, find.byKey(const Key('pairing-add-gr2')));
        await pumpUntilFound(tester, find.byKey(const Key('wifi-setup-next')));
        await tester.pump(const Duration(milliseconds: 400));
        await tapWhenReady(tester, find.byKey(const Key('wifi-setup-next')));
        await pumpUntilFound(
          tester,
          find.byKey(const Key('wifi-setup-credentials')),
        );

        await tester.enterText(
          find.byKey(const Key('wifi-setup-ssid')),
          'RICOH_005301',
        );
        await tester.enterText(
          find.byKey(const Key('wifi-setup-password')),
          '5E005301',
        );
        await tester.pump();

        // Wrong model.
        h.server.model = 'RICOH GR IV';
        await tapWhenReady(tester, find.byKey(const Key('wifi-setup-connect')));
        await pumpUntilFound(
          tester,
          find.byKey(const Key('wifi-setup-error-notGr2')),
        );

        // Firmware older than 1.10.
        h.server.model = 'GR II';
        h.server.firmwareVersion = '01.00';
        await tapWhenReady(tester, find.byKey(const Key('wifi-setup-connect')));
        await pumpUntilFound(
          tester,
          find.byKey(const Key('wifi-setup-error-unsupportedFirmware')),
        );

        // A camera that answers but cannot be saved: a folder takes the place
        // of cameras.json.
        h.server.firmwareVersion = '03.00';
        Directory('${h.models.services.dataDir.path}/cameras.json')
            .createSync();
        await tapWhenReady(tester, find.byKey(const Key('wifi-setup-connect')));
        await pumpUntilFound(
          tester,
          find.byKey(const Key('wifi-setup-error-saveFailed')),
        );
        expect(find.byKey(const Key('wifi-setup-progress')), findsNothing);
      } finally {
        await h.dispose(tester);
      }
    },
  );

  testWidgets('GR II card, sheet power-off, failure view, details Edit Wi-Fi, '
      'Library and Live view', (tester) async {
    final h = await Gr2TestApp.create(tester, saveGr2: true);
    try {
      await h.pumpApp(tester);
      await pumpUntilFound(tester, find.byKey(const Key('camera-card')));

      // Card omits BLE power button and Looks; shows Experimental badge,
      // Wi-Fi off chip, Library and Shoot.
      expect(find.byKey(const Key('camera-card-power')), findsNothing);
      expect(find.byKey(const Key('camera-card-looks')), findsNothing);
      expect(find.byKey(const Key('camera-card-library')), findsOneWidget);
      expect(find.byKey(const Key('camera-card-shoot')), findsOneWidget);
      expect(find.byKey(const Key('experimental-badge')), findsOneWidget);
      expect(find.text('Wi-Fi off'), findsOneWidget);

      // Camera details has Camera Wi-Fi row and updates saved credentials.
      await tapWhenReady(tester, find.byKey(const Key('camera-card-more')));
      await pumpUntilFound(tester, find.byKey(const Key('camera-details')));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const Key('camera-details-wifi')), findsOneWidget);
      expect(find.text('Added'), findsOneWidget);

      await tapWhenReady(tester, find.byKey(const Key('camera-details-wifi')));
      await pumpUntilFound(
        tester,
        find.byKey(const Key('camera-wifi-ssid-field')),
      );
      await tester.enterText(
        find.byKey(const Key('camera-wifi-ssid-field')),
        'RICOH_005399',
      );
      await tester.pump();
      await tapWhenReady(tester, find.byKey(const Key('camera-wifi-save')));
      await pumpUntil(
        tester,
        () => h.models.cameras.current?.wifiSsid == 'RICOH_005399',
        reason: 'saved updated SSID',
      );
      h.server.ssid = 'RICOH_005399';
      await tester.pump(const Duration(milliseconds: 300));
      await tapWhenReady(
        tester,
        find.byKey(const Key('camera-details-back'), skipOffstage: false),
      );
      await pumpUntilFound(tester, find.byKey(const Key('camera-card')));
      await tester.pump(const Duration(milliseconds: 400));

      // Open Library: connects over Wi-Fi, syncs clock, lists photo once.
      await tapWhenReady(tester, find.byKey(const Key('camera-card-library')));
      await pumpUntil(
        tester,
        () => h.models.connection.status == ConnectionStatus.connected,
        reason: 'connected to mock GR II',
      );
      await pumpUntil(
        tester,
        () => h.server.datetimeUpdates.isNotEmpty,
        reason: 'HTTP clock sync sent',
      );

      // Camera sheet omits Bluetooth row and offers HTTP Turn camera off.
      await tapWhenReady(tester, find.byKey(const Key('camera-pill')));
      await pumpUntilFound(tester, find.byKey(const Key('camera-sheet')));
      expect(find.byKey(const Key('camera-sheet-bluetooth')), findsNothing);
      expect(find.byKey(const Key('camera-sheet-wifi')), findsOneWidget);
      expect(find.byKey(const Key('camera-sheet-power-off')), findsOneWidget);
      await tester.tapAt(const Offset(10, 10));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      // Open Shoot: goes straight to Live view without Remote switch, shows
      // Av from /v1/props, hides BLE drive/timer, shows WBMode chip, and
      // tap-to-focus locks AF with AF LOCKED unlock badge.
      await tapWhenReady(tester, find.byKey(const Key('camera-tab-shoot')));
      await pumpUntilFound(tester, find.byKey(const Key('shoot-live')));
      expect(find.byKey(const Key('shoot-remote')), findsNothing);
      expect(find.byKey(const Key('live-chip-drive')), findsNothing);
      expect(find.byKey(const Key('live-chip-timer')), findsNothing);
      await pumpUntilFound(tester, find.byKey(const Key('live-chip-WBMode')));
      expect(find.text('Av'), findsOneWidget);

      await pumpUntilFound(tester, find.byKey(const Key('live-picture')));
      await tapWhenReady(tester, find.byKey(const Key('live-picture')));
      await pumpUntilFound(tester, find.byKey(const Key('live-af-locked')));
      expect(h.server.focusLockCalls, greaterThanOrEqualTo(1));
      await tapWhenReady(tester, find.byKey(const Key('live-af-locked')));
      await pumpUntil(
        tester,
        () => h.server.focusUnlockCalls >= 1,
        reason: 'unlock focus call sent',
      );

      // HTTP power-off in camera sheet sends POST /v1/device/finish.
      await tapWhenReady(tester, find.byKey(const Key('camera-pill')));
      await pumpUntilFound(
        tester,
        find.byKey(const Key('camera-sheet-power-off-button')),
      );
      await tapWhenReady(
        tester,
        find.byKey(const Key('camera-sheet-power-off-button')),
      );
      await pumpUntil(
        tester,
        () => h.server.finishCalls == 1,
        reason: 'POST /v1/device/finish called',
      );
      expect(h.server.imgCtrlCalls, 0);
    } finally {
      await h.dispose(tester);
    }
  });

  test('GR II settingLabel formats empty av/tv, auto_hi, 10.D and effects', () {
    final l10n = lookupAppLocalizations(const Locale('en'));
    expect(settingLabel(l10n, 'av', ''), '---');
    expect(settingLabel(l10n, 'tv', ''), '---');
    expect(settingLabel(l10n, 'tv', '10.13'), '1/1.3');
    expect(settingLabel(l10n, 'tv', '10.25'), '1/2.5');
    expect(settingLabel(l10n, 'tv', '13.10'), '1.3"');
    expect(settingLabel(l10n, 'sv', 'auto_hi'), 'AUTO-HI');
    expect(settingLabel(l10n, 'effect', 'efc_miniature'), 'Miniaturize');
    expect(settingLabel(l10n, 'effect', 'efc_shiny'), 'Brilliance');
  });

  testWidgets('GR II connection failure shows tailored checks and Edit Wi-Fi', (
    tester,
  ) async {
    final h = await Gr2TestApp.create(tester, saveGr2: true);
    try {
      h.server.rejectRequests = true;
      await h.pumpApp(tester);
      await pumpUntilFound(tester, find.byKey(const Key('camera-card')));

      // Open Library when camera HTTP is unreachable -> failure view appears.
      await tapWhenReady(tester, find.byKey(const Key('camera-card-library')));
      await pumpUntilFound(tester, find.byKey(const Key('connect-edit-wifi')));
      expect(find.textContaining('Effect'), findsOneWidget);
      expect(find.byKey(const Key('connect-pair-again')), findsNothing);
    } finally {
      await h.dispose(tester);
    }
  });
}
