import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:paddlefish/engine/engine.dart';
import 'package:paddlefish/features/fill/signatures.dart';
import 'package:pdfrx/pdfrx.dart' show PdfDocument;

import 'stage.dart';

void main() {
  LiveTestWidgetsFlutterBinding().framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  // The page's own words have labels too, so ask for the field's.
  Finder field(String label) =>
      find.byWidgetPredicate((w) => w is Semantics && w.properties.label == label && w.properties.onTap != null);

  Future<(List<PdfField>, List<Markup>)> saved(Stage stage, String path) async {
    final doc = await PdfDocument.openFile(path);
    final found = (await stage.services.engine.readFields(doc), await stage.services.engine.readMarkup(doc, 1));
    await doc.dispose();
    return found;
  }

  testWidgets('fills a form, signs it and saves', (tester) async {
    final stage = await Stage.open(tester);
    final path = stage.fixture('form', as: 'Volunteer form');
    await stage.openDocument(path);
    await stage.shot('fill_closed');

    await stage.tapText('Fill & sign');
    await stage.shot('fill');
    await stage.tapText('Fields');
    await stage.type('Zoë Marchetti');
    await stage.shot('fill_typing');
    expect(find.text('Full name'), findsOneWidget);
    await stage.tapTip('Next field');
    await stage.type('zoe@example.com');

    // Undo counts what's being typed as done.
    await stage.tap(find.byIcon(Icons.undo_rounded));
    expect(find.text('zoe@example.com'), findsNothing);
    await stage.tapTip('Redo: fill email');
    await stage.tapText('Done');

    // Tick boxes and lists answer to a plain tap.
    await stage.tap(field('Newsletter, required'));
    await stage.tap(field('Region'));
    await stage.shot('fill_choices');
    await stage.tapText('East');

    await stage.tapText('Sign');
    await stage.shot('sign_empty');
    final pad = tester.getRect(find.bySemanticsLabel('Signature pad'));
    final finger = await tester.startGesture(pad.topLeft + const Offset(50, 110));
    for (final (x, y) in [(70, 50), (90, 120), (110, 70), (130, 120), (150, 90), (175, 115), (200, 85), (250, 100)]) {
      await finger.moveTo(pad.topLeft + Offset(x.toDouble(), y.toDouble()));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await finger.up();
    await stage.settle(200);
    await stage.shot('sign_drawn');
    await stage.tapText('Use signature');
    await stage.shot('sign_where');
    expect(find.text('Tap where your signature goes'), findsOneWidget);
    await tester.tapAt(const Offset(200, 480));
    await stage.settle();
    await stage.shot('signed');
    await stage.tapText('Done');

    await stage.tapText('Check');
    await tester.tapAt(const Offset(200, 560));
    await stage.settle();
    await stage.tapText('Date');
    await tester.tapAt(const Offset(80, 600));
    await stage.settle();
    // One date is all anyone needs, so it is picked to be moved and the tool is down again.
    await stage.tapText('Done');
    await stage.shot('fill_done');

    await stage.tapText('Save');
    await stage.settle(1200);
    final (fields, marks) = await saved(stage, path);
    expect(fields.firstWhere((f) => f.name == 'name').value, 'Zoë Marchetti');
    expect(fields.firstWhere((f) => f.name == 'email').value, 'zoe@example.com');
    expect(fields.firstWhere((f) => f.name == 'news').checked, isTrue);
    expect(fields.firstWhere((f) => f.name == 'region').value, 'East');
    expect(marks.map((m) => m.type).toSet(), {MarkupType.signature, MarkupType.pen, MarkupType.text});

    // The signature is waiting next time.
    await stage.tapText('Sign');
    await stage.shot('sign_saved');
    await stage.tapText('New signature or initials');
    await stage.tapText('Type');
    await stage.type('Zoë M');
    await stage.shot('sign_typed');
    await stage.tapText('Use signature');
    await tester.tapAt(const Offset(200, 380));
    await stage.settle();
    expect(SignatureShelf(stage.services.folders).all, hasLength(2));
    await stage.shot('signed_typed');
    await stage.tapText('Done');

    await stage.tapTip('More');
    await stage.tapText('Tools');
    await stage.tapText('Make final');
    await stage.settle(1200);
    expect(find.text('Fields'), findsNothing);
    await stage.shot('flattened');
    await stage.tapTip('Undo: make final');
    await stage.settle(1200);
    expect(find.text('Fields'), findsOneWidget);
  });

  test('lifts a signature off a photo of paper', () async {
    // Paper lit from one side, with a pen line across it.
    final photo = img.Image(width: 600, height: 400);
    for (final px in photo) {
      final light = 130 + px.x ~/ 6;
      px.setRgb(light, light - 6, light - 14);
    }
    img.drawLine(photo, x1: 150, y1: 220, x2: 420, y2: 180, color: img.ColorRgb8(30, 35, 70), thickness: 7);
    final ink = await liftInk(img.encodeJpg(photo));
    expect(ink!.size.width, closeTo(284, 12));
    final cut = img.decodePng(ink.png)!;
    expect(cut.getPixel(0, 0).a, 0, reason: 'paper should be see-through');
    expect(cut.getPixel(cut.width ~/ 2, cut.height ~/ 2).a, greaterThan(200), reason: 'ink should stay');
    if (Platform.environment.containsKey('SHOTS')) File('build/shots/ink.png').writeAsBytesSync(ink.png);

    expect(
      await liftInk(img.encodeJpg(img.fill(img.Image(width: 300, height: 200), color: img.ColorRgb8(240, 240, 235)))),
      isNull,
    );
  });
}
