import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paddlefish/engine/engine.dart';
import 'package:paddlefish/features/markup/markup_layer.dart';
import 'package:paddlefish/features/markup/tools.dart';
import 'package:paddlefish/features/viewer/page_spot.dart';
import 'package:paddlefish/ui/dock.dart';

import 'stage.dart';

/// The habits people bring to marking up, found by watching them use the app.
void main() {
  LiveTestWidgetsFlutterBinding().framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  List<Markup> marksOf(WidgetTester tester, [int page = 1]) => viewerOf(tester).session.marksOn(page);

  /// Where a spot on a page is on the screen, both counted from the top left.
  Offset onScreen(WidgetTester tester, double x, double y, {int page = 1}) {
    final spot = PageSpot.of(viewerOf(tester).pdf, page)!, layer = find.byType(MarkupLayer);
    return tester.getTopLeft(layer) + spot.rect.topLeft + Offset(x, y) * spot.zoom;
  }

  Future<void> swipe(Stage stage, Offset from, Offset to, {PointerDeviceKind kind = PointerDeviceKind.touch}) async {
    final finger = await stage.tester.startGesture(from, kind: kind);
    for (var t = 1; t <= 6; t++) {
      await finger.moveTo(Offset.lerp(from, to, t / 6)!);
      await stage.tester.pump(const Duration(milliseconds: 16));
    }
    await finger.up();
    await stage.settle(600);
  }

  testWidgets('keeps what was written, however a note is closed', (tester) async {
    final stage = await Stage.open(tester);
    await stage.openDocument(stage.fixture('report'));
    await stage.tapText('Annotate');
    await stage.tapText('Comment');
    expect(find.text('Tap to place the comment'), findsOneWidget);
    await stage.shot('comment_hint');
    final at = onScreen(tester, 300, 300);
    await tester.tapAt(at);
    await stage.settle();
    await stage.type('Bring the ladder');
    await tester.tapAt(const Offset(200, 60)); // Beside the sheet.
    await stage.settle();
    expect(marksOf(tester).single.text, 'Bring the ladder');

    // Tapping it reads it, with the tool still in hand, and leaves no second note.
    await tester.tapAt(at);
    await stage.settle();
    expect(find.text('Bring the ladder'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    await stage.shot('marking_note_read');
    await stage.tapText('Edit');
    await stage.type('Bring the ladder tomorrow');
    await tester.tapAt(const Offset(200, 60));
    await stage.settle();
    expect(marksOf(tester).single.text, 'Bring the ladder tomorrow');

    // Undo and redo stay where they are, so two taps on undo are two undos.
    final undo = tester.getCenter(find.byIcon(Icons.undo_rounded));
    await tester.tapAt(undo);
    await stage.settle();
    expect(marksOf(tester).single.text, 'Bring the ladder');
    expect(tester.getCenter(find.byIcon(Icons.undo_rounded)), undo);
    await tester.tapAt(undo);
    await stage.settle();
    expect(marksOf(tester), isEmpty);
  });

  testWidgets("answers someone's note without touching their words", (tester) async {
    final stage = await Stage.open(tester);
    stage.services.settings.author = 'Jamie';
    await stage.openDocument(stage.fixture('report'));
    await stage.tapText('Annotate');
    await stage.tapText('Comment');
    await tester.tapAt(onScreen(tester, 300, 300));
    await stage.settle();
    await stage.type('Is this right?');
    await stage.tapText('Done');
    await stage.tapText('Done');

    stage.services.settings.author = 'Ada';
    await tester.tapAt(onScreen(tester, 300, 300));
    await stage.settle();
    expect(find.textContaining('Jamie'), findsOneWidget);
    await stage.tapText('Reply');
    await stage.shot('marking_reply');
    expect(find.text('Jamie: Is this right?'), findsOneWidget);
    await stage.type('Yes, checked twice.');
    await stage.tapText('Done');
    final note = marksOf(tester).single;
    expect((note.author, note.text), ('Jamie', 'Is this right?\n\nAda: Yes, checked twice.'));
  });

  testWidgets('a tap reaches a comment inside a circle', (tester) async {
    final stage = await Stage.open(tester);
    await stage.openDocument(stage.fixture('report'));
    await stage.tapText('Annotate');
    await stage.tapText('Comment');
    final at = onScreen(tester, 300, 300);
    await tester.tapAt(at);
    await stage.settle();
    await stage.type('Bring the ladder');
    await tester.tapAt(const Offset(200, 60)); // Beside the sheet.
    await stage.settle();
    // The circle is drawn afterwards, so it is on top, and its left edge is close to the comment.
    await stage.tapText('Shapes');
    await stage.tapTip('Oval');
    await swipe(stage, at - const Offset(8, 60), at + const Offset(140, 60));
    final [note, circle] = marksOf(tester);
    expect((note.type, circle.type), (MarkupType.note, MarkupType.ellipse));
    expect(viewerOf(tester).markup.markAt(at)?.id, note.id);
    expect(viewerOf(tester).markup.markAt(at + const Offset(140, 0))?.id, circle.id);
  });

  testWidgets('marks whole words, one with a tap', (tester) async {
    final stage = await Stage.open(tester);
    await stage.openDocument(stage.fixture('report'));
    final viewer = viewerOf(tester), text = await viewer.markup.loadText(1);
    Offset letter(int i) {
      final r = text.charRects[i], page = viewer.pdf.pages.first;
      return onScreen(tester, r.center.x, page.height - r.center.y);
    }

    String under(Markup m) {
      final hit = [
        for (var i = 0; i < text.charRects.length; i++)
          if (m.quads.any((q) => q.containsPoint(text.charRects[i].center))) text.fullText[i],
      ];
      return hit.join();
    }

    final start = text.fullText.indexOf('river was low');
    await stage.tapText('Annotate');
    await stage.tapText('Highlight');
    // From the middle of one word to the middle of another.
    await swipe(stage, letter(start + 2), letter(start + 11));
    expect(under(marksOf(tester).single).replaceAll(' ', ''), 'riverwaslow');

    await stage.tapText('Highlight');
    await stage.tapText('Underline');
    await tester.tapAt(letter(text.fullText.indexOf('autumn') + 3));
    await stage.settle();
    expect(under(marksOf(tester).last), 'autumn');
    // The button in use says what it does, and Highlight highlights again afterwards.
    expect(find.text('Underline'), findsWidgets);
    await stage.tapText('Comment');
    await stage.tapText('Highlight');
    expect(viewer.markup.tool, MarkTool.highlight);

    // Its comment shows on the page, and can be read by tapping either.
    await tester.tapAt(letter(start + 7));
    await stage.settle();
    await stage.tapText('Comment');
    await stage.type('Check the level');
    await stage.tapText('Done');
    await stage.shot('marking_comment');
    expect(find.text('Check the level'), findsOneWidget);
    await stage.tapText('Deselect');
    expect(viewer.markup.tool, MarkTool.highlight);
    await stage.tapText('Done');

    await stage.tapText('Contents');
    await stage.tapText('Annotations');
    await stage.settle();
    await stage.shot('marking_list');
    expect(find.textContaining('“river was low”'), findsOneWidget);
  });

  testWidgets('a level swipe over a scan marks a line', (tester) async {
    final stage = await Stage.open(tester);
    await stage.openDocument(stage.fixture('scan'));
    // Tapping the page with no tool in hand does nothing, now or on the way out.
    await stage.tapText('Annotate');
    await tester.tapAt(onScreen(tester, 100, 200));
    await stage.settle();
    await stage.tapText('Done');
    expect(viewerOf(tester).bare, isFalse);

    await stage.tapText('Annotate');
    await stage.tapText('Highlight');
    await swipe(stage, onScreen(tester, 100, 200), onScreen(tester, 300, 200));
    final box = marksOf(tester).single.quads.single;
    expect(box.height, closeTo(13, 1));
    await stage.shot('marking_scan');
  });

  testWidgets('strokes made in one go are one drawing, erased one by one', (tester) async {
    final stage = await Stage.open(tester);
    await stage.openDocument(stage.fixture('letter'));
    await stage.tapText('Annotate');
    await stage.tapText('Draw');
    Future<void> stroke(double x1, double y1, double x2, double y2) async {
      final from = onScreen(tester, x1, y1), to = onScreen(tester, x2, y2);
      final finger = await tester.startGesture(from);
      for (var t = 1; t <= 6; t++) {
        await finger.moveTo(Offset.lerp(from, to, t / 6)! + Offset(t.isOdd ? 2 : 0, t.isOdd ? 0 : 2));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await finger.up();
      await stage.settle(150);
    }

    // An H.
    await stroke(200, 500, 200, 580);
    await stroke(260, 500, 260, 580);
    await stroke(200, 540, 260, 540);
    await stage.settle();
    expect(marksOf(tester).single.strokes, hasLength(3));
    await stage.shot('marking_drawing');

    // The message about two fingers makes room for the options at once, or it would catch the next tap while it fades.
    expect(find.textContaining('two fingers'), findsOneWidget);
    // Slowly, so that the dock grows by little at a time, as on a fast screen.
    addTearDown(() => timeDilation = 1);
    timeDilation = 8;
    await tester.tap(find.text('Pen').last);
    await stage.settle(900);
    expect(find.textContaining('two fingers'), findsNothing);
    timeDilation = 1;
    await stage.settle();
    await stage.tapText('Eraser');
    await tester.tapAt(onScreen(tester, 232, 541));
    await stage.settle();
    final left = marksOf(tester).single.strokes;
    expect(left, hasLength(2));
    expect(left.every((s) => (s.first.x - s.last.x).abs() < 10), isTrue, reason: 'The crossbar should be gone');

    // One swipe is one step, whatever it takes away.
    await swipe(stage, onScreen(tester, 180, 520), onScreen(tester, 280, 520));
    expect(marksOf(tester), isEmpty);
    await stage.tapTip('Undo: erase');
    expect(marksOf(tester).single.strokes, hasLength(2));
    // Draw draws again, whatever was used last.
    await stage.tapText('Comment');
    await stage.tapText('Draw');
    expect(viewerOf(tester).markup.tool, MarkTool.pen);
  });

  testWidgets('text low on the page stays clear of the keyboard and the dock', (tester) async {
    final stage = await Stage.open(tester);
    await stage.openDocument(stage.fixture('letter'));
    await stage.tapText('Annotate');
    await stage.tapText('Text');
    await tester.tapAt(onScreen(tester, 200, 700));
    await stage.settle();
    tester.view.viewInsets = FakeViewPadding(bottom: 300 * tester.view.devicePixelRatio);
    await stage.settle();
    void isClear() =>
        expect(tester.getRect(find.byType(TextField)).bottom, lessThan(tester.getRect(find.byType(Dock)).top));
    await stage.type('Well done');
    isClear();
    await stage.tapText('Style');
    for (var i = 0; i < 6; i++) {
      await stage.tap(find.byTooltip('Larger text'));
    }
    expect(viewerOf(tester).isTyping, isTrue);
    expect(tester.testTextInput.isVisible, isTrue, reason: 'Changing the size should not put the keyboard away');
    isClear();
    await stage.shot('marking_text_low');
    await stage.type('Well done\nand thank you\nfor all of it');
    await stage.settle();
    isClear();
  });

  final windows = TargetPlatformVariant({TargetPlatform.windows});

  testWidgets('a row that is wider than its room follows the wheel and the mouse', variant: windows, (tester) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: SizedBox(
            width: 200,
            height: 48,
            child: FadingEdges(
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [for (var i = 0; i < 10; i++) SizedBox(width: 48, child: Text('$i'))],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    double at() => tester.state<ScrollableState>(find.byType(Scrollable)).position.pixels;
    final row = tester.getCenter(find.byType(ListView));
    final mouse = TestPointer(77, PointerDeviceKind.mouse)..hover(row);
    await tester.sendEventToBinding(mouse.scroll(const Offset(0, 120)));
    expect(at(), 120);
    await tester.sendEventToBinding(mouse.scroll(const Offset(0, 1000)));
    expect(at(), 280);
    await tester.dragFrom(row, const Offset(100, 0), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(at(), lessThan(200));
  });

  testWidgets('mouse and keys work with a tool in hand', variant: windows, (tester) async {
    final stage = await Stage.open(tester, size: desktop);
    await stage.openDocument(stage.fixture('report'));
    final viewer = viewerOf(tester);
    await stage.tapText('Annotate');
    await stage.tapText('Shapes');
    final from = onScreen(tester, 100, 300), to = onScreen(tester, 220, 380);
    await swipe(stage, from, to, kind: PointerDeviceKind.mouse);
    expect(marksOf(tester), hasLength(1));

    // The wheel.
    final before = viewer.pdf.visibleRect.top;
    final mouse = TestPointer(77, PointerDeviceKind.mouse)..hover(from);
    await tester.sendEventToBinding(mouse.scroll(const Offset(0, 120)));
    await stage.settle();
    expect(viewer.pdf.visibleRect.top, greaterThan(before + 50));
    await tester.sendEventToBinding(mouse.scroll(const Offset(0, -120)));
    await stage.settle();

    // Escape drops a shape that is being drawn, and nothing else.
    final hand = await tester.startGesture(onScreen(tester, 300, 300), kind: PointerDeviceKind.mouse);
    await hand.moveTo(onScreen(tester, 400, 380));
    await tester.pump();
    expect(viewer.markup.draft.value, isNotNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await hand.moveTo(onScreen(tester, 420, 390));
    await hand.up();
    await stage.settle();
    expect(viewer.markup.draft.value, isNull);
    expect(viewer.markup.tool, MarkTool.rectangle);
    expect(marksOf(tester), hasLength(1));

    // Arrows move the picked mark, as one step however often they are pressed.
    await tester.tapAt(onScreen(tester, 100, 340), kind: PointerDeviceKind.mouse);
    await stage.settle();
    final was = marksOf(tester).single.rect;
    for (var i = 0; i < 3; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    }
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await stage.settle();
    final now = marksOf(tester).single.rect;
    expect(now.left - was.left, closeTo(3, 0.1));
    expect(was.top - now.top, closeTo(10, 0.1));
    await stage.tapTip('Undo: move');
    expect(marksOf(tester).single.rect.left, closeTo(was.left, 0.1));

    // Delete never takes what can't be seen, and undo shows what it brought back.
    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await stage.settle();
    expect(viewer.moves.sees(1, was), isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await stage.settle();
    expect(viewer.moves.sees(1, was), isTrue);
    expect(marksOf(tester), hasLength(1));
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await stage.settle();
    expect(marksOf(tester), isEmpty);
    viewer.moves.goTo(5);
    await stage.settle();
    await stage.tapTip('Undo: delete box');
    expect(viewer.moves.sees(1, was), isTrue);

    // A right click offers what fits the mark, also with a tool in hand.
    await tester.tapAt(onScreen(tester, 100, 340), kind: PointerDeviceKind.mouse, buttons: kSecondaryButton);
    await stage.settle();
    expect(find.text('Add comment'), findsOneWidget);
    await stage.shot('marking_menu');
    await stage.tapText('Add comment');
    await stage.type('Too small');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await stage.settle();
    expect(marksOf(tester).single.text, 'Too small');
  });
}
