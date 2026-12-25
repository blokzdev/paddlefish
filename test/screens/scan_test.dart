import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:paddlefish/engine/engine.dart';
import 'package:paddlefish/features/document/session.dart';
import 'package:paddlefish/ui/dock.dart';
import 'package:paddlefish/ui/file_name.dart';
import 'package:pdfrx_engine/pdfrx_engine.dart';

import '../engine/support.dart';
import 'stage.dart';

void main() {
  LiveTestWidgetsFlutterBinding().framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  Future<String> textOf(String path, [int page = 1]) async {
    final doc = await PdfDocument.openFile(path);
    final text = (await doc.pages[page - 1].loadStructuredText()).fullText;
    await doc.dispose();
    return text;
  }

  /// The page that is shown is finished.
  final ready = find.byWidgetPredicate(
    (w) => w is DockButton && w.label == 'Corners' && w.onPressed != null,
    description: 'a finished page',
  );

  Finder called(String label) =>
      find.byWidgetPredicate((w) => w is Semantics && w.properties.label == label, description: label);

  testWidgets('a scan is read when a search comes up empty, and can then be redacted', (tester) async {
    await startEngine();
    final real = await PdfDocument.openFile('test/fixtures/report.pdf');
    final scan = await scanOf(real, 2);
    final stage = await Stage.open(tester, reader: StageReader(real));
    final path = File(scan).copySync('${stage.root.path}/Old letter.pdf').path;
    await stage.openDocument(path);
    await stage.tapTip('Search in document');
    await stage.type('lindqvist');
    await stage.waitFor(find.text('Recognize text'));
    expect(find.text('No matches'), findsOneWidget);
    await stage.shot('scan_offer');
    await tester.tap(find.text('Recognize text'));
    await stage.waitFor(find.text('Recognizing text'));
    await stage.shot('scan_reading');
    await stage.waitFor(find.textContaining('Text recognized on'));
    await stage.waitFor(find.textContaining('1 of'));
    await stage.shot('scan_found');
    await stage.tapTip('Close search');

    await stage.tapTip('More');
    await stage.tapText('Redact');
    await stage.tapText('Find');
    await stage.waitFor(find.textContaining('Email addresses'));
    expect(find.textContaining('no searchable text'), findsNothing);
    await stage.tap(find.textContaining('Mark ').last);
    await stage.shot('scan_marked');

    // The boxes go first, then what was read, all of it in one step.
    await stage.tapTip('Undo: marking');
    await stage.tapTip('Undo: recognize text');
    await stage.settle(1500);
    await stage.tapText('Find');
    await stage.waitFor(find.text('Recognize text'));
    await stage.shot('scan_find');
    await tester.tap(find.text('Recognize text'));
    await stage.waitFor(find.textContaining('Email addresses'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('paper becomes a searchable PDF', (tester) async {
    await startEngine();
    final real = await PdfDocument.openFile('test/fixtures/report.pdf');
    await scanOf(real, 2);
    final stage = await Stage.open(
      tester,
      reader: StageReader(real),
      nextScan: ['build/shots/engine/read-source-1.png', 'build/shots/engine/read-source-2.png'],
    );
    await stage.tapText('Create PDF');
    await stage.shot('scan_make');
    await stage.tapText('Scan paper');
    // It opens right away, under what it seems to be about, and is safe before anyone has saved it.
    await stage.waitFor(find.byTooltip('Back'));
    await stage.settle(900);
    await stage.shot('scan_fresh');
    expect(viewerOf(tester).session.source.title, startsWith('Chapter 1'));
    final kept = RecoveredDocument.all(stage.services.folders).single;
    expect(kept.source.isNew, isTrue);
    expect(await textOf(kept.file.path), contains('Maya Lindqvist'));
    expect(stage.services.library.entries, isEmpty);
    // Leaving asks, and backing out of the question or of saving loses nothing.
    await stage.tapTip('Back');
    expect(find.text('Save new PDF?'), findsOneWidget);
    await stage.shot('scan_leave');
    await stage.tapText('Save');
    expect(find.byTooltip('Back'), findsWidgets);
    stage.files.nextSave = '${stage.root.path}/Scan.pdf';
    await stage.tapText('Save');
    await stage.settle();
    await stage.shot('scan_saved');
    expect(stage.files.suggested, matches(r'^Chapter 1.* \d{4}-\d\d-\d\d\.pdf$'));
    expect(find.text('Save'), findsNothing);
    expect(stage.services.library.entries.single.source.name, 'Scan.pdf');
    expect(RecoveredDocument.all(stage.services.folders), isEmpty);
    expect(await textOf(stage.files.nextSave!), contains('Maya Lindqvist'));
    expect(await textOf(stage.files.nextSave!, 2), isNotEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('pages that were scanned are kept until there is a PDF of them', (tester) async {
    await startEngine();
    final real = await PdfDocument.openFile('test/fixtures/report.pdf');
    await scanOf(real, 2);
    // Android closed the app behind the camera, and started it again with what came of it.
    final stage = await Stage.open(
      tester,
      reader: StageReader(real),
      nextScan: ['test/fixtures/report.pdf'],
      before: (folders) {
        for (final n in [1, 2]) {
          File('build/shots/engine/read-source-$n.png').copySync('${folders.scans}/1766000000000-000$n.jpg');
        }
      },
    );
    await stage.shot('scan_kept');
    await tester.tap(find.text('Continue'));
    await stage.waitFor(find.byTooltip('Back'));
    await stage.settle(900);
    final kept = RecoveredDocument.all(stage.services.folders).single;
    expect(await textOf(kept.file.path), contains('Maya Lindqvist'));
    expect(await textOf(kept.file.path, 2), isNotEmpty);
    await stage.tapTip('Back');
    await stage.tapText('Discard');
    await stage.settle();
    expect(find.textContaining('scanned page'), findsNothing);

    // Something that no PDF can be made of isn't lost either, and can be thrown away.
    await stage.tapText('Create PDF');
    await stage.tapText('Scan paper');
    await stage.waitFor(find.textContaining('could not be read'));
    await stage.waitFor(find.text('1 scanned page was not saved'));
    await tester.tap(find.text('Discard'));
    await stage.waitFor(find.text('Discard this page?'));
    await tester.tap(find.text('Discard').last);
    await stage.settle();
    expect(find.textContaining('was not saved'), findsNothing);
    expect(Directory(stage.services.folders.scans).listSync(), isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('without a scanner, the camera app and photos do', (tester) async {
    await startEngine();
    final real = await PdfDocument.openFile('test/fixtures/report.pdf');
    await scanOf(real, 2);
    final stage = await Stage.open(tester, reader: StageReader(real), nextScan: const []);
    final photos = [
      for (final n in [1, 2]) photoOfPaper('build/shots/engine/read-source-$n.png', '${stage.root.path}/IMG_$n.jpg'),
    ];
    final folder = Directory(stage.services.folders.photos);
    // Backing out of the camera leaves a page that says what it is for.
    stage.files.noScanner = "Google's scanner isn't ready on this device.";
    await stage.tapText('Create PDF');
    await stage.tapText('Scan paper');
    await stage.waitFor(find.text('One photo for each page'));
    await stage.shot('paper_none');
    stage.files.nextPhoto = photos.first.path;
    await stage.tapText('Take a photo');
    await stage.waitFor(called('Page 1 of 1'));
    // The photo is there to look at while the page is made of it.
    expect(tester.getSize(find.byType(InteractiveViewer)).width, phone.width);
    await stage.waitFor(ready);
    await stage.settle();
    await stage.shot('paper_one');
    expect(find.text('Edges not detected'), findsNothing);

    // More of them, from the camera or from files.
    stage.files.nextPick = [photos.last.path];
    await stage.tapTip('Add pictures');
    await stage.waitFor(called('Page 2 of 2'));
    await stage.waitFor(ready);
    await stage.settle();
    await stage.shot('paper_two');

    // The corners can be pulled to where they belong.
    await stage.tapText('Corners');
    await stage.waitFor(find.text('Automatic'));
    await stage.settle();
    await stage.shot('paper_corners');
    final photo = tester.getRect(called('The photo, with a frame around the paper'));
    final finger = await tester.startGesture(photo.topLeft + Offset(photo.width * 0.2, photo.height * 0.12));
    await finger.moveBy(const Offset(-20, 30));
    await stage.settle(200);
    await stage.shot('paper_glass');
    await finger.up();
    await stage.tapText('Automatic');
    await stage.tapText('Done');

    // A page can be turned, left as it was photographed, taken again and removed, and that can be taken back.
    await stage.tapText('Rotate');
    await stage.tapText('Clean');
    await stage.waitFor(ready);
    await stage.settle();
    await stage.shot('paper_turned');
    for (var i = 0; i < 3; i++) {
      await stage.tapText('Rotate');
    }
    await stage.tapText('Clean');
    await stage.waitFor(ready);
    await stage.tapText('Retake');
    await stage.settle();
    await stage.waitFor(ready);
    expect(called('Page 2 of 2'), findsOneWidget);
    await stage.tapText('Remove');
    expect(called('Page 1 of 1'), findsOneWidget);
    await stage.tapText('Undo');
    expect(called('Page 2 of 2'), findsOneWidget);
    expect(folder.listSync().single, isA<Directory>());

    // Leaving asks first.
    await stage.tapTip('Back');
    await stage.waitFor(find.text('Discard these photos?'));
    await stage.tapText('Cancel');
    await stage.tapText('Create PDF');
    await stage.waitFor(find.byWidgetPredicate((w) => w is FileName && w.name.startsWith('Chapter 1')));
    await stage.settle(1500);
    await stage.shot('paper_made');
    expect(folder.listSync(), isEmpty);
    final kept = RecoveredDocument.all(stage.services.folders).single;
    expect(await textOf(kept.file.path), contains('Maya Lindqvist'));
    expect(await textOf(kept.file.path, 2), isNotEmpty);
    await stage.tapTip('Back');
    await stage.tapText('Discard');
    await stage.settle();

    // Among the pages of a document they go where the scanned ones would have gone.
    await stage.openDocument(stage.fixture('letter', as: 'A letter'));
    await stage.tapTip('More');
    await stage.tapText('Organize pages');
    await stage.settle();
    await stage.tapText('Add pages');
    await stage.tapText('Scan paper');
    await stage.waitFor(called('Page 1 of 1'));
    await stage.tapText('Add');
    await stage.waitFor(find.textContaining('1 selected'));
    await stage.shot('paper_added');
    expect(tester.takeException(), isNull);
  });

  testWidgets('photos of paper become a PDF at a computer, and are kept if the app is closed', (tester) async {
    await startEngine();
    final real = await PdfDocument.openFile('test/fixtures/report.pdf');
    await scanOf(real, 2);
    final photo = photoOfPaper('build/shots/engine/read-source-1.png', 'build/shots/engine/IMG_1.jpg');
    final stage = await Stage.open(
      tester,
      size: const Size(1280, 800),
      reader: StageReader(real),
      before: (folders) {
        final left = Directory('${folders.photos}/1766000000000000-0')..createSync();
        photo.copySync('${left.path}/0000.jpg');
      },
    );
    await stage.waitFor(find.text('1 photo of paper was not saved'));
    await stage.shot('paper_kept');
    await tester.tap(find.text('Continue'));
    await stage.waitFor(called('Page 1 of 1'));
    stage.files.nextPick = [photo.path, photo.path, stage.fixture('report', as: 'Not a picture')];
    await stage.tapTip('Add pictures');
    await stage.waitFor(find.textContaining('cannot be read'));
    await stage.settle(3000);
    expect(called('Page 2 of 3'), findsOneWidget);
    await stage.shot('paper_wide');
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await stage.settle();
    expect(called('Page 2 of 2'), findsOneWidget);

    // Whatever was done can be taken back by keyboard, and corners can be moved with it.
    Future<void> undo() async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.control);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.control);
      await stage.settle();
    }

    await undo();
    expect(called('Page 2 of 3'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
    await stage.settle();
    expect(tester.widget<RotatedBox>(find.byType(RotatedBox).first).quarterTurns, 1);
    await undo();
    expect(tester.widget<RotatedBox>(find.byType(RotatedBox).first).quarterTurns, 0);
    await stage.tapText('Corners');
    await stage.waitFor(called('Top left corner'));
    for (var i = 0; i < 6 && !Focus.of(tester.element(called('Top left corner'))).hasPrimaryFocus; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await stage.settle(100);
    }
    final before = tester.getCenter(called('Top left corner')).dy;
    for (var i = 0; i < 10; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    }
    await stage.settle(200);
    expect(tester.getCenter(called('Top left corner')).dy - before, closeTo(10, 0.01));
    await stage.shot('paper_keys');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await stage.waitFor(ready);
    await stage.settle();
    await undo();
    await stage.waitFor(ready);
    await stage.settle();
    await undo();
    expect(called('Page 1 of 1'), findsOneWidget, reason: 'the pictures were added before');
    await stage.tapTip('Back');
    await stage.waitFor(find.text('Discard this photo?'));
    await stage.tapText('Discard');
    expect(find.textContaining('kept'), findsNothing);
    expect(Directory(stage.services.folders.photos).listSync(), isEmpty);

    stage.files.nextPick = [photo.path];
    await stage.tapText('Create PDF');
    await stage.shot('paper_make');
    await stage.tapText('Photos of paper');
    await stage.waitFor(called('Page 1 of 1'));
    await stage.tapText('Create PDF');
    await stage.waitFor(find.byTooltip('Back'));
    await stage.settle(1500);
    expect(await textOf(RecoveredDocument.all(stage.services.folders).single.file.path), contains('Maya Lindqvist'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('photos of paper fit every phone, and a blurred one is pointed out', (tester) async {
    await startEngine();
    final real = await PdfDocument.openFile('test/fixtures/report.pdf');
    await scanOf(real, 1);
    final stage = await Stage.open(tester, size: const Size(320, 568), reader: _Unhurried(real), nextScan: const []);
    final sharp = photoOfPaper('build/shots/engine/read-source-1.png', '${stage.root.path}/IMG_1.jpg');
    final blurred = File('${stage.root.path}/IMG_2.jpg')
      ..writeAsBytesSync(img.encodeJpg(img.gaussianBlur(img.decodeJpg(sharp.readAsBytesSync())!, radius: 14)));
    final desk = File('${stage.root.path}/IMG_3.jpg')
      ..writeAsBytesSync(img.encodeJpg(img.Image(width: 900, height: 700)..clear(img.ColorRgb8(150, 120, 90))));
    stage.files
      ..noScanner = 'None here'
      ..nextPhoto = sharp.path
      ..nextPick = [blurred.path, desk.path];
    await stage.tapText('Create PDF');
    await stage.tapText('Scan paper');
    await stage.waitFor(called('Page 1 of 1'));
    await stage.tapTip('Add pictures');
    await stage.waitFor(called('Page 2 of 3'));
    await stage.waitFor(find.text('Blurred. Retake'));
    await stage.waitFor(called('Page 3, check this page'));
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    for (final (name, size) in const [('small', Size(320, 568)), ('side', Size(568, 320)), ('wide', Size(852, 393))]) {
      await stage.resize(size);
      await stage.shot('paper_$name');
      expect(tester.getSize(find.byType(InteractiveViewer)).height, greaterThan(120), reason: name);
      await (name == 'small' ? stage.tapText('Corners') : stage.tapTip('Corners'));
      await stage.waitFor(called('Top left corner'));
      final finger = await tester.startGesture(tester.getCenter(called('Top left corner')));
      await finger.moveBy(const Offset(12, 12));
      await stage.settle(200);
      await stage.shot('paper_${name}_corners');
      await finger.up();
      await stage.tapTip('Close');
      await stage.settle();
    }

    // A fling goes to the next page, and two taps look closely.
    await tester.fling(find.byType(InteractiveViewer), const Offset(-200, 0), 1500);
    await stage.settle();
    expect(called('Page 3 of 3'), findsOneWidget);
    expect(find.text('Edges not detected'), findsOneWidget);
    final view = find.byType(InteractiveViewer);
    await tester.tap(view);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tap(view);
    await stage.settle();
    expect(
      tester.widget<InteractiveViewer>(view).transformationController!.value.getMaxScaleOnAxis(),
      closeTo(2.5, 0.01),
    );

    await stage.resize(const Size(320, 568));
    await stage.tapText('Create PDF');
    await stage.waitFor(find.textContaining('Recognizing page'));
    await stage.shot('paper_reading');
    await stage.waitFor(find.textContaining('1 / 3'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a page without a readable word is not offered for reading again', (tester) async {
    await startEngine();
    final real = await PdfDocument.openFile('test/fixtures/report.pdf');
    final scan = await scanOf(real, 2);
    final stage = await Stage.open(tester, reader: _HalfBlind(real));
    await stage.openDocument(File(scan).copySync('${stage.root.path}/Old letter.pdf').path);
    await stage.tapTip('Search in document');
    await stage.type('lindqvist');
    await stage.waitFor(find.text('Recognize text'));
    await tester.tap(find.text('Recognize text'));
    await stage.waitFor(find.textContaining('No text was recognized on page 2'));
    await stage.waitFor(find.textContaining('1 of'));
    await stage.settle(1500);
    expect(find.text('Recognize text'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reader view offers to read a scan', (tester) async {
    await startEngine();
    final real = await PdfDocument.openFile('test/fixtures/report.pdf');
    final scan = await scanOf(real, 1);
    final stage = await Stage.open(tester, reader: StageReader(real));
    await stage.openDocument(File(scan).copySync('${stage.root.path}/Old letter.pdf').path);
    await stage.tapTip('View');
    await stage.tapText('Reader view');
    await stage.waitFor(find.text('Recognize text'));
    await stage.shot('reader_scan');
    await stage.tapText('Recognize text');
    await stage.waitFor(find.textContaining('survey crew'));
    expect(find.text('Recognize text'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('says so when there is nothing to read', (tester) async {
    final stage = await Stage.open(tester, size: desktop, theme: ThemeMode.dark);
    await stage.openDocument(stage.fixture('report'));
    await stage.tapTip('More');
    await stage.tapText('Tools');
    await stage.shot('scan_tools');
    await stage.tapText('Recognize text');
    await stage.waitFor(find.textContaining('This document has no scans'));
    expect(tester.takeException(), isNull);
  });
}

/// Reads the first page and makes out nothing on any other.
class _HalfBlind extends StageReader {
  _HalfBlind(super.original);

  @override
  Future<List<SeenWord>> read(ScanPicture picture) async => picture.page == 1 ? await super.read(picture) : const [];
}

/// Takes about as long as a phone does.
class _Unhurried extends StageReader {
  _Unhurried(super.original);

  @override
  Future<List<SeenWord>> read(ScanPicture picture) async {
    await Future<void>.delayed(const Duration(milliseconds: 600));
    return super.read(picture);
  }
}
