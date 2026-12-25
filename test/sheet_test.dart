import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paddlefish/ui/sheet.dart';
import 'package:paddlefish/ui/tokens.dart';

void main() {
  testWidgets('the menu of a right-click is in view as a whole, wherever that was', (tester) async {
    tester.view
      ..physicalSize = const Size(1280, 800)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late BuildContext here;
    await tester.pumpWidget(
      MaterialApp(
        theme: lightTheme,
        home: Builder(
          builder: (context) {
            here = context;
            return const Scaffold();
          },
        ),
      ),
    );
    for (final at in const [Offset(400, 40), Offset(400, 450), Offset(1270, 790)]) {
      final chosen = showChoices<int>(
        here,
        from: at & Size.zero,
        width: 260,
        choices: [for (var i = 0; i < 9; i++) SheetChoice(i, Icons.copy_rounded, 'Option $i')],
      );
      await tester.pumpAndSettle();
      final card = tester.getRect(find.ancestor(of: find.text('Option 0'), matching: find.byType(Material)).last);
      for (final row in ['Option 0', 'Option 8']) {
        final box = tester.getRect(find.text(row));
        expect(box.top >= card.top && box.bottom <= card.bottom, isTrue, reason: '$row, at $at');
        expect(box.top > 0 && box.bottom < 800 && box.right < 1280, isTrue, reason: '$row, at $at');
      }
      await tester.tap(find.text('Option 8'));
      expect(await chosen, 8);
      await tester.pumpAndSettle();
    }
  });
}
