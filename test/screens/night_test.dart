import 'package:flutter_test/flutter_test.dart';
import 'package:paddlefish/core/settings.dart';

import 'stage.dart';

void main() {
  LiveTestWidgetsFlutterBinding().framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  Future<void> drag(Stage stage, List<Offset> path) async {
    final finger = await stage.tester.startGesture(path.first);
    for (final to in path.skip(1)) {
      await finger.moveTo(to);
      await stage.tester.pump(const Duration(milliseconds: 16));
    }
    await finger.up();
    await stage.settle(900);
  }

  testWidgets('marks and filled in fields are seen at night', (tester) async {
    final stage = await Stage.open(tester);
    await stage.openDocument(stage.fixture('report'));
    await stage.tapText('Annotate');
    await stage.tapText('Highlight');
    await drag(stage, const [Offset(80, 168), Offset(150, 168), Offset(220, 168), Offset(200, 178)]);
    await stage.tapText('Draw');
    await drag(stage, const [Offset(60, 480), Offset(90, 440), Offset(120, 490), Offset(150, 445), Offset(180, 480)]);
    await stage.tapText('Text');
    await tester.tapAt(const Offset(70, 530));
    await stage.settle();
    await stage.type('Black ink');
    await stage.tapText('Done');
    await stage.settle();
    stage.services.settings.tone = PageTone.night;
    await stage.settle(900);
    await stage.shot('night_marks');
  });

  testWidgets('a form at night', (tester) async {
    final stage = await Stage.open(tester);
    await stage.openDocument(stage.fixture('form'));
    stage.services.settings.tone = PageTone.night;
    await stage.settle(900);
    await stage.shot('night_form');
  });
}
