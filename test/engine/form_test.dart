import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:paddlefish/engine/engine.dart';
import 'package:paddlefish/engine/form_engine.dart';
import 'package:paddlefish/engine/form_rules.dart';
import 'package:paddlefish/engine/native.dart';
import 'package:pdfrx_engine/pdfrx_engine.dart';

import 'support.dart';

List<PdfField> read(int doc) => readFields(docAt(doc));
void fill(({int doc, PdfField field, FieldChange change}) m) =>
    fillFields(docAt(m.doc), [(m.field, m.change)], pages: {1});

void main() {
  test('doubts answers that make no sense', () {
    const day = FieldRules(hint: FieldHint.date, datePattern: 'mm/dd/yyyy'), sum = FieldRules(hint: FieldHint.number);
    for (final fine in ['12/03/2026', '1/3/26', 'Dec 3, 2026', '']) {
      expect(day.doubt(fine), isNull, reason: fine);
    }
    expect(day.doubt('soon'), 'Use mm/dd/yyyy');
    expect(day.doubt('13/45/2026'), isNotNull);
    expect(day.doubt('02/31/2026'), isNotNull);
    const named = FieldRules(hint: FieldHint.date, datePattern: 'mmm d, yyyy');
    expect(named.dateHint, 'e.g. Jan 31, 2026');
    expect(named.doubt('soon'), 'Not a valid date');
    for (final fine in ['80', r'$1,200.50', '-3.5 %', '12 EUR', ' ']) {
      expect(sum.doubt(fine), isNull, reason: fine);
    }
    expect(sum.doubt('abc'), 'Enter a number');
    expect(const FieldRules().doubt('abc'), isNull);
    expect(const FieldRules().doubt('abc', counts: true), 'Enter a number');
  });

  setUpAll(startEngine);

  test('fills every kind of field and keeps it after saving', () async {
    final doc = await PdfDocument.openFile('test/fixtures/form.pdf');
    final at = await doc.address;
    final fields = await onEngine(read, at);
    PdfField f(String name, [int nth = 0]) => fields.where((x) => x.name == name).elementAt(nth);
    expect(fields.map((x) => x.type).toSet(), {
      FieldType.text,
      FieldType.checkbox,
      FieldType.radio,
      FieldType.dropdown,
    });
    expect(f('name').label, 'Full name');
    expect(f('notes').multiline, isTrue);

    for (final (field, change) in [
      (f('name'), const FieldChange.text('Zoë Marchetti')),
      (f('email'), const FieldChange.text('old')),
      (f('email'), const FieldChange.text('')),
      (f('notes'), const FieldChange.text('First line\nSecond line')),
      (f('news'), const FieldChange.checked(true)),
      (f('shift', 1), const FieldChange.checked(true)),
      (f('region'), const FieldChange.option(2)),
    ]) {
      await onEngine(fill, (doc: at, field: field, change: change));
    }
    await doc.reloadPages(pageNumbersToReload: [1]);
    await snap(doc, 1, 'form', scale: 1.5);

    final path = tempPath('form.pdf');
    await onEngine((({int d, String p}) m) => saveDocument(docAt(m.d), m.p), (d: at, p: path));
    await doc.dispose();
    final again = await PdfDocument.openFile(path);
    final saved = await onEngine(read, await again.address);
    PdfField s(String name, [int nth = 0]) => saved.where((x) => x.name == name).elementAt(nth);
    expect(s('name').value, 'Zoë Marchetti');
    expect(s('email').value, '');
    expect(s('notes').value, contains('Second line'));
    expect(s('news').checked, isTrue);
    expect([s('shift').checked, s('shift', 1).checked], [false, true]);
    expect(s('region').value, 'East');

    await onEngine((int d) => flattenDocument(docAt(d)), await again.address);
    expect(await onEngine(read, await again.address), isEmpty);
    await again.reloadPages();
    await snap(again, 1, 'form-flat', scale: 1.5);
    await again.dispose();
  });

  test('knows what a form expects, without running its scripts', () async {
    final doc = await PdfDocument.openFile('test/fixtures/claim.pdf'), at = await doc.address;
    var fields = await onEngine(read, at);
    PdfField f(String name) => fields.firstWhere((x) => x.name == name);

    expect(fields.map((x) => x.name).take(4), ['who', 'out', 'back', 'staff'], reason: 'one line reads left to right');
    expect(f('who').required, isTrue);
    expect(f('staff').maxLength, 6);
    expect(
      [f('out').rules.hint, f('back').rules.hint, f('phone').rules.hint, f('total').rules.hint],
      [FieldHint.date, FieldHint.date, FieldHint.phone, FieldHint.number],
    );
    expect(f('out').rules.write(DateTime(2026, 3, 9)), 'Mar 9, 2026');
    expect(f('back').rules.write(DateTime(2026, 3, 9)), '09/03/2026');
    expect(f('subtotal').rules.total!.uses('cost.2'), isTrue);
    expect(f('subtotal').rules.total!.uses('costs'), isFalse);

    // Read-only to people, but not to the sums. And a radio button can be let go of.
    for (final (field, change) in [
      (f('total'), const FieldChange.text('12.50')),
      (f('paid'), const FieldChange.checked(true)),
    ]) {
      await onEngine(fill, (doc: at, field: field, change: change));
    }
    fields = await onEngine(read, at);
    expect((f('total').value, f('total').readOnly, f('paid').checked), ('12.50', true, true));
    await onEngine(fill, (doc: at, field: f('paid'), change: const FieldChange.checked(false)));
    fields = await onEngine(read, at);
    expect((f('paid').checked, f('paid').type), (false, FieldType.radio));
    await doc.dispose();
  });

  test('reads numbers the way people write them', () {
    for (final (text, number) in [
      (r'$1,234.50', 1234.5),
      ('1.234,50 €', 1234.5),
      ('1,234', 1234.0),
      ('12,5', 12.5),
      ('1 000', 1000.0),
      ('(20)', -20.0),
      ('-3.25', -3.25),
      ('n/a', null),
    ]) {
      expect(numberIn(text), number, reason: text);
    }
    final sum = FieldTotal.of('AFSimple_Calculate("SUM", new Array ("a", "b"));')!;
    expect((sum.from(['0.1', '0.2']), sum.from(['', '']), sum.from(['10', ''])), ('0.3', '', '10'));
    expect(FieldTotal.of('event.value = 3;'), isNull);
  });

  test('fills every copy of a field, wherever it shows', () async {
    final doc = await PdfDocument.openFile('test/fixtures/claim.pdf'), at = await doc.address;
    final fields = await onEngine(read, at), copies = fields.where((f) => f.name == 'who').toList();
    expect(copies.map((f) => f.page), [1, 1, 2]);
    await onEngine(fill, (doc: at, field: copies.last, change: const FieldChange.text('Maya Lindqvist')));
    await onEngine((int d) => flattenDocument(docAt(d)), at);
    await doc.reloadPages();
    for (final (page, times) in [(1, 2), (2, 1)]) {
      final text = await doc.pages[page - 1].loadStructuredText();
      expect('Maya Lindqvist'.allMatches(text.fullText).length, times, reason: 'page $page');
    }
    await doc.dispose();
  });

  test('a page that is cut off is not made final without its marks', () async {
    for (final (code, isWhole) in [('0 g 9 9 9 9 re f', true), ('0 g 9 9 9 9 re f [ /cut', false)]) {
      final doc = await PdfDocument.openFile(written(code));
      const box = Markup(id: 'a', type: MarkupType.rectangle, page: 1, rect: PdfRect(100, 200, 150, 150));
      await const Engine(testFonts).applyMarkup(doc, const MarkupChange(add: [box]));
      await expectLater(const Engine(testFonts).flatten(doc), isWhole ? completes : throwsA(isA<EngineException>()));
      await doc.dispose();
    }
  });

  test('a page with nothing to draw on it is made final too', () async {
    const link = '<</Type/Annot/Subtype/Link/Rect[9 9 99 99]/Border[0 0 0]>>';
    const hidden = '<</Type/Annot/Subtype/Widget/FT/Tx/T(a)/F 2/Rect[9 9 99 99]/AP<</N 6 0 R>>>>';
    for (final lying in ['', link, hidden]) {
      for (final forPrinter in [false, true]) {
        final doc = await PdfDocument.openFile(
          written(
            '0 g 9 9 9 9 re f',
            size: '/MediaBox[0 0 612 792]/Annots[$lying]',
            more: ['<</Type/XObject/Subtype/Form/BBox[0 0 20 20]/Length 18>>stream\n0 g 0 0 20 20 re f\nendstream'],
          ),
        );
        await const Engine(testFonts).flatten(doc, forPrinter: forPrinter);
        await doc.dispose();
      }
    }
  });

  test('a printer gets the answers of every field, but not the buttons that are only for the screen', () async {
    const field = '/Type/Annot/Subtype/Widget/P 3 0 R/DA(/F1 12 Tf 0 g)';
    final form = assembled([
      '<</Type/Catalog/Pages 2 0 R/AcroForm<</Fields[5 0 R 6 0 R]/DR<</Font<</F1 4 0 R>>>>/DA(/F1 12 Tf 0 g)>>>>',
      '<</Type/Pages/Kids[3 0 R]/Count 1>>',
      '<</Type/Page/Parent 2 0 R/MediaBox[0 0 300 300]/Annots[5 0 R 6 0 R]>>',
      '<</Type/Font/Subtype/Type1/BaseFont/Helvetica/Encoding/WinAnsiEncoding>>',
      '<<$field/T(name)/FT/Tx/V(Maya)/Rect[30 200 230 230]>>',
      '<<$field/T(send)/FT/Btn/Ff 65536/MK<</CA(Send)/BG[0.8]>>/Rect[30 100 230 130]>>',
    ]);
    Future<String> words({required bool forPrinter}) async {
      final doc = await PdfDocument.openFile(form), flat = tempPath('flat.pdf');
      await const Engine(testFonts).flatten(doc, forPrinter: forPrinter);
      await const Engine(testFonts).save(doc, flat);
      return (await (await PdfDocument.openFile(flat)).pages.first.loadStructuredText()).fullText;
    }

    expect(await words(forPrinter: true), allOf(contains('Maya'), isNot(contains('Send'))));
    expect(await words(forPrinter: false), allOf(contains('Maya'), contains('Send')));
  });

  test('a choice that was not made stays that way on a page made final', () async {
    String radio(int x, String more) =>
        '<</Type/Annot/Subtype/Widget/FT/Btn/Ff 49152/T(r)/F 4/Rect[$x 700 ${x + 20} 720]/AP<</N<</one 6 0 R>>>>$more>>';
    final path = written(
      '',
      size:
          '/MediaBox[0 0 612 792]/Annots[${radio(100, '')}${radio(200, '/V/one')}${radio(300, '/AS/one')}'
          '${radio(400, '/AS/Off/V/one')}]',
      more: ['<</Type/XObject/Subtype/Form/BBox[0 0 20 20]/Length 18>>stream\n0 g 0 0 20 20 re f\nendstream'],
    );
    final doc = await PdfDocument.openFile(path), flat = tempPath('flat.pdf');
    List<bool> ticks(img.Image image) => [
      for (final x in [110, 210, 310, 410]) image.getPixel(x, 82).g < 100,
    ];
    expect(ticks(await snap(doc, 1, 'ticks-before')), [false, false, true, false]);
    await const Engine(testFonts).flatten(doc);
    await const Engine(testFonts).save(doc, flat);
    await doc.dispose();
    final after = await PdfDocument.openFile(flat);
    expect(ticks(await snap(after, 1, 'ticks-after')), [false, false, true, false]);
    await after.dispose();
  });

  for (final asks in [true, false]) {
    for (final look in ['none', 'old']) {
      // A file that doesn't ask for new looks means the ones it has.
      final shown = asks || look == 'none' ? 'New' : 'Old';
      test('answers come out as they show: looks $look, ${asks ? 'to be renewed' : 'to be trusted'}', () async {
        const engine = Engine(testFonts);
        const field = '/Type/Annot/Subtype/Widget/F 4/P 3 0 R/DA(/F1 12 Tf 0 g)';
        final ap = look == 'none' ? '' : '/AP<</N 4 0 R>>';
        const old = '/Tx BMC BT /F1 12 Tf 2 10 Td (Old answer) Tj ET EMC';
        final form = assembled([
          '<</Type/Catalog/Pages 2 0 R/AcroForm<</Fields[6 0 R 7 0 R 8 0 R]/DR<</Font<</F1 5 0 R>>>>/DA(/F1 12 Tf 0 g)'
              '${asks ? '/NeedAppearances true' : ''}>>>>',
          '<</Type/Pages/Kids[3 0 R]/Count 1>>',
          '<</Type/Page/Parent 2 0 R/MediaBox[0 0 300 300]/Annots[6 0 R 7 0 R 8 0 R]>>',
          '<</Type/XObject/Subtype/Form/BBox[0 0 200 30]/Resources<</Font<</F1 5 0 R>>>>/Length ${old.length}>>stream\n'
              '$old\nendstream',
          '<</Type/Font/Subtype/Type1/BaseFont/Helvetica/Encoding/WinAnsiEncoding>>',
          '<<$field/T(text)/FT/Tx/V(New answer)/Rect[30 200 230 230]$ap>>',
          '<<$field/T(choice)/FT/Ch/Ff 131072/Opt[[(a)(Old answer)][(b)(New answer)]]/V(b)/Rect[30 150 230 180]$ap>>',
          '<<$field/T(list)/FT/Ch/Opt[(New answer)(Some other)]/V(New answer)/I[0]/Rect[30 90 230 130]$ap>>',
        ]);
        final doc = await PdfDocument.openFile(form), last = tempPath('last.pdf'), joined = tempPath('joined.pdf');
        await engine.arrange(
          from: 'test/fixtures/report.pdf',
          plan: [PageSlot(1, file: form)],
          to: joined,
        );
        await engine.flatten(doc);
        await engine.save(doc, last);
        for (final path in [last, joined]) {
          final copy = await PdfDocument.openFile(path), text = (await copy.pages.first.loadStructuredText()).fullText;
          expect('$shown answer'.allMatches(text), hasLength(3), reason: text);
          expect(await engine.readFields(copy), isEmpty);
        }
      });
    }
  }

  test('a page made final keeps its size, wherever the file states it', () async {
    for (final (size, all) in [
      ('/MediaBox[0 0 400 900]', false),
      ('/MediaBox[0 0 400 900]', true),
      ('/MediaBox[0 0 400 900]/CropBox[20 30 300 800]', false),
      ('/MediaBox[0 0 400 900]/CropBox[20 30 300 800]', true),
      ('/MediaBox[0 0 400 900]/CropBox[-20 -20 420 920]', false),
      ('/MediaBox[10 10 400 900]/CropBox[0 30 300 1000]/Rotate 90', true),
    ]) {
      final path = written('BT /F1 20 Tf 100 700 Td (Hello) Tj ET', size: size, forAll: all);
      final doc = await PdfDocument.openFile(path), page = doc.pages.first, was = (page.width, page.height);
      final before = await snap(doc, 1, 'size-before');
      await const Engine(testFonts).applyMarkup(
        doc,
        const MarkupChange(
          add: [Markup(id: 'm', type: MarkupType.rectangle, page: 1, rect: PdfRect(110, 600, 200, 560))],
        ),
      );
      final at = await doc.address, flat = tempPath('flat.pdf');
      await onEngine((int d) => flattenDocument(docAt(d)), at);
      await const Engine(testFonts).save(doc, flat);
      await doc.dispose();
      final again = await PdfDocument.openFile(flat), now = again.pages.first;
      expect((now.width, now.height), was, reason: '$size for all: $all');
      final after = await snap(again, 1, 'size-after');
      final moved = before.where((p) => p.g < 100 && after.getPixel(p.x, p.y).g > 160).length;
      expect(moved, 0, reason: 'what was there stays in place');
      await again.dispose();
    }
  });
}
