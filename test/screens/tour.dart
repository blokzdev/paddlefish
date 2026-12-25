import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paddlefish/l10n/l10n.dart';

import 'stage.dart';

Future<void> report(Stage stage) => stage.openDocument(stage.fixture('report', as: 'Riverside survey report'));

// Phones have it in the menu, larger screens in the bar.
Future<void> redact(Stage stage) async {
  if (find.text(l10n.redact).evaluate().isEmpty) await stage.tapTip(l10n.more);
  await stage.tapText(l10n.redact);
}

/// The way to each main screen, in whatever language the app speaks.
final screens = <String, Future<void> Function(Stage)>{
  'home, empty': (stage) async {},
  'home': (stage) async {
    for (final (name, title) in [('report', 'Riverside survey report'), ('letter', 'Boat quote'), ('form', 'Form')]) {
      await stage.openDocument(stage.fixture(name, as: title));
      await stage.tapTip(l10n.back);
    }
  },
  'settings': (stage) => stage.tapTip(l10n.settings),
  'privacy': (stage) async {
    await stage.tapTip(l10n.settings);
    await stage.tester.scrollUntilVisible(find.text(l10n.privacyPolicy), 100);
    await stage.tapText(l10n.privacyPolicy);
  },
  'reading': report,
  'view': (stage) async {
    await report(stage);
    await stage.tapText(l10n.view);
  },
  'contents': (stage) async {
    await report(stage);
    await stage.tapText(l10n.contents);
  },
  'menu': (stage) async {
    await report(stage);
    await stage.tapTip(l10n.more);
  },
  'tools': (stage) async {
    await report(stage);
    await stage.tapTip(l10n.more);
    await stage.tapText(l10n.tools);
  },
  'search': (stage) async {
    await report(stage);
    await stage.tapTip(l10n.searchInDocument);
    await stage.type('river');
    await stage.settle();
  },
  'marking': (stage) async {
    await report(stage);
    await stage.tapText(l10n.annotate);
    await stage.tapText(l10n.draw);
  },
  'filling': (stage) async {
    await stage.openDocument(stage.fixture('form', as: 'Form'));
    await stage.tapText(l10n.fillSign);
  },
  'signature': (stage) async {
    await stage.openDocument(stage.fixture('letter', as: 'Boat quote'));
    await stage.tapText(l10n.fillSign);
    await stage.tapText(l10n.sign);
  },
  'editing': (stage) async {
    await stage.openDocument(stage.fixture('letter', as: 'Boat quote'));
    await stage.tapText(l10n.edit);
  },
  'redacting': (stage) async {
    await stage.openDocument(stage.fixture('letter', as: 'Boat quote'));
    await redact(stage);
  },
  'finding what to redact': (stage) async {
    await stage.openDocument(stage.fixture('secrets', as: 'Contacts'));
    await redact(stage);
    await stage.tapText(l10n.find);
  },
  'cropping': (stage) async {
    await report(stage);
    await stage.tapTip(l10n.more);
    await stage.tapText(l10n.tools);
    await stage.tapText(l10n.crop);
    await stage.settle();
  },
  'watermark': (stage) async {
    await report(stage);
    await stage.tapTip(l10n.more);
    await stage.tapText(l10n.tools);
    await stage.tapText(l10n.watermark);
  },
  'organizing': (stage) async {
    await report(stage);
    await stage.tapTip(l10n.more);
    await stage.tapText(l10n.organizePages);
  },
};

/// Texts that end in an ellipsis for want of room. What a text field asks for doesn't count once something is in it.
List<String> cutShort(WidgetTester tester) => [
  for (final element in find.byType(RichText).evaluate())
    if (element.renderObject case final RenderParagraph text when text.didExceedMaxLines && !element.isClear)
      text.text.toPlainText(),
];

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
  bool get isClear {
    var clear = false;
    visitAncestorElements(
      (e) => !(clear = e.widget is FadeTransition && (e.widget as FadeTransition).opacity.value == 0),
    );
    return clear;
  }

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
