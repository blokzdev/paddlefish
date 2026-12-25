import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:paddlefish/engine/engine.dart';
import 'package:paddlefish/features/markup/tools.dart' show MarkTool;
import 'package:pdfrx/pdfrx.dart' show PdfDocument;

import 'dart:io';

import 'stage.dart';

void main() {
  LiveTestWidgetsFlutterBinding().framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  Future<void> drag(Stage stage, List<Offset> path) async {
    final finger = await stage.tester.startGesture(path.first);
    for (var i = 1; i < path.length; i++) {
      for (var t = 1; t <= 4; t++) {
        await finger.moveTo(Offset.lerp(path[i - 1], path[i], t / 4)!);
        await stage.tester.pump(const Duration(milliseconds: 16));
      }
    }
    await finger.up();
    await stage.settle(900);
  }

  Future<List<Markup>> saved(Stage stage, String path, {int page = 1}) async {
    final doc = await PdfDocument.openFile(path);
    final marks = await stage.services.engine.readMarkup(doc, page);
    await doc.dispose();
    return marks;
  }

  testWidgets('marks up a page, changes its mind, and saves', (tester) async {
    final stage = await Stage.open(tester);
    final path = stage.fixture('report', as: 'Riverside survey report');
    await stage.openDocument(path);
    await stage.tapText('Annotate');
    await stage.shot('markup');

    await stage.tapText('Highlight');
    await stage.shot('markup_highlight_options');
    await drag(stage, const [Offset(80, 168), Offset(220, 168), Offset(200, 178)]);
    await stage.tapText('Draw');
    await drag(stage, const [Offset(60, 480), Offset(90, 440), Offset(120, 490), Offset(150, 445), Offset(180, 480)]);
    await stage.tapText('Shapes');
    await stage.shot('markup_shape_options');
    await stage.tapText('Arrow');
    await drag(stage, const [Offset(300, 520), Offset(240, 420)]);
    await stage.tapText('Text');
    await tester.tapAt(const Offset(70, 530));
    await stage.settle();
    await stage.type('Check this against the 2024 survey before we publish');
    await stage.shot('markup_typing');
    await stage.tapText('Done');
    await stage.settle();
    await stage.tapText('Comment');
    await tester.tapAt(const Offset(330, 150));
    await stage.settle();
    await stage.type('Ask Maya about this');
    await stage.shot('markup_note');
    await stage.tapText('Done');
    await stage.settle();
    await stage.shot('markup_done');

    final session = stage.services.library.entries.first;
    expect(session.source.uri, path);
    await stage.tapText('Done');

    // Tap the arrow, drag it, then take the drag back.
    await tester.tapAt(const Offset(270, 470));
    await stage.settle();
    expect(find.text('Delete'), findsOneWidget);
    await stage.tapText('Style');
    await stage.shot('markup_picked');
    await stage.tapText('Style');
    await drag(stage, const [Offset(270, 470), Offset(300, 440)]);
    await stage.shot('markup_moved');
    await tester.tap(find.byTooltip('Undo: move'));
    await stage.settle();
    await stage.tapText('Deselect');

    await stage.tapText('Contents');
    await stage.tapText('Annotations');
    await stage.settle();
    await stage.shot('markup_list');
    expect(find.text('Ask Maya about this'), findsOneWidget);
    await tester.tapAt(const Offset(200, 40));
    await stage.settle();

    await stage.tapText('Save');
    await stage.settle(1200);
    expect(find.text('Save'), findsNothing);
    final marks = await saved(stage, path);
    expect(marks.map((m) => m.type).toSet(), {
      MarkupType.highlight,
      MarkupType.pen,
      MarkupType.arrow,
      MarkupType.text,
      MarkupType.note,
    });
    expect(marks, hasLength(5));
    expect(marks.first.quads, hasLength(2));
  });

  testWidgets('stamps, pictures, erasing, and leaving with unsaved work', (tester) async {
    final stage = await Stage.open(tester, theme: ThemeMode.dark);
    final path = stage.fixture('report', as: 'Contract');
    await stage.openDocument(path);
    await stage.tapText('Annotate');
    await stage.tapText('Insert');
    await stage.tapText('Stamp');
    await stage.shot('markup_stamps');
    await stage.tap(find.bySemanticsLabel('Approved'));
    await stage.settle();
    await stage.shot('markup_stamped');
    await stage.tapText('Deselect');

    final photo = File('${stage.root.path}/photo.jpg')
      ..writeAsBytesSync(
        img.encodeJpg(img.fill(img.Image(width: 400, height: 300), color: img.ColorRgb8(20, 120, 140))),
      );
    stage.files.nextPick = [photo.path];
    await stage.tapText('Insert');
    await stage.tapText('Picture');
    await stage.settle(1000);
    await stage.shot('markup_picture');
    await stage.tapText('Delete');
    await stage.tap(find.byTooltip('Undo: delete picture'));
    await stage.tap(find.byTooltip('Redo: delete picture'));

    await stage.tapText('Draw');
    await stage.tapText('Eraser');
    // Pictures are never brushed away. A tap picks them, and letting go of one goes back to the eraser.
    await drag(stage, const [Offset(120, 300), Offset(200, 330), Offset(280, 350)]);
    expect(find.byTooltip('Undo: delete picture'), findsOneWidget);
    await tester.tapAt(const Offset(197, 337));
    await stage.settle();
    expect(find.text('Duplicate'), findsOneWidget);
    await stage.tap(find.byTooltip('Undo: delete picture'));
    await stage.tapText('Deselect');
    expect(find.text('Eraser'), findsWidgets);

    await stage.tapText('Done');
    await stage.tapTip('Back');
    expect(find.text('Save changes?'), findsOneWidget);
    await stage.shot('leave_dark');
    await stage.tapText('Save');
    await stage.settle(1500);
    expect(find.text('Open PDF'), findsOneWidget);
    final marks = await saved(stage, path);
    expect(marks.map((m) => m.type), [MarkupType.stamp, MarkupType.image]);
    expect(marks.first.text, 'Approved');
  });

  testWidgets('a filled shape over words offers to redact them instead', (tester) async {
    final stage = await Stage.open(tester);
    await stage.openDocument(stage.fixture('report', as: 'Letter'));
    await stage.tapText('Annotate');
    await stage.tapText('Shapes');
    await stage.tapText('Adjust');
    await stage.tap(find.byType(Switch));
    await drag(stage, const [Offset(80, 160), Offset(160, 180), Offset(240, 200)]);
    expect(find.textContaining('covered, not removed'), findsOneWidget);
    await stage.shot('markup_cover');
    await stage.tapText('Redact');
    await stage.settle();
    // The shape has made way for a box that does remove what is below.
    expect(find.text('1 place marked'), findsOneWidget);
    await stage.shot('markup_cover_redact');
  });

  testWidgets('offers back work that was never saved', (tester) async {
    final stage = await Stage.open(
      tester,
      before: (folders) {
        File('test/fixtures/report.pdf').copySync('${folders.recovery}/lost.pdf');
        File('${folders.recovery}/lost.json')
            .writeAsStringSync('{"uri":"/gone/Field notes.pdf","name":"Field notes.pdf"}');
      },
    );
    await stage.shot('recovered');
    await stage.tapText('Continue');
    await stage.waitFor(find.text('Save'));
    expect(find.text('Field notes'), findsOneWidget);
    // Going to another app and back keeps a copy, which must not outlive a change of mind.
    for (final state in const [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await stage.settle(1500);
    expect(Directory(stage.services.folders.recovery).listSync(), isNotEmpty);
    await stage.tapTip('Back');
    await stage.tapText('Discard changes');
    expect(find.text('Continue'), findsNothing);
    expect(Directory(stage.services.folders.recovery).listSync(), isEmpty);
  });

  // Last in this file, because from the first touch of a pen on, fingers no longer draw.
  testWidgets('a pen writes with the hand resting on the page, and its other end rubs out', (tester) async {
    final stage = await Stage.open(tester, size: const Size(900, 1000));
    await stage.openDocument(stage.fixture('report'));
    await stage.tapText('Annotate');
    await stage.tapText('Draw');
    final model = viewerOf(tester).markup, pdf = viewerOf(tester).pdf;
    int lines() => model.session.marksOn(1).fold(0, (n, m) => n + m.strokes.length);
    Future<void> write(double y, {PointerDeviceKind kind = PointerDeviceKind.stylus}) async {
      final pen = await tester.startGesture(Offset(300, y), kind: kind);
      for (var i = 1; i <= 8; i++) {
        await pen.moveTo(Offset(300 + i * 25, y));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await pen.up();
      await stage.settle(900);
    }

    final place = pdf.visibleRect;
    // The palm comes first, stays, shifts a little, and lifts last.
    var palm = await tester.startGesture(const Offset(600, 800));
    await write(600);
    await palm.moveBy(const Offset(0, -40));
    await palm.up();
    expect(lines(), 1);
    // Or it comes down in the middle of a word.
    final pen = await tester.startGesture(const Offset(300, 660), kind: PointerDeviceKind.stylus);
    await pen.moveBy(const Offset(60, 0));
    palm = await tester.startGesture(const Offset(600, 850));
    await pen.moveBy(const Offset(60, 0));
    await palm.moveBy(const Offset(0, -30));
    await pen.moveBy(const Offset(60, 0));
    await pen.up();
    await palm.up();
    await stage.settle(900);
    expect(lines(), 2);
    expect(pdf.visibleRect, place);

    // The other end rubs out, with the pen still in hand.
    await write(660, kind: PointerDeviceKind.invertedStylus);
    expect(lines(), 1);
    expect(model.tool, MarkTool.pen);

    // A finger now moves the page, and still puts down what takes a tap.
    await tester.dragFrom(const Offset(450, 800), const Offset(0, -100));
    await stage.settle();
    expect(lines(), 1);
    expect(pdf.visibleRect.top, greaterThan(place.top));
  });
}
