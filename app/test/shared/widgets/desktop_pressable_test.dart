import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:grphoto/src/shared/widgets/desktop_button.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/test_app.dart';

void main() {
  for (final (what, last) in const [
    ('disabled', DesktopButton(label: 'Last', onPressed: null)),
    ('removed', null),
  ]) {
    testWidgets('a focused button that is $what does not hand Space to the '
        'one focused before', (tester) async {
      final pressed = <String>[];
      Future<void> pump(Widget? last) => tester.pumpWidget(
        MaterialApp(
          theme: grTheme(GrColors.light),
          home: Material(
            child: Column(
              children: [
                DesktopButton(
                  label: 'First',
                  onPressed: () => pressed.add('first'),
                ),
                ?last,
              ],
            ),
          ),
        ),
      );
      await pump(
        DesktopButton(label: 'Last', onPressed: () => pressed.add('last')),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      expect(pressed, ['last']);

      await pump(last);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      expect(pressed, ['last']);
    }, variant: onMac);
  }
}
