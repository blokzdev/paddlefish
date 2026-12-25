import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx_engine/pdfrx_engine.dart';

import 'stage.dart';

void main() {
  LiveTestWidgetsFlutterBinding().framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  Future<String> textOf(String path, [int page = 1]) async {
    final doc = await PdfDocument.openFile(path);
    final text = (await doc.pages[page - 1].loadStructuredText()).fullText;
    await doc.dispose();
    return text;
  }

  testWidgets('finds personal details, redacts them and proves it', (tester) async {
    final stage = await Stage.open(tester);
    final original = stage.fixture('report', as: 'River report');
    await stage.openDocument(original);
    await stage.tapTip('More');
    await stage.tapText('Redact');
    await stage.shot('redact_start');

    await stage.tapText('Find');
    await stage.waitFor(find.textContaining('Email addresses'));
    await stage.shot('redact_find');
    // A date of birth is private, unlike other dates.
    expect(find.textContaining('Dates of birth (1)'), findsOneWidget);
    expect(find.text('Mark 5 places'), findsOneWidget);
    // Looking for a name is about that name only, and the sheet stays for the next one.
    await stage.tap(find.byType(TextField));
    await stage.type('maya lindqvist');
    await stage.settle();
    expect(find.text('1 found'), findsOneWidget);
    await stage.shot('redact_find_name');
    await stage.tapText('Mark 1 place');
    expect(find.textContaining('Marked "maya lindqvist"'), findsOneWidget);
    // One detail stays: the group opens to choose.
    await stage.tapText('Phone numbers (1)');
    await stage.shot('redact_find_open');
    await stage.tap(find.byType(Checkbox).at(2));
    await stage.tapText('Mark 4 places');
    expect(find.text('5 places marked'), findsOneWidget);
    await stage.shot('redact_marked');
    // What was left out isn't offered again as if it were forgotten.
    await stage.tapText('Find');
    await stage.waitFor(find.textContaining('Email addresses'));
    await stage.shot('redact_find_again');
    await stage.tapText('Done');

    // Saving now would send the text along, so the app speaks up.
    stage.files.nextSave = '${stage.root.path}/not yet.pdf';
    await stage.tapTip('More');
    await stage.tapText('Save a copy');
    expect(find.text('5 marked places are not redacted'), findsOneWidget);
    await stage.shot('redact_warning');
    await tester.tapAt(const Offset(200, 100));
    await stage.settle();
    expect(File(stage.files.nextSave!).existsSync(), isFalse);

    // Take one off again from the list, where it stays in place, and undo that.
    await stage.tapText('5 places marked');
    await stage.shot('redact_list');
    await stage.tap(find.byType(Checkbox).at(2));
    expect(find.byType(Checkbox), findsNWidgets(5));
    await tester.tapAt(const Offset(200, 60));
    await stage.settle();
    expect(find.text('4 places marked'), findsOneWidget);
    await stage.tapTip('Undo: marking');
    expect(find.text('5 places marked'), findsOneWidget);
    await stage.tapTip('Redo: marking');

    // Draw an area over the photo, then make it wider.
    await stage.tapText('Area');
    await tester.dragFrom(const Offset(60, 430), const Offset(120, 60), kind: PointerDeviceKind.mouse);
    await stage.settle();
    expect(find.text('5 places marked'), findsOneWidget);
    await tester.tapAt(const Offset(120, 460));
    await stage.settle();
    await stage.shot('redact_picked');
    final before = viewerOf(tester).redact.picked!.boxes.single;
    await tester.dragFrom(const Offset(184, 494), const Offset(40, 0), kind: PointerDeviceKind.mouse);
    await stage.settle();
    final after = viewerOf(tester).redact.picked!.boxes.single;
    expect(after.width, greaterThan(before.width + 20));
    expect(after.left, closeTo(before.left, 0.5));
    await stage.tapText('Deselect');

    await stage.tapText('Redact');
    await stage.waitFor(find.text('Redacted 5 places'));
    await stage.shot('redact_report');
    await stage.tapText('Close');

    // One undo brings back both the text and the boxes.
    await stage.tapTip('Undo: redact');
    await stage.settle(1500);
    expect(viewerOf(tester).redact.spots, hasLength(5));
    // While reading, search has the place of redo, which waits in the menu.
    await stage.tapTip('More');
    await stage.tapText('Redo');
    await stage.settle(1500);
    expect(viewerOf(tester).redact.spots, isEmpty);

    // The big button doesn't quietly replace the only file that still has everything.
    stage.files.nextSave = '${stage.root.path}/safe.pdf';
    await stage.tapText('Save');
    await stage.shot('redact_keep');
    await stage.tapText('Save a redacted copy');
    await stage.settle();
    await stage.shot('redact_done');
    expect(stage.files.suggested, endsWith(' (redacted).pdf'));
    final text = await textOf(stage.files.nextSave!);
    for (final gone in ['Maya', 'example.com', '4111', '1986']) {
      expect(text, isNot(contains(gone)));
    }
    expect(text, allOf(contains('555-0132'), contains('Employee SSN 536-90-4399, card')));
    expect(await textOf(original), contains('Maya Lindqvist'));

    // Nothing can put the secrets into the redacted file again.
    expect(find.byTooltip('Undo: redact'), findsNothing);
    expect(viewerOf(tester).session.canUndo, isFalse);
  });

  testWidgets('marks by hand on a wide screen and points out leftovers', (tester) async {
    final stage = await Stage.open(tester, size: desktop, theme: ThemeMode.dark);
    await stage.openDocument(stage.fixture('secrets', as: 'File'));
    await stage.tapText('Redact');
    await stage.shot('redact_desktop');
    // Swipe over the first line.
    final page = tester.getRect(find.byType(Scaffold).last);
    final left = page.center.dx - 306 * 1.6 + 72 * 1.6;
    await tester.dragFrom(Offset(left + 80, 56 + 8 + 88 * 1.6), const Offset(110, 0), kind: PointerDeviceKind.mouse);
    await stage.settle();
    await stage.shot('redact_swiped');
    expect(find.text('1 place marked'), findsOneWidget);
    // A swipe down the empty margin was meant to scroll.
    await tester.dragFrom(Offset(left - 60, 200), const Offset(3, 260), kind: PointerDeviceKind.mouse);
    await stage.settle();
    expect(find.text('1 place marked'), findsOneWidget);
    // A click marks a word, and a second one on the box picks it.
    await tester.tapAt(Offset(left + 20, 56 + 8 + 88 * 1.6), kind: PointerDeviceKind.mouse);
    await stage.settle();
    expect(find.text('2 places marked'), findsOneWidget);
    await tester.tapAt(Offset(left + 20, 56 + 8 + 88 * 1.6), kind: PointerDeviceKind.mouse);
    await stage.settle();
    expect(find.text('Mark all'), findsWidgets);
    await stage.shot('redact_word');
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await stage.settle();
    expect(find.text('1 place marked'), findsOneWidget);
    await stage.tapText('Redact');
    await stage.waitFor(find.text('Redacted 1 place'));
    await stage.shot('redact_leftovers');
    await stage.tapText('Mark these');
    await stage.settle();
    await stage.shot('redact_again');
    expect(find.textContaining('marked'), findsWidgets);
    // Being done with marking isn't being done, and leaving asks first.
    await stage.tapText('Done');
    expect(find.textContaining('marked but not redacted'), findsOneWidget);
    await stage.shot('redact_not_done');
    await stage.tapTip('Back');
    expect(find.text('Close without redacting?'), findsOneWidget);
  });
}
