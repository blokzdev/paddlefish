import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:paddlefish/engine/engine.dart';
import 'package:paddlefish/features/fill/signatures.dart';
import 'package:paddlefish/features/viewer/pick_frame.dart';
import 'package:paddlefish/features/viewer/viewer_model.dart';
import 'package:pdfrx/pdfrx.dart' show PdfDocument;

import 'stage.dart';

void main() {
  const windows = TargetPlatformVariant({TargetPlatform.windows});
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
    await stage.tapText('Next field');
    await stage.type('Zoë Marchetti');
    await stage.shot('fill_typing');
    expect(find.text('Full name'), findsOneWidget);
    await stage.tapTip('Next field');
    await stage.type('zoe@example.com');

    // Undo counts what's being typed as done.
    await stage.tap(find.byIcon(Icons.undo_rounded));
    expect(find.text('zoe@example.com'), findsNothing);
    await stage.tapTip('Redo: fill Email');
    await stage.tapText('Done');

    // Tick boxes and lists answer to a plain tap.
    await stage.tap(field('Newsletter, required'));
    await stage.tap(field('Region'));
    await stage.shot('fill_choices');
    await stage.tapText('East');
    // The way through the form stays at hand after a choice.
    expect(Stage.tip('Next field'), findsOneWidget);
    await stage.tapText('Done');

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
    expect(find.text('Tap to place the signature'), findsOneWidget);
    await tester.tapAt(const Offset(200, 480));
    await stage.settle();
    await stage.shot('signed');
    await stage.tapText('Deselect');

    await stage.tapText('Check');
    await tester.tapAt(const Offset(200, 560));
    await stage.settle();
    await stage.tapText('Date');
    await tester.tapAt(const Offset(80, 600));
    await stage.settle();
    // One date is all anyone needs, so it is picked to be moved and the tool is down again.
    await stage.tapText('Deselect');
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
    await stage.tapText('Deselect');

    await stage.tapTip('More');
    await stage.tapText('Tools');
    await stage.tapText('Flatten');
    await stage.settle(1200);
    expect(find.text('Next field'), findsNothing);
    await stage.shot('flattened');
    await stage.tapTip('Undo: flatten');
    await stage.settle(1200);
    expect(find.text('Next field'), findsOneWidget);
  });

  testWidgets('goes through a form with the keyboard alone', variant: windows, (tester) async {
    final stage = await Stage.open(tester, size: desktop);
    final path = stage.fixture('claim', as: 'Claim');
    Future<void> key(LogicalKeyboardKey key, {LogicalKeyboardKey? holding}) async {
      if (holding != null) await tester.sendKeyDownEvent(holding);
      await tester.sendKeyEvent(key);
      if (holding != null) await tester.sendKeyUpEvent(holding);
      await stage.settle(500);
    }

    Future<void> tab() => key(LogicalKeyboardKey.tab);
    await stage.openDocument(path);
    await stage.tap(field('Claimant, required').first);
    await stage.type('Martin Osei');
    await tab();
    expect(find.text('Travel date'), findsOneWidget);
    // It says how the date is wanted until something is typed.
    expect(find.text('e.g. Jan 31, 2026'), findsOneWidget);
    await stage.type('Mar 4, 2026');
    await tab();
    expect(find.text('Return date (dd/mm/yyyy)'), findsOneWidget);
    await stage.shot('fill_desktop');
    await tab();
    await stage.type('AB12345678');
    await stage.settle();
    expect(find.text('AB1234'), findsOneWidget, reason: 'the form takes six');
    expect(find.text('6 of 6 characters'), findsOneWidget);
    await tab();
    await tab();
    await stage.type('120.50');
    await tab();
    await stage.type('300');
    await key(LogicalKeyboardKey.tab, holding: LogicalKeyboardKey.shiftLeft);
    expect(find.text('Train'), findsOneWidget);
    await tab();
    await tab();
    await tab();
    expect(find.text('Paid in advance'), findsOneWidget);
    await tab();
    // Buttons of one question are one stop. Space chooses, arrows change the choice.
    await key(LogicalKeyboardKey.space);
    expect(find.text('2 / 2'), findsNothing, reason: 'it must not turn the page as well');
    await stage.shot('fill_radio');
    await key(LogicalKeyboardKey.arrowRight);
    await tab();
    expect(Stage.tip('Sign'), findsOneWidget);
    await stage.shot('fill_sign_field');
    await key(LogicalKeyboardKey.space);
    await stage.tapText('Type');
    await stage.type('M. Osei');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await stage.settle();
    await stage.shot('fill_signed_field');
    await key(LogicalKeyboardKey.keyS, holding: LogicalKeyboardKey.controlLeft);
    await stage.settle(1000);
    // The first time, it says that the original is gone, and offers to keep it.
    expect(find.text('Saved'), findsOneWidget);
    await stage.shot('saved_over');
    stage.files.nextSave = '${stage.root.path}/before.pdf';
    await stage.tapText('Keep original');
    expect(stage.files.suggested, endsWith(' (original).pdf'));
    expect((await saved(stage, stage.files.nextSave!)).$1.where((f) => f.name == 'who').first.value, isEmpty);

    final (fields, marks) = await saved(stage, path);
    final who = fields.where((f) => f.name == 'who');
    expect(who.map((f) => (f.page, f.value)), [(1, 'Martin Osei'), (1, 'Martin Osei'), (2, 'Martin Osei')]);
    String value(String name) => fields.firstWhere((f) => f.name == name).value;
    expect(
      [value('out'), value('staff'), value('subtotal'), value('total')],
      ['Mar 4, 2026', 'AB1234', '420.50', '420.50'],
    );
    expect(fields.where((f) => f.name == 'paid').map((f) => f.checked), [false, true]);
    final signed = fields.firstWhere((f) => f.name == 'signed');
    expect(marks.single.type, MarkupType.signature);
    expect(marks.single.rect.overlaps(signed.rect), isTrue);
    expect(marks.single.rect.bottom, closeTo(signed.rect.bottom, 4), reason: 'it stands on the line');
  });

  testWidgets('a signature can be placed and moved without a mouse', variant: windows, (tester) async {
    final stage = await Stage.open(tester, size: desktop);
    await stage.openDocument(stage.fixture('letter', as: 'Letter'));
    await stage.tapText('Fill & sign');
    // The button keeps the keys when it is pressed by one.
    Focus.of(tester.element(find.text('Sign'))).requestFocus();
    await stage.settle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await stage.settle(500);
    await stage.tapText('Type');
    await stage.type('M. Osei');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await stage.settle(500);
    expect(find.text('Click or press Enter to place the signature'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await stage.settle(500);
    final marks = viewerOf(tester).markup, placed = marks.selected!.rect;
    expect(marks.selected!.type, MarkupType.signature);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await stage.settle();
    expect(marks.selected!.rect.left, greaterThan(placed.left));
  });

  testWidgets('what another window saved is not replaced without asking', (tester) async {
    final stage = await Stage.open(tester);
    final path = stage.fixture('claim', as: 'Claim');
    await stage.openDocument(path);
    await stage.tap(field('Hotel'));
    await stage.type('80');
    await stage.tapText('Done');
    final theirs = File(stage.fixture('report', as: 'Other')).readAsBytesSync();
    File(path).writeAsBytesSync(theirs);
    await stage.tapText('Save');
    await stage.waitFor(find.text('This file was changed elsewhere'));
    await stage.shot('changed_elsewhere');
    stage.files.nextSave = '${stage.root.path}/mine.pdf';
    await stage.tapText('Save a copy');
    await stage.waitFor(find.textContaining('"mine.pdf" is now open'));
    expect(File(path).readAsBytesSync(), theirs);

    // Nobody else touched that one, however often it is saved.
    for (final amount in ['81', '82']) {
      await stage.tap(field('Hotel'));
      await stage.type(amount);
      await stage.tapText('Done');
      await stage.tapText('Save');
      await stage.waitFor(find.textContaining('Saved'));
    }
    expect((await saved(stage, stage.files.nextSave!)).$1.map((f) => f.value), contains('82'));
  });

  testWidgets('a digital signature is not broken without a word', (tester) async {
    final stage = await Stage.open(tester);
    final path = '${stage.root.path}/Contract.pdf';
    void write({required bool signed}) => File(path).writeAsStringSync('''
%PDF-1.7
1 0 obj<</Type/Catalog/Pages 2 0 R/AcroForm<</Fields[4 0 R]/SigFlags 3>>>>endobj
2 0 obj<</Type/Pages/Kids[3 0 R]/Count 1>>endobj
3 0 obj<</Type/Page/Parent 2 0 R/MediaBox[0 0 612 792]/Annots[4 0 R]>>endobj
4 0 obj<</Type/Annot/Subtype/Widget/FT/Sig/T(Signature)/Rect[0 0 0 0]/P 3 0 R${signed ? '/V 5 0 R' : ''}>>endobj
5 0 obj<</Type/Sig/Filter/Adobe.PPKLite/SubFilter/adbe.pkcs7.detached/ByteRange[0 10 20 30]/Contents<00>>>endobj
trailer<</Root 1 0 R>>
%%EOF
''');
    const mark = Markup(id: 'm', type: MarkupType.rectangle, page: 1, rect: PdfRect(100, 700, 200, 600));

    write(signed: true);
    final before = File(path).readAsBytesSync();
    await stage.openDocument(path);
    await viewerOf(tester).markup.add(mark);
    await stage.waitFor(find.text('Save'));
    await stage.tapText('Save');
    await stage.waitFor(find.text('This document has a digital signature'));
    await stage.shot('digital_signature');
    stage.files.nextSave = '${stage.root.path}/changed.pdf';
    await stage.tapText('Save a copy');
    await stage.waitFor(find.textContaining('"changed.pdf" is now open'));
    expect(File(path).readAsBytesSync(), before);
    await stage.tapTip('Back');

    // A field that is still waiting for one is nothing to ask about.
    write(signed: false);
    await stage.openDocument(path);
    await viewerOf(tester).markup.add(mark);
    await stage.waitFor(find.text('Save'));
    await stage.tapText('Save');
    await stage.waitFor(find.text('Saved'));
  });

  testWidgets('the original can still be kept after closing the document', (tester) async {
    final stage = await Stage.open(tester);
    final path = stage.fixture('claim', as: 'Claim');
    await stage.openDocument(path);
    await stage.tap(field('Hotel'));
    await stage.type('80');
    await stage.tapText('Done');
    // Fields left empty would be the more important thing to say.
    final viewer = tester.widget<ViewerScope>(find.byType(ViewerScope).first).notifier!;
    for (final f in viewer.form.missing.toList()) {
      final isText = f.type == FieldType.text;
      await viewer.session.fill(f, isText ? const FieldChange.text('Rosa') : const FieldChange.checked(true));
    }
    await stage.settle(400);
    await stage.tapText('Save');
    await stage.waitFor(find.text('Saved'));
    await stage.tapTip('Back');
    await stage.settle(1200);
    expect(find.text('Open PDF'), findsOneWidget);
    await stage.shot('keep_both_home');
    stage.files.nextSave = '${stage.root.path}/before.pdf';
    await stage.tapText('Keep original');
    await stage.waitFor(find.text('Original kept as "before.pdf"'));
    expect((await saved(stage, stage.files.nextSave!)).$1.where((f) => !f.isEmpty && f.isFillable), isEmpty);

    // Offers that need the document go with it.
    await stage.openDocument(path);
    await stage.tapTip('More');
    await stage.tapText('Tools');
    await stage.tapText('Page numbers');
    await stage.tapText('Add');
    await stage.waitFor(find.text('Page numbers added'));
    expect(find.text('Undo'), findsOneWidget);
    await stage.tapTip('Back');
    await stage.tapText('Discard changes');
    await stage.settle(1200);
    expect(find.text('Open PDF'), findsOneWidget);
    expect(find.text('Undo'), findsNothing);
  });

  testWidgets('says what a form still needs', (tester) async {
    final stage = await Stage.open(tester);
    final path = stage.fixture('claim', as: 'Claim');
    await stage.openDocument(path);
    // A tap on a field is all it takes to start, and Done goes back to reading.
    await stage.tap(field('Hotel'));
    await stage.type('80');
    await stage.shot('fill_phone_field');
    expect(find.text('Save'), findsOneWidget, reason: 'What is half typed counts');
    // It says what can't be right, but lets it stand.
    await stage.type('about eighty');
    await stage.shot('fill_doubt');
    expect(find.text('Enter a number'), findsOneWidget);
    await stage.type('80');
    // An answer that can't be right is counted once nothing is empty any more, and saving says so too.
    final form = viewerOf(tester).form, hotel = form.stops.firstWhere((f) => f.label == 'Hotel');
    await stage.type('about eighty');
    form.go(form.stops.firstWhere((f) => f.name != hotel.name));
    await stage.settle();
    expect([for (final f in form.doubtful) f.label], ['Hotel']);
    form.go(hotel);
    await stage.settle();
    await stage.type('80');
    // What is left leads to the next of them.
    await stage.tapText('2 required left');
    await stage.shot('fill_next_required');
    expect(find.text('Hotel'), findsNothing);
    await stage.tapText('2 required left');
    expect(find.text('Claimant'), findsOneWidget);
    await stage.tapText('Done');
    expect(find.text('Fill & sign'), findsOneWidget);

    await stage.tapText('Save');
    await stage.settle(1000);
    expect(find.text('Saved. 2 required fields are empty.'), findsOneWidget);
    await stage.shot('fill_missing');
    // The file that was opened can still be had back.
    expect(find.text('Keep original'), findsOneWidget);
    await stage.tap(field('Claimant, required').first);
    await stage.type('Rosa');
    await stage.tapText('Done');

    // The date tool fills in the field it is tapped on, the way that field wants it.
    await stage.tapText('Fill & sign');
    await stage.tapText('Date');
    await stage.shot('fill_date_hint');
    await stage.tap(field('Travel date'));
    await stage.tapTip('More');
    await stage.tapText('Tools');
    await stage.shot('fill_tools');
    await stage.tapText('Clear form');
    await stage.settle(1000);
    expect(
      (await stage.services.engine.readFields(await PdfDocument.openFile(path))).any((f) => f.value == '80'),
      isTrue,
    );
    await stage.tapText('Undo');
    await stage.settle(1000);
    await stage.tapText('Save');
    await stage.settle(1000);
    final (fields, marks) = await saved(stage, path);
    expect(marks, isEmpty);
    expect(fields.firstWhere((f) => f.name == 'who').value, 'Rosa');
    expect(fields.firstWhere((f) => f.name == 'out').value, matches(RegExp(r'^[A-Z][a-z]{2} \d{1,2}, \d{4}$')));

    // A copy to send can be made final, while this one stays as it is.
    await stage.tapTip('More');
    await stage.tapText('Share');
    await stage.shot('share_final');
    await stage.tapText('Flattened copy');
    await stage.settle(1500);
    final sent = await PdfDocument.openFile(stage.files.shared.single);
    expect(await stage.services.engine.readFields(sent), isEmpty);
    expect((await sent.pages.first.loadText())!.fullText, contains('Rosa'));
    await sent.dispose();
    expect(field('Hotel'), findsOneWidget);
  });

  testWidgets('a signature keeps its shape however small it gets', (tester) async {
    final stage = await Stage.open(tester);
    final path = stage.fixture('report', as: 'Report');
    await stage.openDocument(path);
    await stage.tapText('Fill & sign');
    await stage.tapText('Sign');
    await stage.tapText('Type');
    await stage.type('Zoë Marchetti');
    await stage.tapText('Use signature');
    await tester.tapAt(const Offset(200, 480));
    await stage.settle();
    Future<PdfRect> size() async {
      await stage.tapText('Save');
      await stage.settle(1000);
      return (await saved(stage, path)).$2.single.rect;
    }

    final before = await size();
    // One long drag, during which it gets too small for a handle on every corner.
    final corner = find.byWidgetPredicate((w) => w is PickHandle && w.label == 'Resize').last;
    final finger = await tester.startGesture(tester.getCenter(corner));
    for (var i = 0; i < 40; i++) {
      await finger.moveBy(const Offset(-5, -2));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await stage.shot('sign_shrinking');
    await finger.up();
    await stage.settle();
    final after = await size();
    expect(after.width, lessThan(before.width / 2));
    expect(after.width / after.height, closeTo(before.width / before.height, 0.5));
    expect((after.left - before.left).abs(), lessThan(1), reason: 'the other corner stays put');
    expect((after.top - before.top).abs(), lessThan(1));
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

    // One that has no paper to begin with.
    final loose = img.Image(width: 400, height: 200, numChannels: 4);
    img.drawLine(loose, x1: 50, y1: 150, x2: 350, y2: 50, color: img.ColorRgba8(20, 20, 60, 255), thickness: 6);
    expect((await liftInk(img.encodePng(loose)))!.size.width, closeTo(312, 12));

    expect(
      await liftInk(img.encodeJpg(img.fill(img.Image(width: 300, height: 200), color: img.ColorRgb8(240, 240, 235)))),
      isNull,
    );
  });
}
