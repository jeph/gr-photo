import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_button.dart';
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

  testWidgets('a menu too long to show whole opens on the chosen value', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: grTheme(GrColors.light),
        home: Material(
          child: DesktopOptionRow<int>(
            title: 'Filter',
            values: [for (var i = 1; i <= 50; i++) i],
            selected: 40,
            labelOf: (value) => 'Option $value',
            onSelected: (_) {},
          ),
        ),
      ),
    );
    await tester.tap(find.text('Filter'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey(40)).hitTestable(), findsOneWidget);

    for (var i = 0; i < 9; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    }
    expect(find.byKey(const ValueKey(49)).hitTestable(), findsOneWidget);
  }, variant: onMac);

  testWidgets('an open menu stays where it is when the value changes', (
    tester,
  ) async {
    late StateSetter set;
    var chosen = 40;
    await tester.pumpWidget(
      MaterialApp(
        theme: grTheme(GrColors.light),
        home: Material(
          child: StatefulBuilder(
            builder: (context, setState) {
              set = setState;
              return DesktopOptionRow<int>(
                title: 'Filter',
                values: [for (var i = 1; i <= 50; i++) i],
                selected: chosen,
                labelOf: (value) => 'Option $value',
                onSelected: (_) {},
              );
            },
          ),
        ),
      ),
    );
    await tester.tap(find.text('Filter'));
    await tester.pumpAndSettle();
    final item = find.byKey(const ValueKey(38));
    final before = tester.getRect(item);
    for (final value in [10, 48]) {
      set(() => chosen = value);
      await tester.pumpAndSettle();
      expect(tester.getRect(item), before);
    }
  }, variant: onMac);

  testWidgets('Enter held opens a menu of actions and runs none', (
    tester,
  ) async {
    var runs = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: grTheme(GrColors.light),
        home: Material(
          child: Center(
            child: DesktopActionMenu(
              actions: [
                DesktopMenuAction(label: 'JPEG', onSelected: () => runs++),
              ],
              builder: (context, open) =>
                  DesktopButton(label: 'Download', onPressed: open),
            ),
          ),
        ),
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    for (var i = 0; i < 3; i++) {
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('JPEG'), findsOneWidget);
    }
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    expect(runs, 0);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(runs, 1);
  }, variant: onMac);

  testWidgets('Space held opens the menu and leaves it open', (tester) async {
    final chosen = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: grTheme(GrColors.light),
        home: Material(
          child: DesktopOptionRow<int>(
            title: 'Filter',
            values: const [1, 2],
            selected: 2,
            labelOf: (value) => 'Option $value',
            onSelected: chosen.add,
          ),
        ),
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    for (var i = 0; i < 3; i++) {
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(find.text('Option 1'), findsOneWidget);
    }
    await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
    expect(chosen, isEmpty);

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(chosen, [2]);
  }, variant: onMac);
}
