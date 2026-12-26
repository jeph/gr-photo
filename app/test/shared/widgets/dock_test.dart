import 'package:flutter_test/flutter_test.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/dock.dart';
import 'package:material_ui/material_ui.dart';

/// Pumps a dock of three pages with [selected] chosen, on a phone-sized
/// screen.
Future<void> _pump(WidgetTester tester, int selected) async {
  tester.view
    ..physicalSize = const Size(393, 852)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: grTheme(GrColors.light),
      home: Scaffold(
        body: Center(
          child: Dock<int>(
            items: [
              for (final (i, name) in ['Library', 'Shoot', 'Looks'].indexed)
                DockItem(
                  i,
                  icon: Icons.circle_outlined,
                  label: name,
                  key: ValueKey('dock:$i'),
                ),
            ],
            selected: selected,
            onSelect: (_) {},
          ),
        ),
      ),
    ),
  );
}

/// The state of the animation of the button of page [i].
State _animation(WidgetTester tester, int i) => tester.state(
  find.descendant(
    of: find.byKey(ValueKey('dock:$i')),
    matching: find.byType(AnimatedContainer),
  ),
);

void main() {
  testWidgets('choosing another page animates the buttons it changes rather '
      'than building them again', (tester) async {
    await _pump(tester, 0);
    final first = _animation(tester, 0);
    final second = _animation(tester, 1);

    await _pump(tester, 1);
    expect(_animation(tester, 0), same(first));
    expect(_animation(tester, 1), same(second));
    // Half-way through, the newly chosen button is still growing.
    await tester.pump(const Duration(milliseconds: 100));
    final growing = tester.getSize(find.byKey(const ValueKey('dock:1')));
    await tester.pumpAndSettle();
    final grown = tester.getSize(find.byKey(const ValueKey('dock:1')));
    expect(growing.width, lessThan(grown.width));
  });
}
