import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paddlefish/core/files.dart';
import 'package:paddlefish/core/folders.dart';
import 'package:paddlefish/engine/engine.dart';
import 'package:paddlefish/features/document/session.dart';
import 'package:pdfrx_engine/pdfrx_engine.dart' show PdfDocument, PdfPageBaseExtensions, PdfPasswordException;

import 'engine/support.dart';

Markup box(String id, {double left = 100, MarkupType type = MarkupType.rectangle}) =>
    Markup(id: id, type: type, page: 1, rect: PdfRect(left, 200, left + 50, 150));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Folders folders;
  late File original;
  final files = DesktopFiles();

  setUpAll(startEngine);
  setUp(() {
    final root = Directory.systemTemp.createTempSync('session');
    folders = Folders('${root.path}/data', '${root.path}/temp');
    original = File('test/fixtures/report.pdf').copySync('${root.path}/report.pdf');
  });

  Future<DocumentSession> open(String path, {String? password, String? recovered}) => DocumentSession.open(
    DocumentSource.file(path),
    files: files,
    folders: folders,
    engine: const Engine(testFonts),
    askPassword: ({required wrong}) async => wrong ? null : password,
    recovered: recovered,
  );

  Future<List<String>> ids(DocumentSession s) async => [for (final m in await s.loadMarks(1)) m.id];

  test('undo and redo walk through marks and snapshots together', () async {
    final s = await open(original.path);
    await s.changeMarks('Add', MarkupChange(add: [box('a')]));
    await s.edit('Flatten', (d) => s.engine.flatten(d));
    await s.changeMarks('Add', MarkupChange(add: [box('b')]));
    expect(await ids(s), ['b']);
    expect(s.isDirty, isTrue);

    await s.undo();
    expect(await ids(s), isEmpty);
    await s.undo();
    expect(s.generation, 1);
    expect(await ids(s), ['a']);
    await s.undo();
    expect(await ids(s), isEmpty);
    expect(s.isDirty, isFalse);
    expect(s.canUndo, isFalse);

    await s.redo();
    await s.redo();
    await s.redo();
    expect(await ids(s), ['b']);
    s.dispose();
  });

  test('the original is untouched until saved, then holds the change', () async {
    final before = original.readAsBytesSync();
    final s = await open(original.path);
    await s.changeMarks('Add', MarkupChange(add: [box('a')]));
    expect(original.readAsBytesSync(), before);
    await s.save();
    expect(s.isDirty, isFalse);
    await s.undo();
    expect(s.isDirty, isTrue);
    s.dispose();

    final again = await open(original.path);
    expect(await ids(again), ['a']);
    again.dispose();
  });

  test('a failed edit leaves the document as it was', () async {
    final s = await open(original.path);
    await s.changeMarks('Add', MarkupChange(add: [box('a')]));
    await expectLater(
      s.edit('Break', (d) async {
        await s.engine.flatten(d);
        throw const EngineException('no');
      }),
      throwsA(isA<EngineException>()),
    );
    expect(await ids(s), ['a']);
    expect(s.undoLabel, 'Add');
    s.dispose();
  });

  test('a document can be closed while its pages are still being moved', () async {
    final s = await open(original.path);
    final moving = s.rearrange('Move', [const PageSlot(2), const PageSlot(1)]);
    s.dispose();
    await moving;
    // Closing waits a moment for the last picture on the screen, and the old copy for two seconds. Nobody may listen by then.
    await Future<void>.delayed(const Duration(milliseconds: 2500));
    expect([
      for (final f in Directory(folders.work).listSync())
        if (!f.path.endsWith('claimed')) f.path,
    ], isEmpty);
  });

  test('nothing stays behind of what failed', () async {
    List<String> left() => [
      for (final f in Directory(folders.work).listSync().followedBy(Directory(folders.recovery).listSync()))
        if (!f.path.endsWith('claimed')) f.path,
    ];
    await expectLater(open('test/fixtures/locked.pdf'), throwsA(isA<PasswordNeeded>()));
    await expectLater(open('test/fixtures/none.pdf'), throwsA(isA<FileAccessException>()));
    expect(left(), isEmpty);

    final s = await open(original.path);
    final before = left();
    await expectLater(s.rearrange('Move', [const PageSlot(99)]), throwsA(isA<EngineException>()));
    await expectLater(
      s.redact(
        const Redaction({
          99: [PdfRect(0, 10, 10, 0)],
        }),
      ),
      throwsA(isA<EngineException>()),
    );
    await expectLater(s.derive((_) => throw const EngineException('No.')), throwsA(isA<EngineException>()));
    expect(left(), before);
    s.dispose();
  });

  test('unsaved work can be recovered', () async {
    final s = await open(original.path);
    await s.changeMarks('Add', MarkupChange(add: [box('a')]));
    await s.keepForRecovery();
    final kept = RecoveredDocument.all(folders).single;
    expect(kept.source.uri, original.path);
    final r = await open(original.path, recovered: kept.file.path);
    expect(await ids(r), ['a']);
    expect(r.isDirty, isTrue);
    await s.save();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(RecoveredDocument.all(folders), isEmpty);
    r.dispose();
    s.dispose();
  });

  test('the original stays at hand once it has been saved over', () async {
    final before = original.readAsBytesSync(), s = await open(original.path);
    await s.changeMarks('Add', MarkupChange(add: [box('a')]));
    await s.save();
    await s.changeMarks('Add', MarkupChange(add: [box('b')]));
    await s.save();
    expect(File(s.original!).readAsBytesSync(), before);
    expect(original.readAsBytesSync(), isNot(before));
    // But never of something that was redacted since.
    await s.redact(
      const Redaction({
        1: [PdfRect(72, 720, 200, 700)],
      }),
    );
    final kept = s.original!;
    await s.save();
    expect(s.original, isNull);
    expect(File(kept).existsSync(), isFalse);
    s.dispose();
  });

  test('reading a scan is not a change', () async {
    await startEngine();
    final real = await PdfDocument.openFile('test/fixtures/report.pdf'), scan = await scanOf(real, 1);
    final s = await open(File(scan).copySync('${folders.work}/letter.pdf').path);
    await s.changeMarks('Add', MarkupChange(add: [box('a')]));
    await s.save();
    final reading = await readPerfectly(real, 1, await s.engine.drawForReading(s.document, 1));
    // What was read before something changed may be gone for good reason.
    expect(await s.learn(reading, at: s.revision - 1), isNull);
    expect(await s.learn(reading, at: s.revision), greaterThan(50));
    expect((await s.document.pages.first.loadStructuredText()).fullText, contains('Maya Lindqvist'));
    expect(s.isDirty, isFalse);
    expect(await ids(s), ['a']);
    // Undoing goes on from there.
    await s.undo();
    expect(await ids(s), isEmpty);
    expect((await s.document.pages.first.loadStructuredText()).fullText, contains('Maya Lindqvist'));
    await real.dispose();
    s.dispose();
  });

  test('a locked scan is still locked after it was read', () async {
    await startEngine();
    final real = await PdfDocument.openFile('test/fixtures/report.pdf'), scan = await scanOf(real, 1);
    final path = '${folders.work}/locked letter.pdf';
    File(scan).copySync(path);
    await finishPdf(path, password: 'river');
    final s = await DocumentSession.open(
      DocumentSource.file(path),
      files: DesktopFiles(),
      folders: folders,
      engine: const Engine(testFonts),
      askPassword: ({required wrong}) async => 'river',
    );
    await s.setPassword('lake');
    final reading = await readPerfectly(real, 1, await s.engine.drawForReading(s.document, 1));
    await s.learn(reading, at: s.revision);
    await s.undo();
    expect(s.needsPassword, isTrue);
    final copy = await s.export();
    await expectLater(PdfDocument.openFile(copy), throwsA(isA<PdfPasswordException>()));
    final opened = await PdfDocument.openFile(copy, passwordProvider: () => 'river');
    await opened.dispose();
    await real.dispose();
    s.dispose();
  });

  test('a form that comes twice is saved once, with its lock', () async {
    for (final password in [null, 'river']) {
      final path = File(formWithParents(twice: true)).copySync('${folders.work}/twice.pdf').path;
      await finishPdf(path, password: password);
      final s = await open(path, password: password);
      final fields = await s.engine.readFields(s.document);
      final name = fields.firstWhere((f) => f.value == 'Private Person');
      await s.fill(name, const FieldChange.text('Maya Lindqvist'));
      final plain = await s.export(unlocked: true), copy = await s.export();
      expect(
        everythingIn(plain),
        allOf(
          contains('Maya Lindqvist'),
          contains('Shared Secret'),
          isNot(matches('Second copy|Permit|Private Person')),
        ),
        reason: '$password',
      );
      final opened = await PdfDocument.openFile(copy, passwordProvider: () => password);
      expect(opened.isEncrypted, password != null);
      await opened.dispose();
      s.dispose();
    }
  });

  test('what goes to a printer has every answer in the page, and no lock', () async {
    final path = File('test/fixtures/claim.pdf').copySync('${folders.work}/claim.pdf').path;
    await finishPdf(path, password: 'river');
    final s = await open(path, password: 'river');
    final field = (await s.engine.readFields(s.document)).firstWhere((f) => f.isFillable && f.type == FieldType.text);
    await s.fill(field, const FieldChange.text('Maya Lindqvist'));
    await s.changeMarks('Add', MarkupChange(add: [box('a')]));
    final paper = await PdfDocument.openFile(await s.printout());
    expect(paper.isEncrypted, isFalse);
    // Neither Windows nor Android draws the fields themselves.
    expect(await s.engine.readFields(paper), isEmpty);
    expect((await paper.pages.first.loadStructuredText()).fullText, contains('Maya Lindqvist'));
    expect(s.isDirty, isTrue);
    expect(await ids(s), ['a']);
    await paper.dispose();
    s.dispose();
  });

  test('a page that is cut off is still printed, marks and all', () async {
    final s = await open(File(written('0 g 9 9 9 9 re f [ /cut')).copySync('${folders.work}/cut.pdf').path);
    await s.changeMarks('Add', MarkupChange(add: [box('a')]));
    await expectLater(s.export(fixed: true), throwsA(isA<EngineException>()));
    final paper = await PdfDocument.openFile(await s.printout());
    expect(await s.engine.readMarkup(paper, 1), hasLength(1));
    await paper.dispose();
    s.dispose();
  });

  test('nothing is kept of what was undone', () async {
    final s = await open(original.path);
    await s.changeMarks('Add', MarkupChange(add: [box('a')]));
    await s.keepForRecovery();
    expect(RecoveredDocument.all(folders), hasLength(1));
    await s.undo();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(RecoveredDocument.all(folders), isEmpty);
    await s.redo();
    await s.keepForRecovery();
    expect(RecoveredDocument.all(folders), hasLength(1));
    s.dispose();
  });

  test('works out totals, and undoes them with what they came from', () async {
    final s = await open(File('test/fixtures/claim.pdf').copySync('${folders.work}/claim.pdf').path);
    s.fields; // Asks for them.
    while (s.fields.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    PdfField f(String name) => s.fields.firstWhere((f) => f.name == name);
    String all() => ['cost.1', 'cost.2', 'subtotal', 'advance', 'total'].map((n) => f(n).value).join('|');
    await s.fill(f('cost.1'), const FieldChange.text('1,200.50'));
    await s.fill(f('cost.2'), const FieldChange.text(r'$80'));
    await s.fill(f('advance'), const FieldChange.text('-100'));
    expect(all(), r'1,200.50|$80|1280.50|-100|1180.50');
    await s.undo();
    expect(all(), r'1,200.50|$80|1280.50||1280.50');
    await s.clearFields();
    expect(all(), '||||');
    expect(s.undoLabel, 'Clear form');
    await s.undo();
    expect(all(), r'1,200.50|$80|1280.50||1280.50');
    s.dispose();
  });

  test('clearing a form takes a list without an empty choice back to its first', () async {
    final s = await open('test/fixtures/form.pdf');
    s.fields; // Asks for them.
    while (s.fields.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    PdfField region() => s.fields.firstWhere((f) => f.name == 'region');
    await s.fill(region(), const FieldChange.option(1));
    expect(region().value, 'South');
    await s.clearFields();
    expect(region().value, 'North');
    await s.undo();
    expect(region().value, 'South');
    s.dispose();
  });

  test('what is put on a painted field can be seen there', () async {
    final s = await open('test/fixtures/form.pdf');
    PdfField named(String name) => s.fields.firstWhere((f) => f.name == name);
    await s.changeMarks('Add', MarkupChange(add: [box('a', left: 500)]));
    expect(s.generation, 0);
    while (s.fields.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }

    final field = named('name').rect, news = named('news').rect;
    Future<List<num>> look() async {
      final image = await snap(s.document, 1, 'painted', scale: 2);
      return [
        for (final r in [field, news]) image.getPixel((r.center.x * 2).round(), ((792 - r.center.y) * 2).round()).r,
      ];
    }

    expect(await look(), everyElement(lessThan(230)));
    Markup over(String id, PdfRect r) => Markup(
      id: id,
      type: MarkupType.rectangle,
      page: 1,
      rect: PdfRect(r.left + 3, r.top - 3, r.right - 3, r.bottom + 3),
    );
    await s.changeMarks('Add', MarkupChange(add: [over('b', field), over('c', news)]));
    expect(await look(), everyElement(greaterThan(250)));
    expect(s.canUndo, isTrue);

    // Nor does the paint come back with an answer.
    await s.fill(named('name'), const FieldChange.text('Ada'));
    expect((await look()).first, greaterThan(250));
    await s.undo();
    await s.undo();
    expect(await look(), everyElement(lessThan(230)));
    expect(await ids(s), ['a']);
    s.dispose();
  });

  test('redacting can be undone, and keeps the password', () async {
    Future<bool> says(DocumentSession s, String words) async =>
        (await s.document.pages.first.loadStructuredText()).fullText.contains(words);

    final file = File('test/fixtures/locked.pdf').copySync('${original.parent.path}/locked.pdf');
    final s = await open(file.path, password: 'river');
    final text = await s.document.pages.first.loadStructuredText();
    final word = text.fullText.split(RegExp(r'\s+')).firstWhere((w) => w.length > 4);
    final at = text.fullText.indexOf(word);
    final area = text.charRects.sublist(at, at + word.length).reduce((a, b) => a.merge(b));
    await s.redact(
      Redaction({
        1: [area],
      }),
    );
    expect(await says(s, word), isFalse);
    expect(s.isLocked, isTrue);
    final out = '${original.parent.path}/redacted.pdf';
    File(await s.export()).copySync(out);
    await expectLater(open(out, password: 'nope'), throwsA(isA<PasswordNeeded>()));
    final again = await open(out, password: 'river');
    expect(await says(again, word), isFalse);
    again.dispose();
    await s.undo();
    expect(await says(s, word), isTrue);

    // Once saved, no undo can bring it back into the file.
    await s.changeMarks('Add', MarkupChange(add: [box('a')]));
    await s.redo();
    await s.redact(
      Redaction({
        1: [area],
      }),
    );
    await s.changeMarks('Add', MarkupChange(add: [box('b')]));
    expect(s.isRedacted, isTrue);
    // Not even by someone who works on while it is being saved.
    final saving = s.save();
    await s.undo();
    await s.undo();
    await s.changeMarks('Add', MarkupChange(add: [box('c')]));
    await saving;
    expect(s.isRedacted, isFalse);
    expect(s.isDirty, isTrue);
    await s.undo();
    expect(await ids(s), ['a']);
    expect(s.canUndo, isFalse);
    expect(await says(s, word), isFalse);
    s.dispose();
  });

  test('locked, wrong and damaged files', () async {
    final s = await open('test/fixtures/locked.pdf', password: 'river');
    expect(s.pageCount, 1);
    expect(s.isLocked, isTrue);
    await s.changeMarks('Add', MarkupChange(add: [box('a')]));
    await s.edit('Flatten', (d) => s.engine.flatten(d));
    await s.undo();
    expect(await ids(s), ['a']);
    // Saving keeps the password.
    final out = await s.export();
    await expectLater(open(out, password: 'nope'), throwsA(isA<PasswordNeeded>()));
    (await open(out, password: 'river')).dispose();
    s.dispose();

    final junk = File('${folders.work}/junk.pdf')..writeAsStringSync('hello');
    await expectLater(open(junk.path), throwsA(isA<EngineException>()));
    await expectLater(open('/nowhere/a.pdf'), throwsA(isA<FileAccessException>()));
    final bare = File(written(''));
    bare.writeAsStringSync(bare.readAsStringSync().replaceFirst('/Kids[3 0 R]/Count 1', '/Kids[     ]/Count 0'));
    await expectLater(
      open(bare.path),
      throwsA(isA<EngineException>().having((e) => '$e', 'says', contains('no pages'))),
    );
  });
}
