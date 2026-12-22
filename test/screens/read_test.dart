import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paddlefish/core/settings.dart';

import 'stage.dart';

void main() {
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

    await stage.tapTip('More');
    await stage.tapText('Bookmark this page');
    await stage.tapText('Contents');
    await stage.shot('contents_pages');
    await stage.tapText('Saved');
    expect(find.text('Page 1'), findsOneWidget);
    await stage.tapText('Outline');
    await stage.shot('contents_outline');
    await tester.tapAt(const Offset(200, 60));
    await stage.settle();

    await stage.tapText('View');
    await stage.shot('view_options');
    await tester.tapAt(const Offset(200, 60));
    await stage.settle();
    await stage.tapText('Reader');
    await stage.shot('reader');
    await stage.tapTip('Back');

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
    await stage.tapTip('Settings');
    await stage.shot('settings');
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
  });
}
