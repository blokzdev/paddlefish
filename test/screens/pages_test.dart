import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:paddlefish/features/viewer/viewer_model.dart';
import 'package:pdfrx/pdfrx.dart' show PdfDocument, PdfPageBaseExtensions, PdfPasswordException;

import 'stage.dart';

void main() {
  LiveTestWidgetsFlutterBinding().framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  Finder page(int n) => find.byWidgetPredicate(
    (w) => w is Semantics && (w.properties.label ?? '').startsWith('Page $n') && w.properties.onTap != null,
  );
  Future<List<String>> texts(String path, {String? password}) async {
    final doc = await PdfDocument.openFile(path, passwordProvider: () => password);
    final all = [for (final p in doc.pages) (await p.loadStructuredText()).fullText];
    await doc.dispose();
    return all;
  }

  Future<void> tool(Stage stage, String name) async {
    await stage.tapTip('More');
    await stage.tapText('Tools');
    await stage.tap(find.text(name));
  }

  testWidgets('organizes pages, undoes it and saves', (tester) async {
    final stage = await Stage.open(tester);
    final path = stage.fixture('report', as: 'River report');
    await stage.openDocument(path);
    await stage.tapTip('More');
    await stage.shot('pages_menu');
    await stage.tapText('Organize pages');
    await stage.shot('pages_open');

    // Hold the third page and carry it to the front.
    final finger = await tester.startGesture(tester.getCenter(page(3)));
    await stage.settle(400);
    final target = tester.getRect(page(1));
    await finger.moveTo(target.center);
    await stage.settle(100);
    await finger.moveTo(target.centerLeft + const Offset(12, 0));
    await stage.settle(200);
    await stage.shot('pages_dragging');
    await finger.up();
    await stage.settle();

    await stage.tap(page(2));
    await stage.tapText('Right');
    await stage.tap(find.text('Duplicate', skipOffstage: false));
    await stage.shot('pages_picked');
    await stage.tapTip('Clear selection');
    await stage.tap(page(4));
    await stage.tapText('Delete');
    await stage.tapText('Add pages');
    await stage.shot('pages_add');
    await stage.tapText('Empty page');
    await stage.tapTip('Clear selection');
    await stage.tapText('Done');
    await stage.settle(1200);
    await stage.shot('pages_done');
    await stage.tapText('Save');
    await stage.settle(1000);

    // Third first, then the first page twice, on its side; the second one is gone and an empty one closes it.
    final now = await texts(path);
    expect(now, hasLength(9));
    expect(now[0], contains('Chapter 3'));
    expect(now[1], contains('Chapter 1'));
    expect(now[2], contains('Chapter 1'));
    expect(now[3], contains('Chapter 4'));
    expect(now.join(), isNot(contains('Chapter 2:')));
    expect(now.last.trim(), isEmpty);

    await stage.tapTip('Undo: organize pages');
    await stage.settle(1200);
    await stage.tapText('Save');
    await stage.settle(1000);
    expect((await texts(path)).map((t) => t.contains('Chapter')), List.filled(8, true));
  });

  testWidgets('organizes on a wide screen, adding another file', (tester) async {
    final stage = await Stage.open(tester, size: desktop, theme: ThemeMode.dark);
    await stage.openDocument(stage.fixture('report', as: 'River report'));
    await stage.tapTip('More');
    await stage.tapText('Organize pages');
    await stage.tap(page(2));
    stage.files.nextPick = [stage.fixture('form', as: 'Sign-up')];
    await stage.tapText('Add');
    await stage.shot('pages_add_desktop');
    await stage.tapText('From files');
    await stage.settle();
    await stage.shot('pages_desktop');
    stage.files.nextSave = '${stage.root.path}/one.pdf';
    await stage.tapText('Save as');
    await stage.shot('pages_save_as');
    await stage.tapText('PDF');
    await stage.waitFor(find.text('Your new file is ready'));
    await stage.shot('handover_desktop');
    await stage.tapText('Save');
    await stage.waitFor(find.text('Saved as "one.pdf"'));
    expect(stage.files.suggested, 'River report, page 3.pdf');
    expect((await texts(stage.files.nextSave!)).single, contains('Volunteer'));
    // It is easy to find again.
    expect(stage.services.library.entries.first.source.name, 'one.pdf');
    expect(stage.services.library.cover(stage.services.library.entries.first).existsSync(), isTrue);

    // A page chosen after something was done starts a new choice.
    await stage.tap(page(5));
    expect(find.text('1 selected'), findsOneWidget);

    // The same things are under the right button of the mouse, for the page it is on.
    await tester.tap(page(1), kind: PointerDeviceKind.mouse, buttons: kSecondaryButton);
    await stage.settle();
    await stage.shot('pages_menu');
    await stage.tapText('Delete');
    expect(find.text('1 page deleted'), findsOneWidget);
    await stage.tapText('Undo');
    expect(find.text('1 page deleted'), findsNothing);

    // And everything works from the keyboard.
    for (final key in [LogicalKeyboardKey.home, LogicalKeyboardKey.arrowRight, LogicalKeyboardKey.space]) {
      await tester.sendKeyEvent(key);
    }
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await stage.settle();
    await stage.shot('pages_keys');
    expect(find.text('3 selected'), findsOneWidget);

    // Leaving asks first.
    await stage.tapTip('Clear selection');
    await stage.tapTip('Close');
    await stage.tapText('Throw away');
    expect(find.text('Contents'), findsOneWidget);
    expect(find.text('Save'), findsNothing);
  });

  testWidgets('picks a range with Shift and drags it with the mouse at once', (tester) async {
    final stage = await Stage.open(tester, size: desktop);
    final path = stage.fixture('report', as: 'River report');
    await stage.openDocument(path);
    await stage.tapTip('More');
    await stage.tapText('Organize pages');
    await tester.tap(page(5), kind: PointerDeviceKind.mouse);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.tap(page(7), kind: PointerDeviceKind.mouse);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await stage.settle();
    expect(find.text('3 selected'), findsOneWidget);

    final mouse = await tester.startGesture(tester.getCenter(page(6)), kind: PointerDeviceKind.mouse);
    final target = tester.getRect(page(1));
    await mouse.moveTo(target.center);
    await stage.settle(50);
    await mouse.moveTo(target.centerLeft + const Offset(12, 0));
    await stage.settle(100);
    await mouse.up();
    await stage.settle();
    await stage.shot('pages_range');
    await stage.tapText('Done');
    await stage.settle(1200);
    await stage.tapText('Save');
    await stage.settle(1000);
    final now = await texts(path);
    expect(now, hasLength(8));
    for (final (i, chapter) in [5, 6, 7, 1, 2, 3, 4, 8].indexed) {
      expect(now[i], contains('Chapter $chapter'));
    }
  });

  testWidgets('crops, numbers, watermarks, locks and exports', (tester) async {
    final stage = await Stage.open(tester);
    final path = stage.fixture('report', as: 'River report');
    await stage.openDocument(path);

    await tool(stage, 'Crop');
    await stage.tapText('Trim margins');
    await stage.shot('crop');
    await stage.tapText('Crop');
    await stage.settle();
    await stage.shot('cropped');
    await stage.tapTip('Undo: crop');

    await tool(stage, 'Page numbers');
    await stage.tapText('1 of 8');
    await stage.tapText('Right');
    await stage.shot('numbers');
    await stage.tapText('Add page numbers');
    await tool(stage, 'Watermark');
    await stage.shot('watermark');
    await stage.tapText('Add to every page');
    await stage.settle();
    await stage.shot('watermarked');

    // Several files stay several files, in a folder.
    stage.files.nextFolder = '${stage.root.path}/Pictures';
    await tool(stage, 'Save as pictures');
    await stage.shot('pictures');
    await stage.tapText('Every page');
    await stage.waitFor(find.text('8 pictures are ready'));
    await stage.shot('handover');
    await stage.tapText('Save');
    await stage.waitFor(find.text('8 files saved in "Pictures"'));
    final picture = File('${stage.root.path}/Pictures/River report, page 1.jpg');
    expect(img.decodeJpg(picture.readAsBytesSync())!.width, 1700);
    expect(picture.parent.listSync(), hasLength(8));

    stage.files.nextFolder = '${stage.root.path}/Parts';
    await tool(stage, 'Split into several PDFs');
    await stage.shot('split');
    await stage.tapText('By chapter');
    await stage.waitFor(find.textContaining('PDFs are ready'));
    await stage.tapText('Save');
    await stage.waitFor(find.textContaining('saved in "Parts"'));
    expect((await texts('${stage.root.path}/Parts/River report, 1 Chapter 1.pdf')).first, contains('Chapter 1'));

    stage.files.nextSave = '${stage.root.path}/words.txt';
    await tool(stage, 'Save as text');
    await stage.shot('text_ready');
    await stage.waitFor(find.text('Your text file is ready'));
    await stage.tapText('Save');
    await stage.waitFor(find.textContaining('words.txt'));
    expect(File(stage.files.nextSave!).readAsStringSync(), contains('Chapter 5'));

    await tool(stage, 'Protect with a password');
    await stage.shot('password');
    await stage.type('trout');
    await stage.tapText('Next');
    await stage.type('truot');
    await stage.tapText('Set password');
    expect(find.text("That doesn't match"), findsOneWidget);
    await stage.type('trout');
    await stage.tapText('Set password');
    await stage.tapText('Save');
    await stage.settle(1500);
    await expectLater(PdfDocument.openFile(path, passwordProvider: () => null), throwsA(isA<PdfPasswordException>()));
    expect((await texts(path, password: 'trout')).first, contains('Chapter 1'));

    await tool(stage, 'Change or remove password');
    await stage.tapText('Remove password');
    await stage.tapText('Save');
    await stage.settle(1500);
    expect(await texts(path), hasLength(8));
  });

  testWidgets('a crop can be taken back later, and the reader stays where they are', (tester) async {
    final stage = await Stage.open(tester);
    final path = stage.fixture('report', as: 'River report');
    await stage.openDocument(path);
    await stage.tap(find.text('1 / 8'));
    await stage.type('5');
    await stage.tapText('Go');
    final viewer = tester.widget<ViewerScope>(find.byType(ViewerScope).first).notifier!;
    double tall() => viewer.session.document.pages[4].height;
    final whole = tall();
    bool bars() => find.text('Mark up').hitTestable().evaluate().isNotEmpty;

    await tool(stage, 'Crop');
    await stage.tapText('Trim margins');
    await stage.tap(find.widgetWithText(FilledButton, 'Crop'));
    await stage.tapText('Save');
    await stage.settle(1200);
    expect(tall(), lessThan(whole * 0.95));
    expect((viewer.page, bars()), (5, true));

    // The frame starts where the last crop left it, with the rest of the page around it.
    await tool(stage, 'Crop');
    await stage.shot('crop_again');
    await stage.tapText('Whole page');
    await stage.tap(find.widgetWithText(FilledButton, 'Crop'));
    await stage.settle();
    expect(tall(), closeTo(whole, 0.5));
    expect((viewer.page, bars()), (5, true));
    await stage.tapTip('Undo: crop');
    await stage.settle();
    expect((viewer.page, bars()), (5, true));

    await tool(stage, 'Crop');
    await stage.tapText('Trim margins');
    await stage.settle();
    await stage.tapText('All pages');
    await stage.settle(1500);
    await stage.shot('crop_all');
    await stage.tap(find.widgetWithText(FilledButton, 'Crop'));
    await stage.settle();
    expect(tall(), lessThan(whole * 0.95));
    expect({for (final p in viewer.session.document.pages) p.height}, hasLength(1));

    stage.files.nextSave = '${stage.root.path}/copy.pdf';
    await stage.tapTip('More');
    await stage.tapText('Save a copy');
    await stage.settle();
    expect(stage.files.suggested, 'River report (copy).pdf');
  });

  testWidgets('combines PDFs and pictures', (tester) async {
    final stage = await Stage.open(tester);
    await stage.shot('home_empty');
    final photo = File('${stage.root.path}/Heron.png')
      ..writeAsBytesSync(
        img.encodePng(img.fill(img.Image(width: 300, height: 200), color: img.ColorRgb8(40, 120, 130))),
      );
    stage.files.nextPick = [stage.fixture('form', as: 'Sign-up'), stage.fixture('locked', as: 'Payslip')];
    await stage.tapText('Make a PDF');
    await stage.waitFor(find.text('This PDF is locked'));
    await stage.type('river');
    await stage.tapText('Open');
    await stage.waitFor(find.text('Add PDFs or pictures'));
    stage.files.nextPick = [photo.path];
    await stage.tapText('Add PDFs or pictures');
    await stage.waitFor(find.text('Heron'));
    await stage.shot('combine');

    // The list isn't lost by a slip.
    await stage.tapTip('Back');
    await stage.shot('combine_leave');
    await stage.tapText('Cancel');

    stage.files.nextSave = '${stage.root.path}/Together.pdf';
    await stage.tap(find.textContaining('-page PDF'));
    await stage.waitFor(find.byTooltip('Back'));
    await stage.settle(900);
    await stage.shot('combined');
    expect(stage.files.suggested, 'Sign-up and 2 more.pdf');
    final all = await texts(stage.files.nextSave!);
    expect(all.first, contains('Volunteer'));
    expect(all.last.trim(), isEmpty);
    await stage.tapTip('Back');
    await stage.shot('home_make');
  });
}
