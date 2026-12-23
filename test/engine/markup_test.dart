import 'dart:ffi';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:paddlefish/engine/engine.dart' show Engine, MarkupChange;
import 'package:paddlefish/engine/markup.dart';
import 'package:paddlefish/engine/markup_engine.dart';
import 'package:paddlefish/engine/native.dart';
import 'package:pdfrx_engine/pdfrx_engine.dart' hide PdfPoint, PdfRect;

import 'support.dart';

Markup make(MarkupType type, PdfRect rect, {int page = 1, int turns = 0}) => Markup(
  id: 'id-${type.name}',
  type: type,
  page: page,
  rect: rect,
  color: 0xD9480F,
  width: 3,
  opacity: type == MarkupType.marker ? 0.4 : 1,
  quads: type.isTextMark ? [rect] : const [],
  strokes: switch (type) {
    _ when type.isLine => [
      [PdfPoint(rect.left, rect.bottom), PdfPoint(rect.right, rect.top)],
    ],
    MarkupType.pen || MarkupType.marker || MarkupType.signature => [
      [
        for (var i = 0; i <= 24; i++)
          PdfPoint(rect.left + rect.width * i / 24, rect.center.y + sin(i / 2) * rect.height / 2),
      ],
    ],
    _ => const [],
  },
  text: type == MarkupType.text ? 'A text box that wraps, with Ünïcode, Кириллица and Ελληνικά.' : 'A comment',
  author: 'Ada',
  turns: turns,
  image: type == MarkupType.image || type == MarkupType.stamp
      ? img.encodePng(img.Image(width: 8, height: 8, numChannels: 4)..clear(img.ColorRgba8(20, 120, 90, 160)))
      : null,
);

void write(({int doc, List<Markup> marks}) m) {
  final doc = docAt(m.doc);
  for (final mark in m.marks) {
    withPage(doc, mark.page, (p) {
      writeMarkup(doc, p, mark, testFonts);
      settleAppearances(p);
    });
  }
}

List<Markup> read(({int doc, int page}) m) => readMarkup(docAt(m.doc), m.page);

