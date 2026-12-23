import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paddlefish/core/text_reader.dart';
import 'package:paddlefish/features/edit/edit_model.dart';
import 'package:paddlefish/features/viewer/page_spot.dart';
import 'package:paddlefish/features/viewer/viewer_model.dart';
import 'package:path/path.dart' as p;

import '../../test/screens/stage.dart';

export '../../test/screens/stage.dart' show Stage, desktop, phone, viewerOf;

final _live = LiveTestWidgetsFlutterBinding()..framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

/// The website shows every screen in light and dark. Each scene therefore runs twice, and saves `site_<theme>_<name>`.
void scene(String name, Future<void> Function(Scene) play, {Size size = phone, Future<TextReader> Function()? reader}) {
  _live;
  final wide = size.width >= 600;
  for (final theme in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets(
      '$name, ${theme.name}',
      variant: TargetPlatformVariant.only(wide ? TargetPlatform.windows : TargetPlatform.android),
      (tester) async => play(
        Scene(
          await Stage.open(tester, size: size, theme: theme, reader: await reader?.call() ?? const TextReader()),
          theme,
          wide,
        ),
      ),
    );
  }
}

class Scene {
  Scene(this.stage, this.theme, this.wide);
  final Stage stage;
  final ThemeMode theme;
  final bool wide;
  WidgetTester get tester => stage.tester;
  ViewerModel get viewer => viewerOf(tester);

  Future<void> shot(String name) => stage.shot('site_${theme.name}_$name');

  Future<void> open(String name, String title) => stage.openDocument(document(name, title));

  String document(String name, String title) => switch (name) {
    'guide' ||
    'rental' ||
    'signup' => File('tool/store/documents/$name.pdf').copySync(p.join(stage.root.path, '$title.pdf')).path,
    _ => stage.fixture(name, as: title),
  };

  /// Where a text on [page] is in the window. Looks it up in Edit, which knows, and goes back.
  Future<Map<String, Rect>> places(List<String> starts, {int page = 1}) async {
    final before = viewer.mode;
    viewer.enter(ViewerMode.edit);
    await stage.settle(1200);
    final spot = PageSpot.of(viewer.pdf, page)!, texts = viewer.edit.partsOn(page)!.texts;
    final found = {
      for (final start in starts)
        start: () {
          final box = spot.box(EditPart(page, text: texts.firstWhere((t) => t.text.startsWith(start))).rect);
          return Rect.fromPoints(viewer.pdf.localToGlobal(box.topLeft)!, viewer.pdf.localToGlobal(box.bottomRight)!);
        }(),
    };
    viewer.enter(before);
    await stage.settle();
    return found;
  }

  Future<void> draw(List<Offset> path) async {
    final hand = await tester.startGesture(path.first, kind: wide ? PointerDeviceKind.mouse : PointerDeviceKind.touch);
    for (var i = 1; i < path.length; i++) {
      for (var t = 1; t <= 8; t++) {
        await hand.moveTo(Offset.lerp(path[i - 1], path[i], t / 8)!);
        await tester.pump(const Duration(milliseconds: 16));
      }
    }
    await hand.up();
    await stage.settle(900);
  }

  /// Around [box] the way a person does it: a little open, a little crooked.
  Future<void> circle(Rect box) => draw([
    for (final (x, y) in [
      (0.1, 0.5),
      (0.3, 0.0),
      (0.8, 0.02),
      (1.0, 0.5),
      (0.75, 1.0),
      (0.25, 0.98),
      (0.02, 0.6),
      (0.2, 0.05),
    ])
      Offset(box.left + box.width * x, box.top + box.height * y),
  ]);

  /// With Ctrl held.
  Future<void> key(LogicalKeyboardKey key) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(key);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await stage.settle(900);
  }

  Future<void> redact() async {
    if (wide) return stage.tapText('Redact');
    await stage.tapTip('More');
    await stage.tapText('Redact');
  }
}
