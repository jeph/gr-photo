import 'package:flutter_test/flutter_test.dart';
import 'package:grphoto/src/pairing/presentation/desktop_pairing_sheet.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/test_app.dart';

void main() {
  testWidgets('without a camera the window offers to add one, the GR II as '
      'experimental', (tester) async {
    final app = (await tester.runAsync(createTestApp))!;
    await app.pumpDesktop(tester, size: const Size(960, 640));
    expect(find.text('Your GR,\non your Mac'), findsOneWidget);
    expect(find.text('GR IV'), findsOneWidget);
    expect(find.text('GR II'), findsOneWidget);
    expect(find.byKey(const Key('experimental-badge')), findsOneWidget);

    await tapWhenReady(tester, find.byKey(const Key('cameras-add')));
    await pumpUntilFound(tester, find.byType(DesktopPairingSheet));
    await app.dispose();
  }, variant: onMac);
}
