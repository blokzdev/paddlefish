import 'dart:io';
import 'dart:ui' show SemanticsAction;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paddlefish/core/settings.dart';
import 'package:pdfrx/pdfrx.dart' show PdfViewer;

import '../engine/support.dart' show written;
import 'stage.dart';

/// The version without its build number.
String versionOf(File pubspec) =>
    RegExp(r'^version: ([\d.]+)', multiLine: true).firstMatch(pubspec.readAsStringSync())!.group(1)!;

void main() {
  const windows = TargetPlatformVariant({TargetPlatform.windows});
  LiveTestWidgetsFlutterBinding().framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('opens, reads and remembers a document', (tester) async {
    final stage = await Stage.open(tester);
    await stage.shot('library_empty');
    await stage.openDocument(stage.fixture('report', as: 'Riverside survey report'));
    expect(find.text('Riverside survey report'), findsOneWidget);
    await stage.shot('viewer');

    // Hold a word to select it; its actions take over the dock.
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
      return null;
    });
    final hold = await tester.startGesture(const Offset(110, 172));
    await stage.settle(900);
    await hold.up();
    await stage.settle();
    await stage.shot('selection');
    await stage.tapText('Copy');
    expect(copied, isNotEmpty);
    expect(find.text('Mark up'), findsOneWidget);

    // A tap clears everything away but the page.
    await tester.tapAt(const Offset(150, 500));
    await stage.settle(900);
    await stage.shot('viewer_bare');
    await tester.tapAt(const Offset(150, 500));
    await stage.settle(900);

    await stage.tapTip('Bookmark this page');
    await stage.tapText('Contents');
    await stage.shot('contents_chapters');
    await stage.tapText('Pages');
    await stage.shot('contents_pages');
    await stage.tapText('Bookmarks');
    expect(find.text('Page 1'), findsOneWidget);
    await stage.shot('contents_bookmarks');
    await tester.tapAt(const Offset(200, 60));
    await stage.settle();

    await stage.tapText('View');
    await stage.shot('view_options');
    await stage.tapText('Reader view');
    await stage.shot('reader');
    await stage.tapTip('Back');

    // Whoever can't see the screen hears what is open, and apart from that where they are in it.
    var semantics = tester.ensureSemantics();
    await tester.pump();
    expect(find.semantics.byLabel('Riverside survey report'), findsOne);
    final page = find.semantics.byLabel('Page').evaluate().single.getSemanticsData();
    expect(page.value, matches(r'^\d+ of \d+$'));
    expect(page.hasAction(SemanticsAction.tap), isTrue);
    semantics.dispose();

    await stage.tapTip('Search in document');
    await stage.type('river');
    await stage.settle(1500);
    expect(find.textContaining(RegExp(r'^\d+ of \d+$')), findsOneWidget);
    await stage.shot('search');
    await stage.tapTip('Close search');

    await stage.tapTip('More');
    await stage.shot('viewer_menu');
    await stage.tapText('Document details');
    await stage.shot('details');
    await tester.tapAt(const Offset(200, 60));
    await stage.settle();

    await stage.tapTip('Back');
    expect(find.text('Riverside survey report'), findsOneWidget);
    await stage.openDocument(stage.fixture('form', as: 'Membership form'));
    await stage.tapTip('Back');
    await stage.openDocument(stage.fixture('scan', as: 'Old letter'));
    await stage.tapTip('Back');
    await stage.shot('library');
    expect(stage.services.library.entries.length, 3);
    await stage.tapTip('More for Old letter');
    await stage.tapText('Star');
    await stage.tapText('Starred');
    expect(find.text('Membership form'), findsNothing);
    expect(find.text('Old letter'), findsOneWidget);
    // Whoever can't see the card has two things to reach: the document, and its menu.
    semantics = tester.ensureSemantics();
    await tester.pump();
    final reachable = find.semantics.byAction(SemanticsAction.tap).evaluate().map((node) => node.getSemanticsData());
    expect(reachable.map((d) => d.label), contains(startsWith('Old letter\nStarred')));
    expect(reachable.map((d) => d.tooltip), contains('More for Old letter'));
    semantics.dispose();
    await stage.tapTip('Settings');
    await stage.shot('settings');
    expect(find.textContaining('Version ${versionOf(File('pubspec.yaml'))}.'), findsOneWidget);
    // Out to the browser, but never without asking.
    await stage.tapText('Help and new versions');
    await stage.waitFor(find.text('Open www.paddlefish.app?'));
    await stage.tapText('Cancel');
    await stage.tapText('Your documents stay on this device');
    await stage.waitFor(find.text('What never leaves your device'));
    await stage.shot('privacy');
    await stage.tapTip('Back');
    await stage.tapText('Terms of use');
    await stage.waitFor(find.text('Your documents are yours'));
    await stage.shot('terms');
    // What is bold in the file is bold here, without its stars.
    expect(find.textContaining('**', findRichText: true), findsNothing);
    await tester.scrollUntilVisible(find.text('hello@paddlefish.app'), 600, scrollable: find.byType(Scrollable).last);
    await stage.tapText('hello@paddlefish.app');
    await stage.waitFor(find.text('Write an email?'));
    await stage.tapText('Cancel');
    await stage.tapTip('Back');
  });

  testWidgets('locked and broken documents explain themselves', (tester) async {
    final stage = await Stage.open(tester, theme: ThemeMode.dark);
    stage.files.nextPick = [stage.fixture('locked')];
    await stage.tapText('Open PDF');
    await stage.waitFor(find.text('This PDF is locked'));
    await stage.type('nope');
    await stage.tapText('Open');
    await stage.waitFor(find.text("That password didn't work"));
    await stage.shot('password_dark');
    await stage.type('river');
    await stage.tapText('Open');
    await stage.waitFor(find.text('Contents'));
    await stage.shot('viewer_dark');
    await stage.tapTip('Back');

    final broken = File('${stage.root.path}/broken.pdf')..writeAsStringSync('not a pdf at all');
    stage.files.nextPick = [broken.path];
    await stage.tapText('Open PDF');
    await stage.waitFor(find.text("This document won't open"));
    await stage.shot('broken_dark');
  });

  testWidgets('page layouts and tones on a wide screen', (tester) async {
    final stage = await Stage.open(tester, size: desktop);
    await stage.openDocument(stage.fixture('report', as: 'Riverside survey report'));
    await stage.tapText('Contents');
    await stage.shot('wide_scroll');
    await stage.tapTip('More');
    await stage.shot('wide_menu');
    await tester.tapAt(const Offset(600, 400));
    await stage.settle();
    await stage.tapText('View');
    await stage.shot('wide_view_options');
    await tester.tapAt(const Offset(600, 100));
    await stage.settle();
    stage.services.settings.layout = PageLayout.spread;
    stage.services.settings.tone = PageTone.sepia;
    await stage.settle(1200);
    await stage.shot('wide_spread_sepia');
    stage.services.settings.layout = PageLayout.single;
    stage.services.settings.tone = PageTone.night;
    stage.services.settings.theme = ThemeMode.dark;
    await stage.settle(1200);
    await stage.shot('wide_single_night');
    await stage.tapTip('Back');
    await stage.shot('wide_library_dark');
    // Menus open beside what was pressed.
    final more = find.byTooltip('More for Riverside survey report');
    await stage.tap(more);
    final star = tester.getRect(find.text('Star'));
    expect((star.center - tester.getCenter(more)).distance, lessThan(300));
    await stage.shot('wide_library_menu');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await stage.settle();
    expect(find.text('Star'), findsNothing);
    // The name opens it, not only the cover.
    await stage.tapText('Riverside survey report');
    await stage.waitFor(find.byTooltip('Back'));
  }, variant: windows);

  for (final (screen, size) in [('phone', phone), ('desktop', desktop)]) {
    testWidgets('pages as small as a stamp and as long as a scroll, on a $screen', (tester) async {
      final stage = await Stage.open(tester, size: size);
      for (final (name, page) in [('stamp', '24 20'), ('label', '144 144'), ('scroll', '200 9000')]) {
        stage.services.settings.layout = PageLayout.scroll;
        await stage.openDocument(written('0 0 1 rg 4 4 12 12 re f', size: '/MediaBox[0 0 $page]'));
        for (final layout in PageLayout.values) {
          stage.services.settings.layout = layout;
          await stage.settle(400);
          expect(tester.takeException(), isNull, reason: '$name, $layout');
          final pdf = viewerOf(tester).pdf, before = pdf.currentZoom;
          await pdf.zoomUp();
          await stage.settle(400);
          expect(pdf.currentZoom, greaterThan(before), reason: '$name, $layout: one can always look closer');
          expect(tester.takeException(), isNull, reason: '$name, $layout, closer');
        }
        await stage.tapTip('Back');
      }
    });
  }

  testWidgets('everything can be reached from the keyboard', (tester) async {
    final stage = await Stage.open(tester, size: desktop);
    final viewer = find.byType(PdfViewer);
    double top() => tester.widget<PdfViewer>(viewer).controller!.visibleRect.top;
    double zoom() => tester.widget<PdfViewer>(viewer).controller!.currentZoom;
    Future<void> press(LogicalKeyboardKey key, {bool ctrl = false, bool shift = false}) async {
      if (ctrl) await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(key);
      if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      if (ctrl) await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await stage.settle(500);
    }

    stage.files.nextPick = [stage.fixture('report', as: 'Riverside survey report')];
    await press(LogicalKeyboardKey.keyO, ctrl: true);
    await stage.waitFor(viewer);
    await stage.settle(900);

    final start = top();
    await press(LogicalKeyboardKey.arrowDown);
    expect(top(), greaterThan(start));
    final line = top();
    await press(LogicalKeyboardKey.space);
    expect(top(), greaterThan(line + 300));
    await press(LogicalKeyboardKey.space, shift: true);
    expect(top(), closeTo(line, 1));
    await press(LogicalKeyboardKey.end);
    expect(find.text('8 / 8'), findsOneWidget);
    await press(LogicalKeyboardKey.home);
    expect(find.text('1 / 8'), findsOneWidget);

    final fit = zoom();
    await press(LogicalKeyboardKey.equal, ctrl: true);
    expect(zoom(), greaterThan(fit));
    await press(LogicalKeyboardKey.digit2, ctrl: true);
    expect(zoom(), closeTo(fit, 0.01));
    await press(LogicalKeyboardKey.digit1, ctrl: true);
    // As large as on paper, on a screen with 96 dots to the inch.
    expect(zoom(), closeTo(96 / 72, 0.01));
    await press(LogicalKeyboardKey.digit0, ctrl: true);
    expect(zoom() * 792, lessThan(desktop.height));

    await press(LogicalKeyboardKey.keyG, ctrl: true);
    await stage.type('5');
    await stage.tapText('Go');
    expect(find.text('5 / 8'), findsOneWidget);

    await press(LogicalKeyboardKey.keyF, ctrl: true);
    await stage.type('chapter');
    await stage.waitFor(find.textContaining('of 8'));
    final found = tester.widget<Text>(find.textContaining('of 8').first).data;
    await press(LogicalKeyboardKey.f3);
    expect(tester.widget<Text>(find.textContaining('of 8').first).data, isNot(found));
    await press(LogicalKeyboardKey.escape);
    // The pages have the keys again.
    await press(LogicalKeyboardKey.home);
    expect(find.text('1 / 8'), findsOneWidget);

    await press(LogicalKeyboardKey.keyW, ctrl: true);
    await stage.waitFor(find.text('Recent'));
    await stage.tapTip('Settings');
    await stage.tapText('Keyboard shortcuts');
    await stage.shot('shortcuts');
    // Escape goes back, step by step.
    await press(LogicalKeyboardKey.escape);
    expect(find.text('Appearance'), findsOneWidget);
    await press(LogicalKeyboardKey.escape);
    expect(find.text('Recent'), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: windows);

  testWidgets('a screen reader gets the words, headings and links of the pages', (tester) async {
    final semantics = tester.ensureSemantics();
    final stage = await Stage.open(tester, size: const Size(900, 1000));
    await stage.openDocument(stage.fixture('report'));
    await stage.settle();
    expect(find.semantics.byLabel('Chapter 1: Survey notes').evaluate().single, isSemantics(isHeader: true));
    expect(find.semantics.byLabel(RegExp(r'^The river was low that autumn, .* on the tablet[.]$')), findsExactly(3));
    expect(find.semantics.byLabel('Read more online').evaluate().single, isSemantics(isLink: true, hasTapAction: true));
    expect(find.semantics.byLabel('Page 1'), findsOne);
    // The pages that come into sight, and no longer those that are gone.
    viewerOf(tester).moves.goTo(5);
    await stage.settle();
    expect(find.semantics.byLabel(RegExp('^Chapter 5')), findsAny);
    expect(find.semantics.byLabel('Chapter 1: Survey notes'), findsNothing);
    semantics.dispose();
  });
}
