import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_button.dart';
import 'package:grphoto/src/shared/widgets/desktop_menu.dart';
import 'package:grphoto/src/shared/widgets/desktop_shortcuts.dart';
import 'package:grphoto/src/shared/widgets/desktop_slider.dart';
import 'package:material_ui/material_ui.dart';

/// Space and the right arrow on a page with a button, a slider and a text
/// field, each focused in turn.
void main() {
  late List<String> done;
  late FocusNode field;

  Future<void> pump(WidgetTester tester, {bool shown = true}) {
    done = [];
    field = FocusNode();
    addTearDown(field.dispose);
    return tester.pumpWidget(
      MaterialApp(
        theme: grTheme(GrColors.light),
        home: TickerMode(
          enabled: shown,
          child: DesktopShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.space): () =>
                  done.add('space'),
              const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
                  done.add('right'),
              const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                  done.add('down'),
              const SingleActivator(LogicalKeyboardKey.escape): () =>
                  done.add('escape'),
              const SingleActivator(LogicalKeyboardKey.keyI, meta: true): () =>
                  done.add('info'),
            },
            child: Material(
              child: Column(
                children: [
                  DesktopButton(
                    label: 'Button',
                    onPressed: () => done.add('button'),
                  ),
                  DesktopSlider(
                    value: 2,
                    min: 0,
                    max: 4,
                    divisions: 4,
                    label: 'Slider',
                    onChanged: (value) => done.add('slider $value'),
                  ),
                  TextField(focusNode: field),
                  DesktopOptionRow<int>(
                    title: 'Menu',
                    values: const [1, 2],
                    selected: null,
                    labelOf: (value) => 'Option $value',
                    onSelected: (value) => done.add('option $value'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> press(WidgetTester tester) async {
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pump();
  }

  const mac = TargetPlatformVariant({TargetPlatform.macOS});

  testWidgets('keys work with nothing focused', (tester) async {
    await pump(tester);
    await press(tester);
    expect(done, ['space', 'right', 'info']);
  }, variant: mac);

  testWidgets('a focused button takes Space, a focused slider the arrows', (
    tester,
  ) async {
    await pump(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await press(tester);
    expect(done, ['button', 'right', 'info']);

    done.clear();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await press(tester);
    expect(done, ['space', 'slider 3.0', 'info']);
  }, variant: mac);

  testWidgets('typing in a field runs nothing', (tester) async {
    await pump(tester);
    field.requestFocus();
    await tester.pump();
    await press(tester);
    expect(done, isEmpty);
  }, variant: mac);

  testWidgets('an open menu takes the arrows and Esc', (tester) async {
    await pump(tester);
    await tester.tap(find.text('Menu'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(done, ['option 2']);

    done.clear();
    await tester.tap(find.text('Menu'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Option 1'), findsNothing);
    expect(done, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(done, ['escape']);
  }, variant: mac);

  testWidgets('an open menu takes the keys with none of its items focused', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.text('Menu'));
    await tester.pumpAndSettle();
    FocusManager.instance.primaryFocus!.unfocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(done, isEmpty);
    expect(find.text('Option 1'), findsOneWidget);
  }, variant: mac);

  testWidgets('a page that is not shown, or is under another, runs nothing', (
    tester,
  ) async {
    await pump(tester, shown: false);
    await press(tester);
    expect(done, isEmpty);

    await pump(tester);
    showDialog<void>(
      context: tester.element(find.byType(TextField)),
      builder: (_) => const SizedBox(),
    ).ignore();
    await tester.pumpAndSettle();
    await press(tester);
    expect(done, isEmpty);
  }, variant: mac);
}
