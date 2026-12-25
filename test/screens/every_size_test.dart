import 'dart:ui' show SemanticsAction;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'stage.dart';

const sizes = {
  'phone': phone,
  'small phone': Size(320, 568),
  'phone on its side': Size(852, 393),
  'small phone on its side': Size(640, 360),
  'half a phone': Size(393, 420),
  'folded': Size(368, 864),
  'unfolded': Size(832, 864),
  '7-inch tablet': Size(600, 960),
  '7-inch tablet on its side': Size(960, 600),
  'tablet': Size(834, 1112),
  '10-inch tablet': desktop,
  'half a Chromebook': Size(683, 720),
};

/// Opens each main screen once and changes the size of the device around it. Nothing may overflow, and no button may
/// end up where a finger can't get to it.
void main() {
  LiveTestWidgetsFlutterBinding().framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  Future<void> report(Stage stage) => stage.openDocument(stage.fixture('report', as: 'Riverside survey report'));

  // Phones have it in the menu, larger screens in the bar.
  Future<void> redact(Stage stage) async {
    if (find.text('Redact').evaluate().isEmpty) await stage.tapTip('More');
    await stage.tapText('Redact');
  }

  final screens = <String, Future<void> Function(Stage)>{
    'home, empty': (stage) async {},
    'home': (stage) async {
      for (final (name, title) in [('report', 'Riverside survey report'), ('letter', 'Boat quote'), ('form', 'Form')]) {
        await stage.openDocument(stage.fixture(name, as: title));
        await stage.tapTip('Back');
      }
    },
    'settings': (stage) => stage.tapTip('Settings'),
    'privacy': (stage) async {
      await stage.tapTip('Settings');
      await stage.tester.scrollUntilVisible(find.text('Privacy policy'), 100);
      await stage.tapText('Privacy policy');
    },
    'reading': report,
    'view': (stage) async {
      await report(stage);
      await stage.tapText('View');
    },
    'contents': (stage) async {
      await report(stage);
      await stage.tapText('Contents');
    },
    'menu': (stage) async {
      await report(stage);
      await stage.tapTip('More');
    },
    'tools': (stage) async {
      await report(stage);
      await stage.tapTip('More');
      await stage.tapText('Tools');
    },
    'search': (stage) async {
      await report(stage);
      await stage.tapTip('Search in document');
      await stage.type('river');
      await stage.settle();
    },
    'marking': (stage) async {
      await report(stage);
      await stage.tapText('Annotate');
      await stage.tapText('Draw');
    },
    'filling': (stage) async {
      await stage.openDocument(stage.fixture('form', as: 'Form'));
      await stage.tapText('Fill & sign');
    },
    'signature': (stage) async {
      await stage.openDocument(stage.fixture('letter', as: 'Boat quote'));
      await stage.tapText('Fill & sign');
      await stage.tapText('Sign');
    },
    'editing': (stage) async {
      await stage.openDocument(stage.fixture('letter', as: 'Boat quote'));
      await stage.tapText('Edit');
    },
    'redacting': (stage) async {
      await stage.openDocument(stage.fixture('letter', as: 'Boat quote'));
      await redact(stage);
    },
    'finding what to redact': (stage) async {
      await stage.openDocument(stage.fixture('secrets', as: 'Contacts'));
      await redact(stage);
      await stage.tapText('Find');
    },
    'cropping': (stage) async {
      await report(stage);
      await stage.tapTip('More');
      await stage.tapText('Tools');
      await stage.tapText('Crop');
      await stage.settle();
    },
    'watermark': (stage) async {
      await report(stage);
      await stage.tapTip('More');
      await stage.tapText('Tools');
      await stage.tapText('Watermark');
    },
    'organizing': (stage) async {
      await report(stage);
      await stage.tapTip('More');
      await stage.tapText('Organize pages');
    },
  };

  for (final MapEntry(key: name, value: open) in screens.entries) {
    testWidgets(name, (tester) async {
      final stage = await Stage.open(tester);
      await open(stage);
      expect(await unclear(tester), isEmpty, reason: '$name, read aloud');
      for (final MapEntry(key: device, value: size) in [...sizes.entries, sizes.entries.first]) {
        await stage.resize(size);
        await stage.shot('sizes/$name/$device');
        expect(tester.takeException(), isNull, reason: '$name, $device');
        expect(outOfReach(tester, size), isEmpty, reason: '$name, $device');
      }
    }, variant: const TargetPlatformVariant({TargetPlatform.android}));

    // What was opened on a phone stays as it opened. Where there is room it opens as a card, beside what asked for it.
    for (final device in ['7-inch tablet', 'small phone on its side']) {
      testWidgets('$name, opened on a $device', (tester) async {
        final size = sizes[device]!, stage = await Stage.open(tester, size: size);
        await open(stage);
        await stage.shot('sizes/$name/opened on a $device');
        expect(tester.takeException(), isNull);
        expect(outOfReach(tester, size), isEmpty);
      }, variant: const TargetPlatformVariant({TargetPlatform.android}));
    }
  }
}

/// Buttons that a screen reader has no word for, or that swallowed what is around them. The document's own links have none
/// either, which is up to `pdfrx`.
Future<List<String>> unclear(WidgetTester tester) async {
  final semantics = tester.ensureSemantics();
  await tester.pump();
  final screen = tester.view.physicalSize / tester.view.devicePixelRatio, found = <String>[];
  for (final node in find.semantics.byAction(SemanticsAction.tap).evaluate()) {
    final data = node.getSemanticsData(), words = [data.label, data.tooltip, data.value].join().trim();
    if (node.isMergedIntoParent || data.flagsCollection.isLink || words == 'Scrim') continue;
    final isHuge = data.rect.width * data.rect.height > screen.width * screen.height / 2;
    if (words.isEmpty || isHuge) found.add('"$words", ${data.rect.size}');
  }
  semantics.dispose();
  return found;
}

/// Buttons that are cut off by the edge of the screen and can't be scrolled to.
List<String> outOfReach(WidgetTester tester, Size size) {
  final screen = (Offset.zero & size).inflate(0.5), found = <String>[];
  final buttons = find.byWidgetPredicate((w) => w is ButtonStyleButton || w is IconButton || w is InkWell);
  for (final element in buttons.evaluate()) {
    if (Scrollable.maybeOf(element) != null || !element.isVisible) continue;
    final box = element.renderObject! as RenderBox, place = box.localToGlobal(Offset.zero) & box.size;
    if (place.isEmpty || (screen.contains(place.topLeft) && screen.contains(place.bottomRight))) continue;
    found.add('${element.widget.runtimeType} "${wordsIn(element)}" at $place');
  }
  return found;
}

String wordsIn(Element element) {
  final words = <String>[];
  void visit(Element e) {
    if (e.widget case Text(:final data?)) words.add(data);
    if (e.widget case Tooltip(:final message?)) words.add(message);
    e.visitChildren(visit);
  }

  visit(element);
  return words.join(', ');
}

extension on Element {
  /// Not on a page below, and not tucked away.
  bool get isVisible {
    if (ModalRoute.of(this)?.isCurrent == false) return false;
    var focusable = true;
    visitAncestorElements((e) {
      if (e.widget case ExcludeFocus(excluding: true)) focusable = false;
      if (e.widget case IgnorePointer(ignoring: true)) focusable = false;
      return focusable;
    });
    return focusable;
  }
}
