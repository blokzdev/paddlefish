import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paddlefish/features/document/session.dart';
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

  testWidgets('a scan is read when a search comes up empty, and can then be redacted', (tester) async {
    await startEngine();
    final real = await PdfDocument.openFile('test/fixtures/report.pdf');
    final scan = await scanOf(real, 2);
    final stage = await Stage.open(tester, reader: StageReader(real));
    final path = File(scan).copySync('${stage.root.path}/Old letter.pdf').path;
    await stage.openDocument(path);
    await stage.tapTip('Search in document');
    await stage.type('lindqvist');
    await stage.waitFor(find.text('Read them'));
    expect(find.text('No matches'), findsOneWidget);
    await stage.shot('scan_offer');
    await tester.tap(find.text('Read them'));
    await stage.waitFor(find.text('Reading the text'));
    await stage.shot('scan_reading');
    await stage.waitFor(find.textContaining('pages can now be searched'));
    await stage.waitFor(find.textContaining('1 of'));
    await stage.shot('scan_found');
    await stage.tapTip('Close search');

    await stage.tapTip('More');
    await stage.tapText('Redact');
    await stage.tapText('Find');
    await stage.waitFor(find.textContaining('Email addresses'));
    expect(find.textContaining('no text to search'), findsNothing);
    await stage.tap(find.textContaining('Mark ').last);
    await stage.shot('scan_marked');

    // The boxes go first, then what was read, all of it in one step.
    await stage.tapTip('Undo: marking');
    await stage.tapTip('Undo: make searchable');
    await stage.settle(1500);
    await stage.tapText('Find');
    await stage.waitFor(find.text('Read the scan'));
    await stage.shot('scan_find');
    await tester.tap(find.text('Read the scan'));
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
    await stage.tapText('Make a PDF');
    await stage.shot('scan_make');
    await stage.tapText('Scan paper');
    // It opens right away, under what it seems to be about, and is safe before anyone has saved it.
    await stage.waitFor(find.byTooltip('Back'));
    await stage.settle(900);
    await stage.shot('scan_fresh');
    expect(find.textContaining('Chapter 1'), findsWidgets);
    final kept = RecoveredDocument.all(stage.services.folders).single;
    expect(kept.source.isNew, isTrue);
    expect(await textOf(kept.file.path), contains('Maya Lindqvist'));
    expect(stage.services.library.entries, isEmpty);
    // Leaving asks, and backing out of the question or of saving loses nothing.
    await stage.tapTip('Back');
    expect(find.text('Save this new PDF?'), findsOneWidget);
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
    await stage.tapText('Throw it away');
    await stage.settle();
    expect(find.textContaining('you scanned'), findsNothing);

    // Something that no PDF can be made of isn't lost either, and can be thrown away.
    await stage.tapText('Make a PDF');
    await stage.tapText('Scan paper');
    await stage.waitFor(find.textContaining('could not be read'));
    await stage.waitFor(find.text('The page you scanned was kept'));
    await tester.tap(find.text('Throw away'));
    await stage.waitFor(find.text('Throw this page away?'));
    await tester.tap(find.text('Throw away').last);
    await stage.settle();
    expect(find.textContaining('you scanned'), findsNothing);
    expect(Directory(stage.services.folders.scans).listSync(), isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('without a scanner, pictures do', (tester) async {
    await startEngine();
    final real = await PdfDocument.openFile('test/fixtures/report.pdf');
    await scanOf(real, 2);
    final stage = await Stage.open(tester, reader: StageReader(real), nextScan: const []);
    stage.files
      ..noScanner =
          "The scanner comes with Google Play services, which isn't ready on this device. Try again in a moment, or use "
          'pictures you have.'
      ..nextPick = ['build/shots/engine/read-source-1.png'];
    await stage.tapText('Make a PDF');
    await stage.tapText('Scan paper');
    await stage.waitFor(find.textContaining("isn't ready on this device"));
    await stage.settle();
    await stage.shot('scan_none');
    await tester.tap(find.text('Choose pictures'));
    await stage.waitFor(find.text('read-source-1'));
    await stage.tapTip('Back');

    // Among the pages of a document they go where the scanned ones would have gone.
    await stage.openDocument(stage.fixture('letter', as: 'A letter'));
    await stage.tapTip('More');
    await stage.tapText('Organize pages');
    await stage.settle();
    await stage.tapText('Add pages');
    await stage.tapText('Scan paper');
    await stage.waitFor(find.textContaining("isn't ready on this device"));
    await stage.settle();
    await tester.tap(find.text('Choose pictures'));
    await stage.waitFor(find.textContaining('1 selected'));
    await stage.shot('scan_none_added');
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
    await stage.waitFor(find.text('Read the words'));
    await stage.shot('reader_scan');
    await stage.tapText('Read the words');
    await stage.waitFor(find.textContaining('survey crew'));
    expect(find.text('Read the words'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('says so when there is nothing to read', (tester) async {
    final stage = await Stage.open(tester, size: desktop, theme: ThemeMode.dark);
    await stage.openDocument(stage.fixture('report'));
    await stage.tapTip('More');
    await stage.tapText('Tools');
    await stage.shot('scan_tools');
    await stage.tapText('Make scans searchable');
    await stage.waitFor(find.textContaining('There are no scans here'));
    expect(tester.takeException(), isNull);
  });
}
