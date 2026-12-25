import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paddlefish/core/settings.dart';
import 'package:paddlefish/engine/engine.dart';
import 'package:paddlefish/features/redact/redact_model.dart';
import 'package:paddlefish/features/viewer/viewer_model.dart';
import 'package:paddlefish/ui/dock.dart';

import 'stage.dart';

/// Things stay where they are, and do what people expect of them.
void main() {
  LiveTestWidgetsFlutterBinding().framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  const windows = TargetPlatformVariant({TargetPlatform.windows});

  Future<void> swipe(Stage stage, Offset from, Offset by) async {
    final finger = await stage.tester.startGesture(from);
    for (var t = 1; t <= 6; t++) {
      await finger.moveTo(from + by * (t / 6));
      await stage.tester.pump(const Duration(milliseconds: 16));
    }
    await finger.up();
    await stage.settle(600);
  }

  Future<void> press(Stage stage, LogicalKeyboardKey key, {bool ctrl = false}) async {
    if (ctrl) await stage.tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await stage.tester.sendKeyEvent(key);
    if (ctrl) await stage.tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await stage.settle(500);
  }

  testWidgets('save, undo and the menu keep their places while marking', (tester) async {
    final stage = await Stage.open(tester);
    await stage.openDocument(stage.fixture('report'));
    await stage.tapText('Mark up');
    List<Offset> places() => [
      for (final icon in [Icons.undo_rounded, Icons.redo_rounded, Icons.more_vert_rounded])
        tester.getCenter(find.byIcon(icon)),
    ];
    final before = places();
    await stage.tapText('Draw');
    await swipe(stage, const Offset(80, 480), const Offset(120, 40));
    expect(find.text('Save'), findsOneWidget);
    expect(places(), before);
    final save = tester.getCenter(find.text('Save'));
    await swipe(stage, const Offset(80, 400), const Offset(120, 40));
    expect(tester.getCenter(find.text('Save')), save);
    await stage.shot('steady_bar');
  });

  testWidgets('a slip of the finger beside the words highlights nothing', (tester) async {
    final stage = await Stage.open(tester);
    await stage.openDocument(stage.fixture('report'));
    await stage.tapText('Mark up');
    await stage.tapText('Highlight');
    await swipe(stage, const Offset(150, 470), const Offset(9, 2));
    expect(viewerOf(tester).session.marksOn(1), isEmpty);
    expect(viewerOf(tester).canUndo, isFalse);
  });

  testWidgets('a box shows beforehand which answers go with it', (tester) async {
    final stage = await Stage.open(tester);
    await stage.openDocument(stage.fixture('form'));
    final viewer = viewerOf(tester), field = viewer.session.fields.firstWhere((f) => f.name == 'email');
    await stage.tapTip('More');
    await stage.tapText('Redact');
    final r = field.rect;
    viewer.redact.add([
      RedactSpot(1, [PdfRect(r.left, r.top, r.left + r.width / 4, r.bottom)], words: 'zoe'),
    ]);
    await stage.settle();
    await stage.shot('steady_caught');
    expect(viewer.redact.caught.toList(), [(1, r)]);
  });

  testWidgets('the whole page means the one that fills the screen', (tester) async {
    final stage = await Stage.open(tester);
    await stage.openDocument(stage.fixture('report'));
    final viewer = viewerOf(tester);
    // The foot of the first page is still at the top.
    await swipe(stage, const Offset(200, 600), const Offset(0, -330));
    viewer.enter(ViewerMode.redact);
    await stage.settle();
    expect(viewer.moves.largest, 2);
    await stage.tapText('Page');
    expect(viewer.redact.spots.single.page, 2);
  });

  testWidgets('one damaged file does not keep the others out', (tester) async {
    final stage = await Stage.open(tester);
    final broken = File('${stage.root.path}/Broken.pdf')..writeAsStringSync('This is not a PDF.');
    stage.files.nextPick = [stage.fixture('form', as: 'Sign-up'), broken.path];
    await stage.tapText('Create PDF');
    await stage.tapText('Combine files');
    await stage.waitFor(find.text('One file cannot be added'));
    await stage.shot('steady_broken');
    expect(find.textContaining('Broken'), findsWidgets);
    await stage.tapText('OK');
    expect(find.text('Sign-up'), findsOneWidget);
    expect(find.text('Broken'), findsNothing);
  });

  testWidgets('F6 goes around the bars, and zooming has even stops', variant: windows, (tester) async {
    final stage = await Stage.open(tester, size: desktop);
    await stage.openDocument(stage.fixture('report'));
    bool isIn<T extends Widget>() =>
        FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<T>() != null;
    await press(stage, LogicalKeyboardKey.f6);
    expect(isIn<Dock>(), isTrue);
    await press(stage, LogicalKeyboardKey.f6);
    expect((isIn<Dock>(), isIn<IconButton>()), (false, true));
    await press(stage, LogicalKeyboardKey.f6);
    expect(isIn<IconButton>(), isFalse);

    final moves = viewerOf(tester).moves;
    await press(stage, LogicalKeyboardKey.equal, ctrl: true);
    for (final stop in [1.5, 1.75, 2.0, 2.5]) {
      while (moves.scale < stop * 0.99) {
        await press(stage, LogicalKeyboardKey.equal, ctrl: true);
      }
      expect(moves.scale, closeTo(stop, 0.01));
    }
    await press(stage, LogicalKeyboardKey.minus, ctrl: true);
    expect(moves.scale, closeTo(2, 0.01));
  });

  testWidgets('a sheet turns dark with the pages behind it', (tester) async {
    final stage = await Stage.open(tester);
    await stage.openDocument(stage.fixture('report'));
    await stage.tapText('View');
    Brightness look() => Theme.of(tester.element(find.text('Night'))).brightness;
    expect(look(), Brightness.light);
    await stage.tapText('Night');
    expect(stage.services.settings.tone, PageTone.night);
    expect(look(), Brightness.dark);
    await stage.shot('steady_sheet_night');
  });
}
