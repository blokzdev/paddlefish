import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart' show PdfRectExt;
import 'package:paddlefish/core/settings.dart';
import 'package:paddlefish/engine/engine.dart';
import 'package:paddlefish/features/viewer/viewer_model.dart';
import 'package:paddlefish/features/viewer/viewer_screen.dart';
import 'package:paddlefish/ui/dock.dart';

import 'stage.dart';

/// Getting around a document, as a reader would.
void main() {
  LiveTestWidgetsFlutterBinding().framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  const windows = TargetPlatformVariant({TargetPlatform.windows});

  ViewerModel model(WidgetTester tester) => tester.widget<ViewerScope>(find.byType(ViewerScope).first).notifier!;

  /// Where the top of [page] is on the screen.
  double topOf(WidgetTester tester, int page) {
    final pdf = model(tester).pdf;
    return pdf.documentToGlobal(pdf.layout.pageLayouts[page - 1].topLeft)!.dy;
  }

  Future<void> press(Stage stage, LogicalKeyboardKey key, [List<LogicalKeyboardKey> held = const []]) async {
    for (final k in held) {
      await stage.tester.sendKeyDownEvent(k);
    }
    await stage.tester.sendKeyEvent(key);
    for (final k in held.reversed) {
      await stage.tester.sendKeyUpEvent(k);
    }
    await stage.settle(500);
  }

  const ctrl = LogicalKeyboardKey.controlLeft, shift = LogicalKeyboardKey.shiftLeft, alt = LogicalKeyboardKey.altLeft;

  testWidgets('chapters lead there and back', (tester) async {
    final stage = await Stage.open(tester, size: desktop);
    await stage.openDocument(stage.fixture('report', as: 'Riverside survey report'));
    await stage.tapText('Contents');
    await stage.tapText('Chapter 5');
    expect(find.text('5 / 8'), findsOneWidget);
    // Clear of the bar, not under it.
    expect(topOf(tester, 5), inInclusiveRange(ViewerScreen.barHeight, ViewerScreen.barHeight + 40));
    await stage.shot('wide_way_back');
    await stage.tapText('Back to page 1');
    expect(find.text('1 / 8'), findsOneWidget);
    expect(find.textContaining('Back to page'), findsNothing);

    // The offer goes once they read on, but the keys still know the way.
    await stage.tapText('Chapter 6');
    for (var i = 0; i < 3; i++) {
      await press(stage, LogicalKeyboardKey.space);
    }
    expect(find.textContaining('Back to page'), findsNothing);
    await press(stage, LogicalKeyboardKey.arrowLeft, [alt]);
    expect(find.text('1 / 8'), findsOneWidget);
    expect(find.text('Mark up').hitTestable(), findsOneWidget);

    await press(stage, LogicalKeyboardKey.pageDown, [ctrl]);
    expect(find.text('2 / 8'), findsOneWidget);
    await press(stage, LogicalKeyboardKey.arrowRight);
    expect(find.text('3 / 8'), findsOneWidget);
    await press(stage, LogicalKeyboardKey.pageUp, [ctrl]);
    expect(find.text('2 / 8'), findsOneWidget);
  }, variant: windows);

  testWidgets('reader view leads back to the page that was read', (tester) async {
    final stage = await Stage.open(tester, size: desktop);
    await stage.openDocument(stage.fixture('report', as: 'Riverside survey report'));
    Future<void> read(LogicalKeyboardKey by, bool Function(ScrollPosition at) isThere) async {
      await stage.tapText('View');
      await stage.tapText('Reader view');
      final at = tester.state<ScrollableState>(find.byType(Scrollable).last).position;
      for (var i = 0; i < 40 && !isThere(at); i++) {
        await press(stage, by);
      }
      await stage.tapTip('Back');
    }

    // The end of the page before is still above it.
    final third = find.text('Page 3').hitTestable();
    await read(LogicalKeyboardKey.arrowDown, (_) => third.evaluate().isNotEmpty && tester.getCenter(third).dy < 250);
    expect(find.text('3 / 8'), findsOneWidget);
    await read(LogicalKeyboardKey.pageDown, (_) => true);
    expect(find.text('3 / 8'), findsOneWidget);
    await read(LogicalKeyboardKey.pageDown, (at) => at.pixels == at.maxScrollExtent);
    expect(find.text('8 / 8'), findsOneWidget);
  }, variant: windows);

  testWidgets('Tab leads into a form, and Escape back to the pages', (tester) async {
    final stage = await Stage.open(tester, size: desktop);
    await stage.openDocument(stage.fixture('claim', as: 'Claim'));
    final viewer = model(tester);
    await press(stage, LogicalKeyboardKey.tab);
    expect(viewer.form.current, isNotNull);
    await press(stage, LogicalKeyboardKey.escape);
    expect(viewer.form.current, isNull);
    expect(viewer.mode, ViewerMode.read);
    // Backwards it goes to the buttons. The arrows are theirs then, but the pages still turn.
    await press(stage, LogicalKeyboardKey.tab, [shift]);
    expect(viewer.form.current, isNull);
    final top = viewer.pdf.visibleRect.top;
    await press(stage, LogicalKeyboardKey.arrowDown);
    expect(viewer.pdf.visibleRect.top, top);
    await press(stage, LogicalKeyboardKey.pageDown);
    expect(viewer.pdf.visibleRect.top, greaterThan(top + 100));
    await press(stage, LogicalKeyboardKey.home);
    await press(stage, LogicalKeyboardKey.escape);
    await press(stage, LogicalKeyboardKey.arrowDown);
    expect(viewer.pdf.visibleRect.top, greaterThan(top + 10));
  }, variant: windows);

  testWidgets('the chapter that was chosen is the one marked', (tester) async {
    final stage = await Stage.open(tester, size: desktop);
    stage.services.settings.layout = PageLayout.spread;
    await stage.openDocument(stage.fixture('report', as: 'Riverside survey report'));
    await stage.tapText('Contents');
    final semantics = tester.ensureSemantics();
    Future<void> choose(String chapter) async {
      await stage.tapText(chapter);
      expect(tester.getSemantics(find.text(chapter).last), isSemantics(isSelected: true), reason: chapter);
    }

    // Two pages next to each other, and then the end, where the last pages can't go to the top.
    await choose('Chapter 4');
    await choose('Chapter 5');
    await choose('Chapter 4');
    stage.services.settings.layout = PageLayout.scroll;
    await stage.settle();
    await choose('Chapter 8');
    await choose('Chapter 7');
    semantics.dispose();
  }, variant: windows);

  testWidgets('searches with the mouse and the keys together', (tester) async {
    final stage = await Stage.open(tester, size: desktop);
    await stage.openDocument(stage.fixture('report', as: 'Riverside survey report'));
    await press(stage, LogicalKeyboardKey.keyF, [ctrl]);
    await stage.type('survey  crew');
    await stage.waitFor(find.text('1 of 24'));
    await stage.tapTip('Next match');
    expect(find.text('2 of 24'), findsOneWidget);
    // The arrows didn't take the keyboard away.
    expect(model(tester).search.focus.hasFocus, isTrue);
    await press(stage, LogicalKeyboardKey.f3);
    expect(find.text('3 of 24'), findsOneWidget);
    await press(stage, LogicalKeyboardKey.enter, [shift]);
    expect(find.text('2 of 24'), findsOneWidget);
    // Before the first comes the last, and it isn't behind anything.
    await stage.tapTip('Previous match');
    await stage.tapTip('Previous match');
    expect(find.text('24 of 24'), findsOneWidget);
    final search = model(tester).search, pdf = model(tester).pdf, match = search.matches[search.current!];
    final at = pdf.documentToGlobal(
      match.bounds.toRectInDocument(page: pdf.pages[match.pageNumber - 1], pageRect: pdf.layout.pageLayouts[7]).center,
    )!;
    expect(at.dy, inInclusiveRange(ViewerScreen.barHeight, desktop.height - 60));

    await stage.tapText('24 of 24');
    expect(find.text('24 matches'), findsOneWidget);
    await stage.shot('wide_search_list');
    await press(stage, LogicalKeyboardKey.escape);
    expect(find.text('24 matches'), findsNothing);
    expect(find.text('Back to page 1'), findsOneWidget);
    await press(stage, LogicalKeyboardKey.arrowLeft, [alt]);
    expect(find.text('1 / 8'), findsOneWidget);
  }, variant: windows);

  testWidgets('turns whole pages with the wheel and the keys', (tester) async {
    final stage = await Stage.open(tester, size: desktop);
    stage.services.settings.layout = PageLayout.single;
    await stage.openDocument(stage.fixture('report', as: 'Riverside survey report'));
    final pdf = model(tester).pdf;
    expect(
      pdf.layout.pageLayouts.first.height * pdf.currentZoom,
      greaterThan(600),
      reason: 'The page fills the window',
    );
    await press(stage, LogicalKeyboardKey.pageDown);
    expect(find.text('2 / 8'), findsOneWidget);
    await press(stage, LogicalKeyboardKey.arrowLeft);
    expect(find.text('1 / 8'), findsOneWidget);
    final mouse = TestPointer(1, PointerDeviceKind.mouse)..hover(const Offset(640, 400));
    await tester.sendEventToBinding(mouse.scroll(const Offset(0, 100)));
    await stage.settle();
    expect(find.text('2 / 8'), findsOneWidget);
    stage.services.settings.layout = PageLayout.spread;
    await stage.settle();
    await press(stage, LogicalKeyboardKey.space);
    expect(find.text('4–5 / 8'), findsOneWidget);
    await stage.shot('wide_spread');
  }, variant: windows);

  testWidgets('a mouse selects words and opens menus', (tester) async {
    final stage = await Stage.open(tester, size: desktop);
    await stage.openDocument(stage.fixture('report', as: 'Riverside survey report'));
    final viewer = model(tester), pdf = viewer.pdf, sheet = pdf.layout.pageLayouts.first;
    // On "Chapter", at the top of the page.
    final word = pdf.documentToGlobal(sheet.topLeft + const Offset(92, 80))!;
    Future<void> click() async {
      await tester.tapAt(word, kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 90));
    }

    await click();
    await click();
    await stage.settle();
    expect(viewer.selectedText, 'Chapter');
    await tester.tapAt(word, buttons: kSecondaryButton, kind: PointerDeviceKind.mouse);
    await stage.settle();
    await stage.shot('wide_words_menu');
    await stage.tapText('Search for this');
    await stage.waitFor(find.text('1 of 8'));
    await press(stage, LogicalKeyboardKey.escape);

    await tester.tapAt(word + const Offset(0, 500), buttons: kSecondaryButton, kind: PointerDeviceKind.mouse);
    await stage.settle();
    await stage.shot('wide_page_menu');
    await stage.tapText('Bookmark this page');
    expect(viewer.isBookmarked, isTrue);

    // A link has more to offer, wherever it is in a page.
    final link = (await tester.runAsync(pdf.pages.first.loadLinks))!.firstWhere((l) => l.url != null);
    final on = link.rects.first.toRectInDocument(page: pdf.pages.first, pageRect: sheet).center;
    await tester.tapAt(pdf.documentToGlobal(on)!, buttons: kSecondaryButton, kind: PointerDeviceKind.mouse);
    await stage.settle();
    expect(find.text('Open link'), findsOne);
    await stage.tapText('Copy link');
    expect(find.text('Copied ${link.url}'), findsOne);

    // A click on the page leaves the bars alone.
    await click();
    await stage.settle();
    expect(viewer.tucked, isFalse);
  }, variant: windows);

  testWidgets('bars make room while reading on, and fingers do the rest', (tester) async {
    final stage = await Stage.open(tester);
    await stage.openDocument(stage.fixture('report', as: 'Riverside survey report'));
    final viewer = model(tester);
    Offset bar() => tester.getTopLeft(find.byTooltip('Bookmark this page'));
    await tester.dragFrom(const Offset(200, 600), const Offset(0, -250));
    await stage.settle();
    expect(bar().dy, lessThan(0));
    expect(find.text('Mark up').hitTestable(), findsNothing);
    await stage.shot('viewer_reading');
    await tester.dragFrom(const Offset(200, 400), const Offset(0, 80));
    await stage.settle();
    expect(bar().dy, greaterThan(0));
    expect(find.text('Mark up').hitTestable(), findsOneWidget);

    final home = viewer.pdf.currentZoom;
    Future<void> doubleTap(Offset at) async {
      await tester.tapAt(at);
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tapAt(at);
      await stage.settle();
    }

    await doubleTap(const Offset(150, 300));
    expect(viewer.pdf.currentZoom, greaterThan(home * 1.15));
    await doubleTap(const Offset(150, 300));
    expect(viewer.pdf.currentZoom, closeTo(home, 0.01));

    // One page at a time is swiped sideways, like photos.
    stage.services.settings.layout = PageLayout.single;
    await stage.settle();
    final page = viewer.page;
    await tester.flingFrom(const Offset(300, 400), const Offset(-220, 0), 900);
    await stage.settle(1200);
    expect(viewer.page, page + 1);
    await stage.shot('viewer_single');
    stage.services.settings.layout = PageLayout.scroll;
    await stage.settle();

    // Asking for a page that isn't there says so.
    await stage.tap(find.text('${viewer.page} / 8'));
    await stage.type('100');
    await stage.tapText('Go');
    expect(find.text('Type a number from 1 to 8'), findsOneWidget);
    await stage.type('7');
    await stage.tapText('Go');
    expect(find.text('7 / 8'), findsOneWidget);

    // Reopening goes to the same spot, not just the same page.
    await tester.dragFrom(const Offset(200, 600), const Offset(0, -120));
    await stage.settle();
    await tester.tapAt(const Offset(200, 700));
    await stage.settle();
    final down = viewer.moves.here;
    await stage.tapTip('Back');
    await stage.tapText('Riverside survey report');
    await stage.settle(1200);
    final again = model(tester).moves.here;
    expect(again.page, down.page);
    expect(again.at.dy, closeTo(down.at.dy, 0.03));
  });

  testWidgets('one wide page does not make the others small', (tester) async {
    final stage = await Stage.open(tester);
    final path = '${stage.root.path}/With a map.pdf';
    await stage.services.engine.arrange(
      from: stage.fixture('report'),
      plan: const [PageSlot(1), PageSlot.blank(1400, 900), PageSlot(2), PageSlot(3)],
      to: path,
    );
    await stage.openDocument(path);
    final pdf = model(tester).pdf, sheets = pdf.layout.pageLayouts;
    for (final sheet in sheets) {
      expect(sheet.width * pdf.currentZoom, closeTo(phone.width, 16));
    }
    expect(sheets[1].height / sheets[1].width, closeTo(900 / 1400, 0.001));
    await tester.dragFrom(const Offset(200, 600), const Offset(0, -250));
    await stage.settle();
    await stage.shot('viewer_wide_page');
  });

  testWidgets('large text fits', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final stage = await Stage.open(tester);
    await stage.openDocument(stage.fixture('report', as: 'Riverside survey report'));
    await stage.shot('large_viewer');
    await stage.tapText('Contents');
    await stage.shot('large_contents');
    await tester.binding.handlePopRoute();
    await stage.settle();
    await stage.tapText('View');
    await stage.shot('large_view');
    await tester.binding.handlePopRoute();
    await stage.settle();
    await stage.tapTip('More');
    await stage.tapText('Document details');
    await stage.shot('large_details');
    await tester.binding.handlePopRoute();
    await stage.settle();
    await stage.tapTip('Back');
    await stage.shot('large_library');
    stage.files.nextPick = [stage.fixture('locked')];
    await stage.tapText('Open PDF');
    await stage.waitFor(find.text('This PDF is locked'));
    await stage.type('nope');
    await stage.tapText('Open');
    await stage.waitFor(find.text("That password didn't work"));
    await stage.shot('large_password');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a pair of pages sits in the middle, also next to a page on its own', (tester) async {
    final stage = await Stage.open(tester, size: const Size(1280, 720));
    stage.services.settings.layout = PageLayout.spread;
    await stage.openDocument(stage.fixture('report'));
    final v = viewerOf(tester);
    v.moves.goTo(2);
    await stage.settle(1200);
    final sheets = v.pdf.layout.pageLayouts;
    expect(v.pdf.visibleRect.center.dx, moreOrLessEquals(sheets[1].expandToInclude(sheets[2]).center.dx, epsilon: 1));
  });

  testWidgets('the keys turn pages from a button too, and Tab brings the bars back', (tester) async {
    final stage = await Stage.open(tester, size: desktop);
    await stage.openDocument(stage.fixture('report'));
    await press(stage, LogicalKeyboardKey.tab);
    expect(find.text('1 / 8'), findsOneWidget);
    await press(stage, LogicalKeyboardKey.end);
    expect(find.text('8 / 8'), findsOneWidget);
    await press(stage, LogicalKeyboardKey.home);
    expect(find.text('1 / 8'), findsOneWidget);
    await press(stage, LogicalKeyboardKey.escape);

    for (var i = 0; i < 3; i++) {
      await press(stage, LogicalKeyboardKey.pageDown);
    }
    expect(find.text('Mark up').hitTestable(), findsNothing);
    await press(stage, LogicalKeyboardKey.tab);
    expect(find.text('Mark up').hitTestable(), findsOneWidget);
    await press(stage, LogicalKeyboardKey.pageDown);
    // On to a button, which keeps the keys while the pages move on.
    expect(FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<IconButton>(), isNotNull);
  }, variant: windows);

  testWidgets('it shows which button has the keys', (tester) async {
    final stage = await Stage.open(tester, size: const Size(900, 620));
    Future<void> walk(String name, int steps) async {
      for (var i = 0; i < steps; i++) {
        await press(stage, LogicalKeyboardKey.tab);
        await stage.shot('focus/$name $i');
      }
    }

    await walk('home', 3);
    await stage.openDocument(stage.fixture('report'));
    await walk('viewer', 5);
    bool hasRing(String label) => tester
        .widgetList<DecoratedBox>(
          find.descendant(of: find.widgetWithText(FocusRing, label), matching: find.byType(DecoratedBox)),
        )
        .any((box) => (box.decoration as BoxDecoration).border != null);
    expect(hasRing('Contents'), isTrue);
    expect(hasRing('Mark up'), isFalse);
    await press(stage, LogicalKeyboardKey.tab);
    expect(hasRing('Contents'), isFalse);
    expect(hasRing('Mark up'), isTrue);
  }, variant: windows);

  testWidgets('the menu opens by key, for the page or what is picked', (tester) async {
    final stage = await Stage.open(tester, size: desktop);
    await stage.openDocument(stage.fixture('report'));
    await press(stage, LogicalKeyboardKey.f10, [shift]);
    expect(find.text('Go to page'), findsOneWidget);
    await press(stage, LogicalKeyboardKey.escape);
    await press(stage, LogicalKeyboardKey.keyA, [ctrl]);
    await press(stage, LogicalKeyboardKey.contextMenu);
    expect(find.text('Go to page'), findsNothing);
    expect(find.text('Highlight'), findsWidgets);
    await press(stage, LogicalKeyboardKey.escape);
    await press(stage, LogicalKeyboardKey.escape);

    // A list without buttons scrolls all the same.
    await press(stage, LogicalKeyboardKey.f1);
    expect(find.text('Forms').hitTestable(), findsNothing);
    await press(stage, LogicalKeyboardKey.end);
    expect(find.text('Forms').hitTestable(), findsOneWidget);
    await press(stage, LogicalKeyboardKey.home);
    expect(find.text('Open a PDF').hitTestable(), findsOneWidget);
  }, variant: windows);
}
