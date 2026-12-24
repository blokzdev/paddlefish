import 'package:flutter_test/flutter_test.dart';
import 'package:paddlefish/features/viewer/reflow.dart';
import 'package:pdfrx_engine/pdfrx_engine.dart';

import 'engine/support.dart';

/// Lays lines out the way a page would: (text, left, top, height).
PdfPageText page(List<(String, double, double, double)> lines) {
  final text = StringBuffer(), boxes = <PdfRect>[];
  for (final (line, left, top, height) in lines) {
    for (var i = 0; i < line.length; i++) {
      boxes.add(PdfRect(left + i * 5, top, left + i * 5 + 5, top - height));
    }
    text.writeln(line);
    boxes.add(PdfRect(left, top, left, top - height));
  }
  return PdfPageText(pageNumber: 1, fullText: '$text', charRects: boxes, fragments: const []);
}

void main() {
  test('joins lines into paragraphs and keeps headings apart', () {
    final blocks = reflow(
      page([
        ('The low river', 50, 700, 18),
        ('The crew walked the gravel bars before the', 50, 660, 10),
        ('rain came, and logged every net posi-', 50, 648, 10),
        ('tion twice.', 50, 636, 10),
        ('A second paragraph starts after a short line.', 50, 624, 10),
      ]),
    );
    expect(blocks.map((b) => '$b'), [
      '# The low river',
      'The crew walked the gravel bars before the rain came, and logged every net position twice.',
      'A second paragraph starts after a short line.',
    ]);
  });

  test('knows headings that are no larger than the text', () async {
    await startEngine();
    final news = await PdfDocument.openFile('test/fixtures/news.pdf');
    final blocks = reflow(await news.pages.first.loadStructuredText());
    printOnFailure(blocks.join('\n'));
    expect([
      for (final b in blocks)
        if (b.heading) b.text,
    ], containsAll(['Eleven boats', 'Dates', 'Club dinner']));
    await news.dispose();
  });

  test('knows a list from headings, and a cell with several lines from several cells', () async {
    await startEngine();
    final guide = await PdfDocument.openFile('tool/store/documents/guide.pdf');
    final table = reflow(await guide.pages[3].loadStructuredText()),
        list = reflow(await guide.pages[5].loadStructuredText());
    printOnFailure([...table, ...list].join('\n'));
    expect(table.map((b) => b.text), containsAll(['Open, deep water', 'Great blue heron', 'Shallows, at the edge']));
    expect(
      [
        for (final b in list)
          if (b.heading) b.text,
      ],
      ['Before you push off', 'If you tip over'],
    );
    await guide.dispose();
  });

  test('keeps list items on their own', () {
    final blocks = reflow(
      page([
        ('Bring these things with you:', 50, 700, 10),
        ('1. Waders and dry socks', 50, 688, 10),
        ('2. A tape measure', 50, 676, 10),
      ]),
    );
    expect(blocks, hasLength(3));
  });

  test('reads columns one after the other, and paragraphs across them', () {
    final blocks = reflow(
      page([
        ('A title that is much wider than one of the columns', 50, 720, 18),
        ('The first column holds some', 50, 690, 10),
        ('words that run on to the very', 50, 678, 10),
        ('end of it and then carry on', 50, 666, 10),
        ('at the top of the second one', 220, 690, 10),
        ('until they stop.', 220, 678, 10),
        ('Here a new paragraph begins,', 220, 666, 10),
        ('and it is the last.', 220, 654, 10),
      ]),
    );
    expect(blocks.map((b) => '$b'), [
      '# A title that is much wider than one of the columns',
      'The first column holds some words that run on to the very end of it and then carry on '
          'at the top of the second one until they stop.',
      'Here a new paragraph begins, and it is the last.',
    ]);
  });

  test('reads from the top, whatever was written into the page first', () {
    final blocks = reflow(
      page([
        ('See you at the river, and thank you.', 50, 600, 10),
        ('Bring a boat. Bring a paddle as well.', 50, 660, 10),
        ('Beside all this there is a note.', 300, 660, 10),
        ('What to bring', 50, 700, 18),
      ]),
    );
    expect(blocks.map((b) => b.text), [
      'What to bring',
      'Bring a boat. Bring a paddle as well.',
      'See you at the river, and thank you.',
      'Beside all this there is a note.',
    ]);
  });

  test('leaves out running titles and page numbers', () {
    PdfPageText numbered(int n) => page([
      ('River survey $n', 50, 760, 8),
      ('Total', 50, 700, 10),
      ('What is on page number $n stays,', 50, 688, 10),
      ('since it is not at the edge.', 50, 676, 10),
      ('$n', 300, 40, 8),
    ]);
    final blocks = reflow(numbered(4), running: edgesOf(numbered(5)));
    expect(blocks.map((b) => '$b').join(' '), 'Total What is on page number 4 stays, since it is not at the edge.');
    expect(reflow(numbered(4)).first.text, 'River survey 4');
  });

  test('reads a real page', () async {
    await startEngine();
    final doc = await PdfDocument.openFile('test/fixtures/report.pdf');
    final blocks = reflow(await doc.pages.first.loadStructuredText());
    await doc.dispose();
    expect(blocks.first.heading, isTrue);
    expect(blocks[1].text, startsWith('The river was low'));
    expect(blocks[1].text, endsWith('on the tablet.'));
  });
}
