import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paddlefish/engine/engine.dart' show Engine, MarkupType;
import 'package:paddlefish/features/markup/tools.dart';
import 'package:paddlefish/features/viewer/page_spot.dart';
import 'package:paddlefish/features/viewer/viewer_model.dart';
import 'package:pdfrx/pdfrx.dart' hide PdfPoint;

import '../engine/support.dart';
import 'stage.dart';

/// Using the words of a scan that nobody has read yet.
void main() {
  LiveTestWidgetsFlutterBinding().framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  Future<Stage> openScan(WidgetTester tester, {Size size = phone}) async {
    await startEngine();
    final real = await PdfDocument.openFile('test/fixtures/report.pdf'), scan = await scanOf(real, 2);
    final stage = await Stage.open(tester, size: size, reader: StageReader(real));
    await stage.openDocument(File(scan).copySync('${stage.root.path}/Old letter.pdf').path);
    return stage;
  }

  Future<void> read(Stage stage) async {
    final viewer = viewerOf(stage.tester);
    for (var i = 0; i < 200; i++) {
      await stage.settle(50);
      if (viewer.edit.partsOn(1)?.texts.isNotEmpty ?? false) break;
    }
    await stage.settle(400);
  }

  /// Where [word] is on the screen, whether or not the scan has been read.
  Future<Rect> seen(WidgetTester tester, String word) async {
    final real = await PdfDocument.openFile('test/fixtures/report.pdf');
    final text = await real.pages.first.loadStructuredText(), i = text.fullText.indexOf(word);
    final box = text.charRects.sublist(i, i + word.length).reduce((a, b) => a.merge(b));
    return PageSpot.of(viewerOf(tester).pdf, 1)!.box(box);
  }

  /// Where the words are on the screen.
  Offset placeOf(WidgetTester tester, String words) {
    final viewer = viewerOf(tester), block = viewer.edit.partsOn(1)!.texts.firstWhere((t) => t.text.contains(words));
    final at = block.scan!.words.firstWhere((w) => w.text.startsWith(words.split(' ').first));
    return PageSpot.of(viewer.pdf, 1)!.box(at.box).center;
  }

  testWidgets('a word in a scan can be changed right away', (tester) async {
    final stage = await openScan(tester);
    await stage.tapText('Edit');
    await stage.shot('scan_edit_reading');
    await read(stage);
    await stage.shot('scan_edit');
    // Reading isn't a change: nothing to undo, nothing to save.
    expect(find.text('Save'), findsNothing);
    expect(viewerOf(tester).session.canUndo, isFalse);

    final at = placeOf(tester, 'survey');
    await tester.tapAt(at);
    await stage.settle(900);
    await stage.shot('scan_edit_picked');
    await tester.tapAt(at);
    await stage.settle(900);
    final typing = viewerOf(tester).edit.typing!;
    await stage.shot('scan_edit_typing');
    await stage.type(typing.block!.text.replaceFirst('survey', 'research'));
    await stage.shot('scan_edit_typed');
    await stage.tapText('Done');
    await stage.settle(2500);
    await stage.shot('scan_edit_done');
    expect(find.text('Save'), findsOneWidget);
    expect(viewerOf(tester).session.undoLabel, 'Edit text');
    // Until the page is read again, what was there before stays.
    int found() => viewerOf(tester).edit.partsOn(1)!.texts.where((t) => t.text.contains('research')).length;
    for (var i = 0; i < 60 && found() == 0; i++) {
      await stage.settle(100);
    }
    expect(found(), 1);

    // One step back, and there is nothing to save any more.
    await stage.tapTip('Undo: edit text');
    await stage.settle(1500);
    expect(viewerOf(tester).session.isDirty, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('words that a scanner left beside where they are seen are put right in passing', (tester) async {
    await startEngine();
    final stage = await Stage.open(tester), path = '${stage.root.path}/From the scanner.pdf';
    final real = await PdfDocument.openFile('test/fixtures/letter.pdf'), scan = await scanOf(real, 1);
    const engine = Engine(testFonts);
    final picture = await engine.drawForReading(await PdfDocument.openFile(scan), 1);
    final reading = await readPerfectly(real, 1, picture), good = '${stage.root.path}/Good.pdf';
    await engine.addReadings(from: scan, readings: [reading], to: good);
    await engine.addReadings(from: scan, readings: [slipped(picture, reading)], to: path);
    await stage.openDocument(path);
    final viewer = viewerOf(tester);
    for (var i = 0; i < 30 && await engine.hasSlipped(viewer.session.document, 1); i++) {
      await stage.settle(100);
    }
    await stage.settle(1000);
    expect(viewer.session.isDirty, isFalse, reason: 'Nothing looks any different');

    // A held word is the one under the finger.
    final text = await (await PdfDocument.openFile(good)).pages.first.loadStructuredText();
    final at = text.fullText.indexOf('Lindqvist');
    final there = text.charRects.sublist(at, at + 9).reduce((a, b) => a.merge(b));
    await tester.longPressAt(PageSpot.of(viewer.pdf, 1)!.box(there).center);
    await stage.settle(600);
    await stage.shot('scan_settled_held');
    expect(viewer.selectedText, contains('Lindqvist'));
    await stage.tapText('Highlight');
    await stage.settle(600);
    await stage.shot('scan_settled_marked');

    // And what is searched for is marked where it is seen.
    final spots = await viewer.redact.findEvery('Lindqvist');
    expect(spots, isNotEmpty);
    expect(spots.first.boxes.first.left, closeTo(there.left, 4));
    expect(spots.first.boxes.first.right, closeTo(there.right, 4));
  });

  testWidgets('words in a scan can be highlighted', (tester) async {
    final stage = await openScan(tester);
    await stage.tapText('Mark up');
    await stage.tapText('Highlight');
    // Quicker than the page can be read.
    await tester.tapAt((await seen(tester, 'Chapter')).center);
    await stage.waitFor(find.byTooltip('Undo: highlight'));
    final (from, to) = ((await seen(tester, 'Contact')).center, (await seen(tester, 'Lindqvist')).center);
    await tester.dragFrom(from, to - from, kind: PointerDeviceKind.mouse);
    await stage.settle(900);
    await stage.shot('scan_highlighted');
    final marks = viewerOf(tester).session.marksOn(1);
    expect(marks, hasLength(2));
    expect(marks.every((m) => m.type == MarkupType.highlight && m.quads.length == 1), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('words in a scan are marked and redacted like any others', (tester) async {
    final stage = await openScan(tester);
    await stage.tapTip('More');
    await stage.tapText('Redact');
    // Quicker than the page can be read.
    final viewer = viewerOf(tester), box = await seen(tester, 'Maya');
    await tester.tapAt(box.center);
    await stage.waitFor(find.text('1 place marked'));
    await stage.shot('scan_redact_word');
    expect(viewer.redact.spots.single.words, 'Maya');
    final (from, to) = (box.centerLeft + const Offset(2, 0), box.centerRight + const Offset(22, 1));
    await tester.dragFrom(from, to - from, kind: PointerDeviceKind.mouse);
    await stage.settle();
    expect(viewer.redact.spots.single.words, 'Maya Lindqvist');
    await stage.tapText('Redact');
    await stage.waitFor(find.text('Redacted 1 place'));
    await stage.shot('scan_redact_report');
    expect(find.text('Checked'), findsOneWidget);
    expect(find.textContaining('Take a look'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a box over a picture is never called checked', (tester) async {
    await startEngine();
    final stage = await Stage.open(tester, reader: const BlindReader());
    await stage.openDocument(stage.fixture('scan', as: 'Old letter'));
    await stage.tapTip('More');
    await stage.tapText('Redact');
    await stage.settle(900);
    final viewer = viewerOf(tester), page = PageSpot.of(viewer.pdf, 1)!.rect;
    // A swipe along a line covers the whole height of it.
    await tester.dragFrom(page.center, const Offset(90, 1), kind: PointerDeviceKind.mouse);
    await stage.settle();
    expect(viewer.redact.spots.single.boxes.single.height, greaterThan(12));
    await stage.shot('scan_redact_blind');
    await stage.tapText('Redact');
    await stage.waitFor(find.text('Redacted 1 place'));
    await stage.shot('scan_redact_blind_report');
    expect(find.text('Checked'), findsNothing);
    expect(find.text('Take a look at page 1'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('holding words that were added to a scan picks those up', (tester) async {
    final stage = await openScan(tester);
    final viewer = viewerOf(tester), spot = PageSpot.of(viewer.pdf, 1)!;
    final box = PdfRect(200, 300, 340, 280);
    await viewer.markup.add(
      viewer.markup.newMark(MarkTool.text, spot).copyWith(rect: box, text: 'Looks good'),
      label: 'Text',
    );
    await stage.settle();
    await tester.longPressAt(spot.box(box).center);
    await stage.settle();
    await stage.shot('scan_added_text_held');
    expect(viewer.markup.selected?.text, 'Looks good');
    expect(find.text('Duplicate'), findsOneWidget);
    expect(find.textContaining('Reading the words'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('holding a word in a scan selects it', (tester) async {
    final stage = await openScan(tester);
    final viewer = viewerOf(tester), box = await seen(tester, 'Maya');
    await tester.longPressAt(box.center);
    await stage.waitFor(find.text('Copy'));
    await stage.settle(600);
    await stage.shot('scan_word_held');
    expect(viewer.selectedText.trim(), 'Maya');
    expect(viewer.session.isDirty, isFalse);
    // And from there into the page.
    await stage.tapText('Edit');
    await stage.waitFor(find.byType(EditableText));
    final field = tester.widget<EditableText>(find.byType(EditableText)).controller;
    expect(field.selection.textInside(field.text), 'Maya');
    await stage.shot('scan_word_typed_over');
    await stage.tapText('Cancel');
    expect(viewer.mode, ViewerMode.read);
    expect(tester.takeException(), isNull);
  });
}
