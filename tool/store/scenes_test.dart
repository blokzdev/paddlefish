import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paddlefish/features/edit/edit_model.dart';
import 'package:paddlefish/features/viewer/page_spot.dart';
import 'package:paddlefish/features/viewer/viewer_model.dart';
import 'package:paddlefish/features/viewer/viewer_screen.dart';

import '../../test/screens/stage.dart';

/// The screens in the store's pictures. `render.js` puts words around them.
///
///     SHOTS=1 SCALE=3 flutter test tool/store/scenes_test.dart
void main() {
  LiveTestWidgetsFlutterBinding().framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  const windows = TargetPlatformVariant({TargetPlatform.windows});

  ViewerModel viewerOf(WidgetTester tester) => tester.element(find.byType(ViewerScreen)).viewer;

  /// Where the text that starts with [start] is in the window. A page has to be in Edit for this.
  Rect boxOf(WidgetTester tester, String start) {
    final v = viewerOf(tester),
        box = PageSpot.of(v.pdf, 1)!.box(
          [for (final t in v.edit.partsOn(1)!.texts) EditPart(1, text: t)]
              .firstWhere((p) => p.text!.text.startsWith(start))
              .rect,
        );
    return Rect.fromPoints(v.pdf.localToGlobal(box.topLeft)!, v.pdf.localToGlobal(box.bottomRight)!);
  }

  Future<Map<String, Rect>> boxes(Stage stage, List<String> starts) async {
    viewerOf(stage.tester).enter(ViewerMode.edit);
    await stage.settle(1200);
    final found = {for (final s in starts) s: boxOf(stage.tester, s)};
    viewerOf(stage.tester).enter(ViewerMode.read);
    await stage.settle();
    return found;
  }

  Future<void> draw(Stage stage, List<Offset> path) async {
    final finger = await stage.tester.startGesture(path.first, kind: PointerDeviceKind.touch);
    for (var i = 1; i < path.length; i++) {
      for (var t = 1; t <= 8; t++) {
        await finger.moveTo(Offset.lerp(path[i - 1], path[i], t / 8)!);
        await stage.tester.pump(const Duration(milliseconds: 16));
      }
    }
    await finger.up();
    await stage.settle(900);
  }

  testWidgets('reading and marking up', (tester) async {
    final stage = await Stage.open(tester);
    await stage.openDocument(stage.fixture('letter', as: 'Boat quote'));
    await stage.shot('store_read');
    final at = await boxes(stage, ['Thank you', r'$1,055', 'The patch']);
    await stage.tapText('Mark up');
    await stage.tapText('Highlight');
    final patch = at['The patch']!;
    await draw(stage, [patch.topLeft + const Offset(2, 5), patch.topRight + const Offset(-4, 5)]);
    await stage.tapText('Draw');
    final total = at[r'$1,055']!.inflate(9);
    await draw(stage, [
      for (final (x, y) in [
        (0.1, 0.5),
        (0.3, 0.0),
        (0.8, 0.02),
        (1.0, 0.5),
        (0.75, 1.0),
        (0.25, 0.98),
        (0.02, 0.6),
        (0.2, 0.05),
      ])
        Offset(total.left + total.width * x, total.top + total.height * y),
    ]);
    await stage.tapText('Comment');
    await tester.tapAt(at['Thank you']!.topRight + const Offset(8, 0));
    await stage.settle();
    await stage.type('Ask if the pump comes with a warranty');
    await stage.tapText('Done');
    await stage.tapText('Done');
    await viewerOf(tester).moves.zoomAt(at[r'$1,055']!.center - const Offset(0, 60));
    await stage.settle();
    viewerOf(tester).moves.nudge(const Offset(9, 0));
    await stage.settle(1200);
    await stage.shot('store_mark');
  });

  testWidgets('editing', (tester) async {
    final stage = await Stage.open(tester);
    await stage.openDocument(stage.fixture('letter', as: 'Boat quote'));
    await stage.tapText('Edit');
    await stage.settle(1200);
    await tester.tapAt(boxOf(tester, 'Thank you').center);
    await stage.settle();
    await tester.tapAt(boxOf(tester, 'Thank you').center);
    await stage.settle();
    final field = tester.widget<TextField>(find.byType(TextField));
    await stage.type(field.controller!.text.replaceFirst('skiff', 'little blue skiff'));
    await stage.settle(400);
    await stage.shot('store_edit');
  });

  testWidgets('signing', (tester) async {
    final stage = await Stage.open(tester);
    await stage.openDocument(stage.fixture('letter', as: 'Boat quote'));
    await stage.tapText('Fill & sign');
    await stage.tapText('Sign');
    await stage.tapText('Type');
    await stage.type('Maya Lindqvist');
    await stage.tapText('Use signature');
    await tester.tapAt(const Offset(230, 590));
    await stage.settle();
    await stage.shot('store_sign');
  });

  testWidgets('redacting', (tester) async {
    final stage = await Stage.open(tester);
    await stage.openDocument(stage.fixture('report', as: 'River report'));
    await stage.tapTip('More');
    await stage.tapText('Redact');
    await stage.tapText('Find');
    await stage.waitFor(find.textContaining('Email addresses'));
    await stage.tapText('Mark 5 places');
    await stage.tapText('Redact');
    await stage.settle(2500);
    await stage.shot('store_redact');
  });

  testWidgets('the documents', (tester) async {
    final stage = await Stage.open(tester, theme: ThemeMode.dark);
    for (final (name, title) in [
      ('form', 'Volunteer form'),
      ('news', 'Village news'),
      ('claim', 'Expense claim'),
      ('letter', 'Boat quote'),
    ]) {
      stage.files.nextPick = [stage.fixture(name, as: title)];
      await stage.tapText('Open PDF');
      await stage.waitFor(find.byTooltip('Back'));
      await stage.settle(900);
      await stage.tapTip('Back');
      await stage.settle();
    }
    await stage.shot('store_home');
  });

  testWidgets('reading on a computer', variant: windows, (tester) async {
    final stage = await Stage.open(tester, size: desktop);
    await stage.openDocument(stage.fixture('news', as: 'Village news'));
    await stage.tapText('Contents');
    await stage.shot('store_desktop_read');
  });

  testWidgets('editing on a computer', variant: windows, (tester) async {
    final stage = await Stage.open(tester, size: desktop);
    await stage.openDocument(stage.fixture('letter', as: 'Boat quote'));
    await stage.tapText('Edit');
    await stage.settle(1200);
    await tester.tapAt(boxOf(tester, 'The patch').center, kind: PointerDeviceKind.mouse);
    await stage.settle(900);
    await stage.shot('store_desktop_edit');
  });

  testWidgets('filling in on a computer', variant: windows, (tester) async {
    final stage = await Stage.open(tester, size: desktop);
    await stage.openDocument(stage.fixture('claim', as: 'Expense claim'));
    await stage.tapText('Fill & sign');
    await stage.tapText('Fields');
    for (final answer in ['Maya Lindqvist', 'Oct 14, 2026', '17/10/2026', '4471']) {
      await stage.type(answer);
      await stage.tapTip('Next field');
    }
    await stage.shot('store_desktop_fill');
  });
}
