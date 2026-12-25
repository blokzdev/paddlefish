import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:paddlefish/features/library/library_page.dart';
import 'package:paddlefish/features/viewer/viewer_model.dart';
import 'package:pdfrx/pdfrx.dart' show PdfDocument, PdfPageBaseExtensions, PdfPasswordException;

import 'stage.dart';

void main() {
  LiveTestWidgetsFlutterBinding().framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  Future<List<String>> texts(String path, {String? password}) async {
    final doc = await PdfDocument.openFile(path, passwordProvider: () => password);
    final all = [for (final p in doc.pages) (await p.loadStructuredText()).fullText];
    await doc.dispose();
    return all;
  }

  Future<void> tool(Stage stage, String name) async {
    await stage.tapTip('More');
    await stage.tapText('Tools');
    await stage.tap(find.text(name));
  }

  testWidgets('crops, numbers, watermarks, locks and exports', (tester) async {
    final stage = await Stage.open(tester);
    final path = stage.fixture('report', as: 'River report');
    await stage.openDocument(path);

    await tool(stage, 'Crop');
    await stage.tapText('Trim margins');
    await stage.shot('crop');
    await stage.tapText('Crop');
    await stage.settle();
    await stage.shot('cropped');
    await stage.tapTip('Undo: crop');

    await tool(stage, 'Page numbers');
    await stage.tapText('1 of 8');
    await stage.tapText('Right');
    await stage.shot('numbers');
    await stage.tapText('Add');
    await tool(stage, 'Watermark');
    await stage.shot('watermark');
    await stage.tapText('Add');
    await stage.settle();
    await stage.shot('watermarked');

    // Several files stay several files, in a folder.
    stage.files.nextFolder = '${stage.root.path}/Pictures';
    await tool(stage, 'Save as pictures');
    await stage.shot('pictures');
    await stage.tapText('All pages');
    await stage.waitFor(find.text('8 pictures ready'));
    await stage.shot('handover');
    await stage.tapText('Save');
    await stage.waitFor(find.text('8 files saved in "Pictures"'));
    final picture = File('${stage.root.path}/Pictures/River report, page 1.jpg');
    expect(img.decodeJpg(picture.readAsBytesSync())!.width, 1700);
    expect(picture.parent.listSync(), hasLength(8));

    stage.files.nextFolder = '${stage.root.path}/Parts';
    await tool(stage, 'Split');
    await stage.shot('split');
    await stage.tapText('By chapter');
    await stage.waitFor(find.textContaining('PDFs ready'));
    await stage.tapText('Save');
    await stage.waitFor(find.textContaining('saved in "Parts"'));
    expect((await texts('${stage.root.path}/Parts/River report, 1 Chapter 1.pdf')).first, contains('Chapter 1'));

    stage.files.nextSave = '${stage.root.path}/words.txt';
    await tool(stage, 'Save as text');
    await stage.shot('text_ready');
    await stage.waitFor(find.text('Text file ready'));
    await stage.tapText('Save');
    await stage.waitFor(find.textContaining('words.txt'));
    expect(File(stage.files.nextSave!).readAsStringSync(), contains('Chapter 5'));

    await tool(stage, 'Set password');
    await stage.shot('password');
    await stage.type('trout');
    // Enter leads to the second field, where a slip shows before it locks anybody out.
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await stage.settle(200);
    await stage.type('truot');
    await stage.tapText('Set password');
    expect(find.text('The entries do not match'), findsOneWidget);
    await stage.type('trout');
    await stage.tapText('Set password');
    await stage.tapText('Save');
    await stage.settle(1500);
    await expectLater(PdfDocument.openFile(path, passwordProvider: () => null), throwsA(isA<PdfPasswordException>()));
    expect((await texts(path, password: 'trout')).first, contains('Chapter 1'));

    await tool(stage, 'Change or remove password');
    await stage.tapText('Remove password');
    await stage.tapText('Save');
    await stage.settle(1500);
    expect(await texts(path), hasLength(8));
  });

  testWidgets('saves at once at a computer, and in a final copy nobody can change an answer', (tester) async {
    final stage = await Stage.open(tester, size: desktop);
    await stage.openDocument(stage.fixture('claim', as: 'Claim'));
    stage.files.nextSave = '${stage.root.path}/claim.jpg';
    await tool(stage, 'Save as pictures');
    await stage.tapText('This page');
    await stage.waitFor(find.text('Saved as "claim.jpg"'));
    expect(find.text('Share'), findsOneWidget);
    await stage.shot('picture_saved_desktop');
    await stage.settle(5000);

    await stage.tap(find.bySemanticsLabel(RegExp('^Hotel')).last);
    await stage.type('80');
    await stage.tapText('Done');
    final session = tester.widget<ViewerScope>(find.byType(ViewerScope).first).notifier!.session;
    final doc = await PdfDocument.openFile(await session.export(fixed: true));
    expect(await session.engine.readFields(doc), isEmpty);
    expect((await doc.pages.first.loadStructuredText()).fullText, contains('80'));
    await doc.dispose();
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('a crop can be taken back later, and the reader stays where they are', (tester) async {
    final stage = await Stage.open(tester);
    final path = stage.fixture('report', as: 'River report');
    await stage.openDocument(path);
    await stage.tap(find.text('1 / 8'));
    await stage.type('5');
    await stage.tapText('Go');
    final viewer = tester.widget<ViewerScope>(find.byType(ViewerScope).first).notifier!;
    double tall() => viewer.session.document.pages[4].height;
    final whole = tall();
    bool bars() => find.text('Annotate').hitTestable().evaluate().isNotEmpty;

    await tool(stage, 'Crop');
    await stage.tapText('Trim margins');
    await stage.tap(find.widgetWithText(FilledButton, 'Crop'));
    await stage.tapText('Save');
    await stage.settle(1200);
    expect(tall(), lessThan(whole * 0.95));
    expect((viewer.page, bars()), (5, true));

    // The frame starts where the last crop left it, with the rest of the page around it.
    await tool(stage, 'Crop');
    await stage.shot('crop_again');
    await stage.tapText('Reset');
    await stage.tap(find.widgetWithText(FilledButton, 'Crop'));
    await stage.settle();
    expect(tall(), closeTo(whole, 0.5));
    expect((viewer.page, bars()), (5, true));
    await stage.tapTip('Undo: crop');
    await stage.settle();
    expect((viewer.page, bars()), (5, true));

    await tool(stage, 'Crop');
    await stage.tapText('Trim margins');
    await stage.settle();
    await stage.tapText('All pages');
    await stage.settle(1500);
    await stage.shot('crop_all');
    await stage.tap(find.widgetWithText(FilledButton, 'Crop'));
    await stage.settle();
    expect(tall(), lessThan(whole * 0.95));
    expect({for (final p in viewer.session.document.pages) p.height}, hasLength(1));

    stage.files.nextSave = '${stage.root.path}/copy.pdf';
    await stage.tapTip('More');
    await stage.tapText('Save a copy');
    await stage.settle();
    expect(stage.files.suggested, 'River report (copy).pdf');
  });

  testWidgets('combines PDFs and pictures', (tester) async {
    final stage = await Stage.open(tester);
    await stage.shot('home_empty');
    final photo = File('${stage.root.path}/Heron.png')
      ..writeAsBytesSync(
        img.encodePng(img.fill(img.Image(width: 300, height: 200), color: img.ColorRgb8(40, 120, 130))),
      );
    stage.files.nextPick = [stage.fixture('form', as: 'Sign-up'), stage.fixture('locked', as: 'Payslip')];
    await stage.tapText('Create PDF');
    await stage.tapText('Combine files');
    await stage.waitFor(find.text('Password required'));
    await stage.type('river');
    await stage.tapText('Open');
    await stage.waitFor(find.text('Add PDFs or pictures'));
    stage.files.nextPick = [photo.path];
    await stage.tapText('Add PDFs or pictures');
    await stage.waitFor(find.text('Heron'));
    expect(find.textContaining('"Payslip" is protected with a password'), findsOneWidget);
    await stage.shot('combine');

    // A file whose password isn't known is named, instead of just being missing.
    stage.files.nextPick = [stage.fixture('locked', as: 'Contract'), stage.fixture('letter', as: 'Extra')];
    await stage.tapText('Add PDFs or pictures');
    await stage.waitFor(find.text('Password required'));
    await stage.tapText('Cancel');
    await stage.waitFor(find.text('One file cannot be added'));
    expect(find.text('No password was entered for "Contract".'), findsOneWidget);
    await stage.tapText('OK');
    await stage.tapTip('Remove Extra');

    // The list isn't lost by a slip.
    await stage.tapTip('Back');
    await stage.shot('combine_leave');
    await stage.tapText('Cancel');

    stage.files.nextSave = '${stage.root.path}/Together.pdf';
    await stage.tapText('Create PDF');
    await stage.waitFor(find.byTooltip('Back'));
    await stage.settle(900);
    await stage.shot('combined');
    await stage.tapText('Save');
    expect(stage.files.suggested, 'Sign-up and 2 more.pdf');
    final all = await texts(stage.files.nextSave!);
    expect(all.first, contains('Volunteer'));
    expect(all.last.trim(), isEmpty);
    await stage.tapTip('Back');
    await stage.shot('home_make');

    // It can get another name later on.
    await tester.longPress(find.byType(DocumentCard).first);
    await stage.settle();
    await stage.shot('home_menu');
    await stage.tapText('Rename');
    await stage.type('a/b');
    await stage.tapText('Rename');
    expect(find.textContaining("A name cannot contain"), findsOneWidget);
    await stage.type('Club papers');
    await stage.shot('home_rename');
    await stage.tapText('Rename');
    expect(File('${stage.root.path}/Club papers.pdf').existsSync(), isTrue);
    expect(File('${stage.root.path}/Together.pdf').existsSync(), isFalse);
    final entry = stage.services.library.entries.single;
    expect(entry.source.name, 'Club papers.pdf');
    expect(stage.services.library.cover(entry).existsSync(), isTrue);
    await stage.shot('home_renamed');
  });
}
