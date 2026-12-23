import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:paddlefish/engine/engine.dart';
import 'package:paddlefish/features/edit/edit_model.dart';
import 'package:paddlefish/features/redact/redact_model.dart';
import 'package:paddlefish/features/viewer/page_spot.dart';
import 'package:paddlefish/features/viewer/viewer_model.dart';
import 'package:paddlefish/features/viewer/viewer_screen.dart';

import 'stage.dart';

void main() {
  LiveTestWidgetsFlutterBinding().framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  ViewerModel viewerOf(WidgetTester tester) => tester
      .widget<ViewerScope>(find.ancestor(of: find.byType(ViewerScreen), matching: find.byType(ViewerScope)))
      .notifier!;

  /// Where a point of the pages is in the window.
  Offset inWindow(WidgetTester tester, Offset at) {
    final v = viewerOf(tester);
    return v.pdf.localToGlobal(at)!;
  }

  Rect partBox(WidgetTester tester, bool Function(EditPart) test) {
    final v = viewerOf(tester), spot = PageSpot.of(v.pdf, 1)!, parts = v.edit.partsOn(1)!;
    final part = [
      for (final t in parts.texts) EditPart(1, text: t),
      for (final p in parts.pictures) EditPart(1, picture: p),
    ].firstWhere(test);
    final box = spot.box(part.rect);
    return Rect.fromPoints(inWindow(tester, box.topLeft), inWindow(tester, box.bottomRight));
  }

  Rect textBox(WidgetTester tester, String start) => partBox(tester, (p) => p.text?.text.startsWith(start) ?? false);

  Future<void> settled(Stage stage) async {
    await stage.settle(200);
    for (var i = 0; i < 100 && viewerOf(stage.tester).edit.isBusy; i++) {
      await stage.settle(50);
    }
    await stage.settle(1200);
  }

  testWidgets('changes text and pictures on a phone, and undoes it all', (tester) async {
    final stage = await Stage.open(tester);
    await stage.openDocument(stage.fixture('letter', as: 'Boat quote'));
    await stage.tapTip('More');
    await stage.tapText('Edit text and pictures');
    await stage.settle();
    expect(find.text('Tap text or a picture to change it.'), findsOneWidget);
    await stage.shot('edit_start');

    // Text: pick, type, land.
    await tester.tapAt(textBox(tester, 'Thank you').center);
    await stage.settle();
    await stage.shot('edit_picked');
    await stage.tapText('Edit');
    await stage.shot('edit_typing_before');
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, startsWith('Thank you for bringing the skiff in on Monday.'));
    await stage.type(field.controller!.text.replaceFirst('skiff', 'little blue skiff'));
    await stage.shot('edit_typing');
    await stage.tapText('Done');
    await settled(stage);
    expect(find.byType(TextField), findsNothing);
    expect(viewerOf(tester).edit.picked?.text?.text, contains('little blue skiff'));
    await stage.shot('edit_typed');

    // Style it.
    await stage.tapText('Style');
    await stage.shot('edit_style');
    await stage.tap(find.byTooltip('Bold'));
    await settled(stage);
    expect(viewerOf(tester).edit.picked?.text?.look.bold, isTrue);
    await stage.shot('edit_bold');
    await stage.tapText('Done');

    // Move a picture and turn it.
    final boat = partBox(tester, (p) => p.picture != null);
    await tester.tapAt(boat.center);
    await stage.settle();
    expect(find.text('Rotate'), findsOneWidget);
    final drag = await tester.startGesture(boat.center);
    for (var i = 0; i < 10; i++) {
      await drag.moveBy(const Offset(2, 6));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await stage.shot('edit_dragging');
    await drag.up();
    await settled(stage);
    await stage.shot('edit_moved');
    final moved = partBox(tester, (p) => p.picture != null && p.rect == viewerOf(tester).edit.picked?.rect);
    expect((moved.center - boat.center).dy, closeTo(60, 24));
    await stage.tapText('Rotate');
    await settled(stage);
    await stage.tapText('Delete');
    await settled(stage);
    expect(viewerOf(tester).edit.partsOn(1)!.pictures.length, 1);

    // New text.
    await stage.tapText('Add text');
    expect(find.text('Tap where the text should start.'), findsOneWidget);
    await tester.tapAt(textBox(tester, 'Total due').bottomLeft + const Offset(4, 60));
    await stage.settle();
    await stage.type('Paid in full\nThank you!');
    await stage.shot('edit_adding');
    await stage.tapText('Add');
    await settled(stage);
    expect(viewerOf(tester).edit.picked?.text?.text, 'Paid in full\nThank you!');
    await stage.shot('edit_added');

    // Everything can be taken back.
    final undo = find.byTooltip(RegExp('^Undo: '));
    while (undo.evaluate().isNotEmpty) {
      await tester.tap(undo);
      await settled(stage);
    }
    expect(viewerOf(tester).edit.partsOn(1)!.pictures.length, 2);
    expect(viewerOf(tester).edit.partsOn(1)!.texts.map((t) => t.text), isNot(contains(contains('little blue'))));
    await stage.shot('edit_undone');
  });

  testWidgets('works with a mouse and keyboard on a wide screen', (tester) async {
    final stage = await Stage.open(tester, size: desktop, theme: ThemeMode.dark);
    await stage.openDocument(stage.fixture('letter', as: 'Boat quote'));
    await stage.tapText('Edit');
    await stage.settle();
    await tester.tapAt(textBox(tester, 'Riverside Boat Repair').center, kind: PointerDeviceKind.mouse);
    await stage.settle();
    await tester.tapAt(textBox(tester, 'Riverside Boat Repair').center, kind: PointerDeviceKind.mouse);
    await stage.settle();
    expect(find.byType(TextField), findsOneWidget);
    await stage.shot('edit_desktop_typing');
    await stage.type('Riverside Boats');
    await stage.tapText('Done');
    await settled(stage);
    expect(viewerOf(tester).edit.picked?.text?.text, 'Riverside Boats');
    await stage.shot('edit_desktop');
    await stage.tapText('Done');

    // A picture from this device, placed, then swapped for another.
    final photo = File('${stage.root.path}/photo.png')
      ..writeAsBytesSync(img.encodePng(img.Image(width: 300, height: 200)..clear(img.ColorRgb8(224, 123, 26))));
    stage.files.nextPick = [photo.path];
    await stage.tapText('Add picture');
    await settled(stage);
    expect(viewerOf(tester).edit.picked?.picture, isNotNull);
    await stage.shot('edit_desktop_picture');
    final placed = viewerOf(tester).edit.picked!.rect;
    await tester.dragFrom(
      partBox(tester, (p) => p.rect == placed).bottomRight + const Offset(4, 4),
      const Offset(60, 40),
      kind: PointerDeviceKind.mouse,
    );
    await settled(stage);
    final sized = viewerOf(tester).edit.picked!.rect;
    expect(sized.width, greaterThan(placed.width + 20));
    expect(sized.width / sized.height, closeTo(1.5, 0.02));
    await stage.tapText('Replace');
    await settled(stage);
    expect(find.byTooltip('Undo: replace picture'), findsOneWidget);

    // Boxes marked for redaction stay put through edits, and through taking them back.
    final viewer = viewerOf(tester);
    viewer.redact.add([
      const RedactSpot(1, [PdfRect(72, 700, 200, 680)], words: 'Quote'),
    ]);
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await settled(stage);
    expect(find.byTooltip('Undo: delete picture'), findsOneWidget);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.control);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.control);
    await settled(stage);
    expect(viewer.edit.partsOn(1)!.pictures.length, 3);
    expect(viewer.redact.spots.length, 1);
  });
}
