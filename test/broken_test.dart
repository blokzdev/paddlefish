import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paddlefish/ui/feedback.dart';

void main() {
  testWidgets('a screen that fails to draw says so and offers a way back', (tester) async {
    final usual = ErrorWidget.builder;
    ErrorWidget.builder = (_) => const Broken();
    try {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(builder: (_) => Builder(builder: (_) => throw StateError('broken'))),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isStateError);
      await tester.tap(find.text('Go back'));
      await tester.pumpAndSettle();
      expect(find.text('Open'), findsOneWidget);
    } finally {
      ErrorWidget.builder = usual;
    }
  });
}
