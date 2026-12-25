import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../site/scenes.dart';

/// Google Play's pictures for screens larger than a phone: the app as it is, without words around it, in the exact
/// shapes that the Play Console asks for.
///
///     SHOTS=1 SCALE=2 flutter test tool/store/play_test.dart
void main() {
  LiveTestWidgetsFlutterBinding().framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  const small = Size(603, 1072), wide = Size(1280, 720);
  const unfolded = Size(832, 832), unfoldedWide = Size(960, 720), folded = Size(480, 768);
  for (final (device, scenes) in [
    ('tablet-7', [(small, _read), (small, _edit), (small, _mark), (small, _redact), (small, _fill), (small, _pages)]),
    ('tablet-10', [(wide, _read), (wide, _edit), (wide, _mark), (wide, _redact), (wide, _fill)]),
    ('foldable', [(unfolded, _read), (unfoldedWide, _mark), (folded, _fill), (unfolded, _pages), (unfolded, _redact)]),
  ]) {
    for (final (i, (size, play)) in scenes.indexed) {
      testWidgets('$device ${i + 1}', (tester) async {
        final s = Scene(await Stage.open(tester, size: size), ThemeMode.light, size.width > 1000);
        final name = await play(s);
        await s.stage.shot('store_$device-${i + 1}-$name');
      });
    }
  }
}

Future<String> _read(Scene s) async {
  await s.open('guide', 'Slow rivers');
  final size = s.tester.getSize(find.byType(MaterialApp));
  if (size.aspectRatio >= 1) {
    await s.stage.tapText('View');
    await s.stage.tapText('Two pages');
    await s.tester.tapAt(const Offset(40, 400));
    await s.stage.settle();
    s.viewer.moves.goTo(2, fit: true);
  }
  await s.stage.settle(1200);
  return 'read';
}

Future<String> _edit(Scene s) async {
  await s.open('letter', 'Boat quote');
  final at = (await s.places(['The patch']))['The patch']!.center;
  await s.stage.tapText('Edit');
  await s.stage.settle(1200);
  await s.tester.tapAt(at);
  await s.stage.settle(900);
  return 'edit';
}

Future<String> _mark(Scene s) async {
  await s.open('letter', 'Boat quote');
  final at = await s.places([r'$1,055', 'The patch']), patch = at['The patch']!;
  await s.stage.tapText('Annotate');
  await s.stage.tapText('Highlight');
  await s.draw([patch.topLeft + const Offset(2, 5), patch.topRight + const Offset(-4, 5)]);
  await s.stage.tapText('Draw');
  await s.circle(at[r'$1,055']!.inflate(9));
  return 'mark';
}

Future<String> _redact(Scene s) async {
  await s.open('rental', 'Rental application');
  await s.redact();
  await s.stage.tapText('Find');
  await s.stage.waitFor(find.textContaining('Email addresses'));
  return 'redact';
}

Future<String> _fill(Scene s) async {
  await s.open('signup', 'Autumn river trip');
  await s.stage.tapText('Fill & sign');
  await s.stage.tapText('Next field');
  for (final answer in ['Maya Lindqvist', '(415) 555-0132', 'maya.lindqvist@example.com', '04/12/1986']) {
    await s.stage.type(answer);
    await s.stage.tapTip('Next field');
  }
  await s.stage.type('2');
  if (!s.wide) s.viewer.moves.goTo(1, fit: true);
  await s.stage.settle(900);
  return 'fill';
}

Future<String> _pages(Scene s) async {
  await s.open('guide', 'Slow rivers');
  await s.stage.tapTip('More');
  await s.stage.tapText('Organize pages');
  await s.stage.settle(900);
  return 'pages';
}
