import 'dart:io';

import 'package:flutter/gestures.dart';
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
    await stage.tap(find.byType(TextField));
    await stage.type('maya lindqvist');
    await stage.settle();
    expect(find.text('1 found'), findsOneWidget);
    await stage.shot('redact_find');
    // A date of birth is private, unlike other dates.
    expect(find.textContaining('Dates of birth (1)'), findsOneWidget);
    await stage.tap(find.textContaining('Mark ').last);
    expect(find.text('Redact 6'), findsOneWidget);
    await stage.shot('redact_marked');

    // Saving now would send the text along, so the app speaks up.
    stage.files.nextSave = '${stage.root.path}/not yet.pdf';
    await stage.tapTip('More');
    await stage.tapText('Save a copy');
    expect(find.text('6 boxes are not redacted yet'), findsOneWidget);
    await stage.shot('redact_warning');
    await tester.tapAt(const Offset(200, 100));
    await stage.settle();
    expect(File(stage.files.nextSave!).existsSync(), isFalse);

    // Take one off again from the list, and draw an area over the photo.
    await stage.tapText('Marked');
    await stage.shot('redact_list');
    await stage.tap(find.byTooltip('Take off').at(3));
    await tester.tapAt(const Offset(200, 60));
    await stage.settle();
    expect(find.text('Redact 5'), findsOneWidget);
    await stage.tapText('Area');
    await tester.dragFrom(const Offset(60, 480), const Offset(120, 40), kind: PointerDeviceKind.mouse);
    await stage.settle();
    expect(find.text('Redact 6'), findsOneWidget);

    await stage.tapText('Redact 6');
    await stage.waitFor(find.text('Redacted 6 places'));
    await stage.shot('redact_report');
    stage.files.nextSave = '${stage.root.path}/safe.pdf';
    await stage.tapText('Save a copy');
    await stage.settle();
    await stage.shot('redact_done');
    expect(stage.files.suggested, endsWith(' (redacted).pdf'));
    final text = await textOf(stage.files.nextSave!);
    for (final gone in ['Maya', 'example.com', '555', '4111', '1986']) {
      expect(text, isNot(contains(gone)));
    }
    expect(text, contains('Employee SSN 536-90-4399, card'));
    expect(await textOf(original), contains('Maya Lindqvist'));

    // Undo brings it back on screen, and leaving with it unsaved asks first.
    await stage.tapTip('Undo: redact');
    await stage.settle(1500);
    await stage.tapTip('Back');
    expect(find.text('Save your changes?'), findsOneWidget);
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
    expect(find.text('Redact 1'), findsOneWidget);
    await stage.tapText('Redact 1');
    await stage.waitFor(find.text('Redacted 1 place'));
    await stage.shot('redact_leftovers');
    await stage.tapText('Mark those too');
    await stage.settle();
    await stage.shot('redact_again');
    expect(find.textContaining('Redact '), findsWidgets);
    // Leaving with boxes still only marked asks first.
    await stage.tapText('Done');
    await stage.tapTip('Back');
    expect(find.text('Leave without redacting?'), findsOneWidget);
  });
}
