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

import 'stage.dart';

void main() {
  LiveTestWidgetsFlutterBinding().framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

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

  testWidgets('a picture at the lower edge comes into view, with the page going on below it', (tester) async {
    final stage = await Stage.open(tester, size: const Size(900, 700));
    await stage.openDocument(stage.fixture('letter'));
    await stage.tapText('Edit');
    await settled(stage);
    final v = viewerOf(tester);
    // Until only the top of the picture is in sight, clear of the dock.
    v.moves.rise(partBox(tester, (p) => p.picture != null).top - 640);
    await stage.settle();
    final before = partBox(tester, (p) => p.picture != null);
    expect(before.bottom, greaterThan(700));
    await tester.tapAt(before.topLeft + const Offset(20, 20));
    await settled(stage);
    expect(partBox(tester, (p) => p.picture != null).bottom, lessThan(620));
    expect(v.lift.value, 0);
    await stage.shot('edit_low_picture');
  });

  testWidgets('changes text and pictures on a phone, and undoes it all', (tester) async {
    final stage = await Stage.open(tester);
    await stage.openDocument(stage.fixture('letter', as: 'Boat quote'));
    await stage.tapText('Edit');
    await stage.settle();
    expect(find.text('Tap text or a picture to edit it'), findsOneWidget);
    await stage.shot('edit_start');

    // Text: pick, type, land.
    await tester.tapAt(textBox(tester, 'Thank you').center);
    await stage.settle();
    await stage.shot('edit_picked');
    expect(find.text('Tap text or a picture to edit it'), findsNothing);
    // A second tap types right where it lands.
    await tester.tapAt(textBox(tester, 'Thank you').topLeft + const Offset(1, 3));
    await stage.settle();
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.selection.extentOffset, 0);
    await stage.shot('edit_typing_before');
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, startsWith('Thank you for bringing the skiff in on Monday.'));
    await stage.type(field.controller!.text.replaceFirst('skiff', 'little blue skiff'));
    await stage.shot('edit_typing');
    expect(find.text('Save'), findsOneWidget);
    expect(find.byTooltip('Bold'), findsNothing);
    await stage.tapText('Done');
    await settled(stage);
    expect(find.byType(TextField), findsNothing);
    // A correction is done with that. One more leads back to reading.
    expect(viewerOf(tester).edit.picked, isNull);
    await stage.shot('edit_typed');

    // Style it.
    await tester.tapAt(textBox(tester, 'Thank you').center);
    await stage.settle();
    expect(viewerOf(tester).edit.picked?.text?.text, contains('little blue skiff'));
    await stage.tapText('Style');
    await stage.shot('edit_style');
    await stage.tap(find.byTooltip('Bold'));
    await settled(stage);
    expect(viewerOf(tester).edit.picked?.text?.look.bold, isTrue);
    await stage.shot('edit_bold');
    await stage.tapText('Deselect');

    // Holding picks several, to move or delete together.
    final before = viewerOf(tester).edit.partsOn(1)!.texts.length;
    await tester.longPressAt(textBox(tester, 'Total due').center);
    await stage.settle();
    await tester.longPressAt(textBox(tester, 'Thank you').center);
    await stage.settle();
    expect(find.text('2 selected. Drag one to move all.'), findsOneWidget);
    await stage.shot('edit_several');
    await stage.tapText('Delete');
    await settled(stage);
    expect(viewerOf(tester).edit.partsOn(1)!.texts.length, before - 2);
    await tester.tap(find.byTooltip(RegExp('^Undo: ')));
    await settled(stage);
    expect(viewerOf(tester).edit.partsOn(1)!.texts.length, before);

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
    expect(find.text('Tap to place the text'), findsOneWidget);
    await tester.tapAt(textBox(tester, 'Total due').bottomLeft + const Offset(4, 60));
    await stage.settle();
    await stage.type('Paid in full\nThank you!');
    await stage.shot('edit_adding');
    await stage.tapText('Done');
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
    final viewer = viewerOf(tester), edit = viewer.edit;
    Future<void> press(LogicalKeyboardKey key, {LogicalKeyboardKey? holding}) async {
      if (holding != null) await tester.sendKeyDownEvent(holding);
      await tester.sendKeyEvent(key);
      if (holding != null) await tester.sendKeyUpEvent(holding);
      await stage.settle();
    }

    Future<void> click(Offset at, {int buttons = kPrimaryButton}) async {
      await tester.tapAt(at, kind: PointerDeviceKind.mouse, buttons: buttons);
      await stage.settle();
    }

    // One click types where it lands.
    await click(textBox(tester, 'Riverside Boat Repair').centerLeft + const Offset(1, 0));
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.selection.extentOffset, 0);
    await stage.shot('edit_desktop_typing');
    await stage.type('Riverside Boats');
    // Another click goes on elsewhere, and so does the Tab key.
    await click(textBox(tester, 'Total due').center);
    await settled(stage);
    expect(edit.partsOn(1)!.texts.map((t) => t.text), contains('Riverside Boats'));
    expect(edit.typing?.text, startsWith('Total due'));
    await press(LogicalKeyboardKey.tab, holding: LogicalKeyboardKey.shift);
    expect(edit.typing?.text, isNot(startsWith('Total due')));
    await press(LogicalKeyboardKey.escape);
    expect(edit.typing, isNull);
    expect(edit.picked, isNotNull);
    await press(LogicalKeyboardKey.escape);
    expect(edit.picks, isEmpty);
    await stage.shot('edit_desktop');
    // Tab leads to the first text without a click, and Enter into its words.
    await press(LogicalKeyboardKey.tab);
    expect(edit.picks, hasLength(1));
    final first = edit.picks.single;
    await press(LogicalKeyboardKey.enter);
    expect(edit.typing?.text, first.text?.text);
    await press(LogicalKeyboardKey.escape);
    await press(LogicalKeyboardKey.escape);

    // Several at once, by the keys everyone knows. Arrows move them, and all of that is one step back.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shift);
    await click(textBox(tester, 'Riverside Boats').center);
    await click(textBox(tester, 'Total due').center);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shift);
    expect(edit.picks.length, 2);
    final title = edit.picks.first.rect;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await stage.shot('edit_desktop_nudged');
    await settled(stage);
    expect(title.top - edit.picks.first.rect.top, closeTo(2, 0.1));
    await press(LogicalKeyboardKey.keyZ, holding: LogicalKeyboardKey.control);
    await settled(stage);
    expect(textBox(tester, 'Riverside Boats').top, greaterThan(0));
    expect(edit.partsOn(1)!.texts.firstWhere((t) => t.text == 'Riverside Boats').rect.top, closeTo(title.top, 0.1));

    // What a right-click offers.
    await click(textBox(tester, 'Total due').center, buttons: kSecondaryButton);
    await stage.shot('edit_desktop_menu');
    await stage.tapText('Style');
    expect(edit.picked?.text?.text, startsWith('Total due'));
    expect(find.byTooltip('Bold'), findsOneWidget);
    await press(LogicalKeyboardKey.keyI, holding: LogicalKeyboardKey.control);
    await settled(stage);
    expect(edit.picked?.text?.look.italic, isTrue);
    await stage.tapText('Deselect');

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
    expect(find.byTooltip(RegExp('^Undo: replace picture')), findsOneWidget);

    // Boxes marked for redaction stay put through edits, and through taking them back.
    viewer.redact.add([
      const RedactSpot(1, [PdfRect(72, 700, 200, 680)], words: 'Quote'),
    ]);
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await settled(stage);
    expect(find.byTooltip(RegExp('^Undo: delete picture')), findsOneWidget);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.control);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.control);
    await settled(stage);
    expect(viewer.edit.partsOn(1)!.pictures.length, 3);
    expect(viewer.redact.spots.length, 1);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('goes from held words to typing in them', (tester) async {
    final stage = await Stage.open(tester);
    await stage.openDocument(stage.fixture('letter', as: 'Boat quote'));
    await stage.tapText('Edit');
    await settled(stage);
    final at = textBox(tester, 'Thank you').topLeft + const Offset(20, 6);
    await stage.tapText('Done');
    await tester.longPressAt(at);
    await stage.settle();
    await stage.tapText('Edit');
    await settled(stage);
    expect(viewerOf(tester).edit.typing?.text, startsWith('Thank you'));
    // The word that was held is still selected, so typing replaces it.
    final field = tester.widget<EditableText>(find.byType(EditableText)).controller;
    expect(field.selection.textInside(field.text), 'Thank');
    await stage.shot('edit_from_words');
    // Nothing was changed, so there is nothing to save or undo. The word was all it was for, so editing is over too.
    await stage.tapText('Done');
    await settled(stage);
    expect(find.text('Save'), findsNothing);
    expect(viewerOf(tester).mode, ViewerMode.read);
  });

  testWidgets('says so if no words can be made out on a scan', (tester) async {
    final stage = await Stage.open(tester, reader: const BlindReader());
    await stage.openDocument(stage.fixture('scan', as: 'Old letter'));
    await stage.tapText('Edit');
    await settled(stage);
    expect(find.textContaining('No text was recognized'), findsOneWidget);
    await tester.tapAt(const Offset(200, 400));
    await settled(stage);
    expect(viewerOf(tester).edit.picks, isEmpty);
    await stage.shot('edit_scan');
  });
}
