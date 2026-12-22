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