void main() {
  setUpAll(startEngine);

  test('every mark survives a save and reopen', () async {
    final doc = await PdfDocument.openFile('test/fixtures/report.pdf');
    final before = await snap(doc, 1, 'before');
    var y = 640.0;
    final marks = [
      for (final t in MarkupType.values)
        if (t != MarkupType.other)
          make(t, () {
            final r = PdfRect(300, y, t == MarkupType.note ? 324 : 480, y - (t == MarkupType.text ? 60 : 24));
            y -= t == MarkupType.text ? 70 : 34;
            return r;
          }()),
    ];
    await onEngine(write, (doc: await doc.address, marks: marks));
    await doc.reloadPages(pageNumbersToReload: [1]);
    final after = await snap(doc, 1, 'marks', scale: 2);
    expect(after.length, isNot(before.length));

    final path = tempPath('marks.pdf');
    await onEngine((({int doc, String path}) m) => saveDocument(docAt(m.doc), m.path), (
      doc: await doc.address,
      path: path,
    ));
    await doc.dispose();

    final again = await PdfDocument.openFile(path);
    final found = {for (final m in await onEngine(read, (doc: await again.address, page: 1))) m.id: m};
    for (final m in marks) {
      final f = found[m.id]!;
      expect(f.type, m.type, reason: m.id);
      expect(f.text, m.text);
      expect(f.author, 'Ada');
      expect(f.color, m.color, reason: m.id);
      expect(f.opacity, closeTo(m.opacity, 0.01));
      expect(f.rect.left, closeTo(m.rect.left, 1), reason: m.id);
      expect(f.rect.top, closeTo(m.rect.top, 1), reason: m.id);
      expect(f.quads.length, m.quads.length);
      if (m.strokes.isNotEmpty) expect(f.strokes.first.length, m.strokes.first.length, reason: m.id);
    }
    await again.dispose();
    File(path).copySync('build/shots/engine/marks.pdf');
  });

  test('marks land in the right place on turned and cropped pages', () async {
    final doc = await PdfDocument.openFile('test/fixtures/odd.pdf');
    for (var page = 1; page <= 5; page++) {
      final turns = doc.pages[page - 1].rotation.index;
      await onEngine(write, (
        doc: await doc.address,
        marks: [
          make(
            MarkupType.text,
            turns.isOdd ? const PdfRect(100, 300, 160, 120) : const PdfRect(100, 160, 280, 100),
            page: page,
            turns: turns,
          ),
          make(MarkupType.rectangle, const PdfRect(10, 60, 60, 10), page: page),
          make(MarkupType.note, const PdfRect(200, 60, 224, 36), page: page, turns: turns),
          make(MarkupType.image, const PdfRect(250, 60, 290, 20), page: page, turns: turns),
        ],
      ));
      await doc.reloadPages(pageNumbersToReload: [page]);
      await snap(doc, page, 'odd-$page');
      final found = await onEngine(read, (doc: await doc.address, page: page));
      expect(found.firstWhere((m) => m.type == MarkupType.rectangle).rect.left, closeTo(10, 0.01));
    }
    await doc.dispose();
  });

  test("a comment leaves another app's drawing alone", () async {
    final doc = await PdfDocument.openFile('test/fixtures/report.pdf');
    final at = await doc.address;
    const look = '1 1 1 rg 200 36 24 24 re f 0.6 0.2 0.52 rg 202 38 20 20 re f';
    // A note as other apps make them: a purple icon on white, with none of our own keys.
    await onEngine((int d) {
      withPage(docAt(d), 1, (page) {
        using((a) {
          final annot = pdf.FPDFPage_CreateAnnot(page, FPDF_ANNOT_TEXT);
          pdf.FPDFAnnot_SetStringValue(annot, a.bytes('NM'), a.wide('theirs'));
          pdf.FPDFAnnot_SetStringValue(annot, a.bytes('T'), a.wide('Jamie'));
          pdf.FPDFAnnot_SetStringValue(annot, a.bytes('RC'), a.wide('<body><p>Old words</p></body>'));
          final r = a<FS_RECTF>();
          r.ref
            ..left = 200
            ..top = 60
            ..right = 224
            ..bottom = 36;
          pdf.FPDFAnnot_SetRect(annot, r);
          pdf.FPDFAnnot_SetAP(annot, FPDF_ANNOT_APPEARANCEMODE_NORMAL, a.wide(look));
          pdf.FPDFPage_CloseAnnot(annot);
        });
      });
    }, at);
    final theirs = (await onEngine(read, (doc: at, page: 1))).single;
    expect(theirs.color, 0x993385);

    const engine = Engine(testFonts);
    final edited = theirs.copyWith(text: 'Agreed <now>');
    expect(edited.looksLike(theirs), isTrue);
    expect(edited.copyWith(color: 0).looksLike(theirs), isFalse);
    await engine.applyMarkup(doc, MarkupChange(remove: [theirs], add: [edited]));
    final again = (await onEngine(read, (doc: at, page: 1))).single;
    expect((again.text, again.author, again.color), ('Agreed <now>', 'Jamie', 0x993385));
    final (drawn, styled) = await onEngine(
      (int d) => withPage(docAt(d), 1, (page) {
        final annot = pdf.FPDFPage_GetAnnot(page, pdf.FPDFPage_GetAnnotCount(page) - 1);
        final out = using(
          (a) => (
            readWide((b, n) => pdf.FPDFAnnot_GetAP(annot, FPDF_ANNOT_APPEARANCEMODE_NORMAL, b, n)),
            readWide((b, n) => pdf.FPDFAnnot_GetStringValue(annot, a.bytes('RC'), b, n)),
          ),
        );
        pdf.FPDFPage_CloseAnnot(annot);
        return out;
      }),
      at,
    );
    expect(drawn, look);
    expect(styled, contains('Agreed &lt;now&gt;'));
    await doc.dispose();
  });

  test('deleting removes the mark', () async {
    final doc = await PdfDocument.openFile('test/fixtures/report.pdf');
    final at = await doc.address;
    await onEngine(write, (doc: at, marks: [make(MarkupType.pen, const PdfRect(10, 60, 60, 10))]));
    expect(await onEngine(read, (doc: at, page: 1)), hasLength(1));
    await onEngine((int d) => withPage(docAt(d), 1, (p) => deleteMarkup(p, 'id-pen')), at);
    expect(await onEngine(read, (doc: at, page: 1)), isEmpty);
    await doc.dispose();
  });
}
