import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_menu.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/test_app.dart';

void main() {
  testWidgets('an option is chosen with the pointer or the keyboard alone', (
    tester,
  ) async {
    var chosen = 2;
    await tester.pumpWidget(
      MaterialApp(
        theme: grTheme(GrColors.light),
        home: Material(
          child: StatefulBuilder(
            builder: (context, setState) => DesktopOptionRow<int>(
              title: 'Filter',
              values: const [1, 2, 3],
              selected: chosen,
              labelOf: (value) => 'Option $value',
              onSelected: (value) => setState(() => chosen = value),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Filter'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Option 3'));
    await tester.pumpAndSettle();
    expect(chosen, 3);
    expect(find.text('Option 1'), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(chosen, 2);
  }, variant: onMac);
}
