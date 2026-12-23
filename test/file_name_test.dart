import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paddlefish/ui/file_name.dart';

void main() {
  Future<String> shown(WidgetTester tester, String name, double width) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: SizedBox(
            width: width,
            // Every letter of the test font is as wide as it is tall.
            child: FileName(name, style: const TextStyle(fontSize: 10)),
          ),
        ),
      ),
    );
    return tester.widget<Text>(find.byType(Text)).data!;
  }

  testWidgets('a long name keeps what tells it from its copies', (tester) async {
    expect(await shown(tester, 'Doctor letter', 200), 'Doctor letter');
    expect(await shown(tester, 'Doctor letter (redacted)', 200), 'Doctor l… (redacted)');
    expect(await shown(tester, 'Membership Rosa', 120), 'Member… Rosa');
    // Nothing to hold on to but the last letters.
    expect(await shown(tester, 'IMG_20260508_113355', 120), 'IMG_2…113355');
    // No room for both, so the start wins.
    expect(await shown(tester, 'Doctor letter (redacted)', 100), 'Doctor letter (redacted)');
  });
}
