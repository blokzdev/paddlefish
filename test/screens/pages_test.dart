import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart' show PdfDocument, PdfPageBaseExtensions;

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
    await stage.tapText('Rotate');
    await stage.tap(find.text('Duplicate', skipOffstage: false));
    await stage.shot('pages_picked');
    await stage.tapTip('Clear selection');
    await stage.tap(page(4));
    await stage.tapText('Delete');
    await stage.tapText('Add pages');
    await stage.shot('pages_add');
    await stage.tapText('Blank page');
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
    await stage.tapText('Extract');
    await stage.shot('pages_save_as');
    await stage.tapText('PDF');
    await stage.waitFor(find.text('File ready'));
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
    // Its Undo is gone as soon as it would undo something else.
    await tester.tap(page(1), kind: PointerDeviceKind.mouse, buttons: kSecondaryButton);
    await stage.settle();
    await stage.tapText('Delete');
    expect(find.text('1 page deleted'), findsOneWidget);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await stage.settle();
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
    // The next selection starts where the cursor is by then, not where the last one did.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await stage.settle();
    expect(find.text('2 selected'), findsOneWidget);

    // Leaving asks first.
    await stage.tapTip('Clear selection');
    await stage.tapTip('Close');
    await stage.tapText('Discard');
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
    expect(find.text('1 / 8'), findsOneWidget, reason: 'Where the moved pages are now');
    await stage.tapText('Save');
    await stage.settle(1000);
    final now = await texts(path);
    expect(now, hasLength(8));
    for (final (i, chapter) in [5, 6, 7, 1, 2, 3, 4, 8].indexed) {
      expect(now[i], contains('Chapter $chapter'));
    }

    // The outline still lists them the old way, and only every other chapter is a main one.
    stage.files.nextFolder = '${stage.root.path}/Parts';
    await stage.tapTip('More');
    await stage.tapText('Tools');
    await stage.tapText('Split');
    await stage.tapText('By chapter');
    await stage.waitFor(find.text('4 PDFs ready'));
    await stage.tapText('Save');
    await stage.waitFor(find.textContaining('saved in "Parts"'));
    final parts = [for (final f in Directory(stage.files.nextFolder!).listSync()) f.path]..sort();
    const chapters = [
      [5, 6],
      [7],
      [1, 2],
      [3, 4, 8],
    ];
    for (final (i, inside) in chapters.indexed) {
      expect(parts[i], endsWith('${i + 1} Chapter ${inside.first}.pdf'));
      final pages = await texts(parts[i]);
      expect(pages, hasLength(inside.length));
      for (final (n, chapter) in inside.indexed) {
        expect(pages[n], contains('Chapter $chapter'));
      }
    }
  });
}
