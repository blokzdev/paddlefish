import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paddlefish/ui/dock.dart';

import 'stage.dart';

/// On a phone on its side a keyboard leaves room for a few lines. Whatever is typed, wherever, has to be seen.
void main() {
  LiveTestWidgetsFlutterBinding().framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  const side = Size(780, 360), keyboard = 190.0, spot = Offset(480, 110);

  final ways = <String, (String fixture, Future<void> Function(Stage) open)>{
    'text on the page': (
      'report',
      (stage) async {
        await stage.tapText('Annotate');
        await stage.tapText('Text');
        await stage.tester.tapAt(spot);
      },
    ),
    'an answer to a question': (
      'report',
      (stage) async {
        await stage.tapText('Annotate');
        await stage.tapText('Text');
        await stage.tapText('Style');
        await stage.tapText('12');
      },
    ),
    'a comment': (
      'report',
      (stage) async {
        await stage.tapText('Annotate');
        await stage.tapText('Comment');
        await stage.tester.tapAt(spot);
      },
    ),
    'a signature': (
      'report',
      (stage) async {
        await stage.tapText('Fill & sign');
        await stage.tapText('Sign');
        await stage.tapText('Type');
      },
    ),
    'what to redact': (
      'report',
      (stage) async {
        await stage.tapText('Redact');
        await stage.tapText('Find');
        await stage.tap(find.byType(TextField));
      },
    ),
    'words in the page': (
      'report',
      (stage) async {
        await stage.tapText('Edit');
        await stage.settle();
        for (var i = 0; i < 2; i++) {
          await stage.tester.tapAt(const Offset(200, 250));
          await stage.settle(900);
        }
      },
    ),
    'a field far down a form': (
      'claim',
      (stage) async {
        await stage.tapText('Fill & sign');
        await stage.tapText('Next field');
        for (var i = 0; i < 3; i++) {
          await stage.tapTip('Next field');
        }
      },
    ),
  };

  for (final MapEntry(key: name, value: (fixture, open)) in ways.entries) {
    testWidgets('$name is seen while it is typed', (tester) async {
      final stage = await Stage.open(tester, size: side);
      await stage.openDocument(stage.fixture(fixture));
      await open(stage);
      await stage.settle();
      await stage.keyboard(keyboard);
      await stage.type('Maya');
      await stage.settle();
      await stage.shot('typing/$name');

      final field = tester.getRect(find.byType(EditableText));
      final free = Rect.fromLTRB(
        0,
        tester.view.padding.top / tester.view.devicePixelRatio,
        side.width,
        side.height - keyboard,
      );
      expect(free.contains(field.topLeft) && free.contains(field.bottomLeft), isTrue, reason: '$field is not in $free');
      // The start of the line, where the words are. The dock and the sheet's button must not lie over it.
      final words = field.centerLeft + const Offset(12, 0);
      for (final button in tester.widgetList(find.byType(DockButton).hitTestable())) {
        expect(tester.getRect(find.byWidget(button)).contains(words), isFalse, reason: 'A button lies over the words');
      }
      expect(tester.takeException(), isNull);
      await stage.keyboard(0);
    }, variant: const TargetPlatformVariant({TargetPlatform.android}));
  }

  testWidgets('a typed signature can be seen and used above a keyboard', (tester) async {
    final stage = await Stage.open(tester, size: side);
    await stage.openDocument(stage.fixture('report'));
    await ways['a signature']!.$2(stage);
    await stage.keyboard(keyboard);
    await stage.type('Maya Lindqvist');
    await stage.settle();
    final shown = tester.getRect(find.text('Maya Lindqvist').at(1));
    expect(shown.bottom, lessThan(side.height - keyboard));
    expect(find.text('Use signature').hitTestable(), findsOneWidget);
    await stage.keyboard(0);
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));
}
