import 'package:flutter_test/flutter_test.dart';
import 'package:paddlefish/engine/engine.dart';
import 'package:pdfrx_engine/pdfrx_engine.dart' show PdfDocument;

import 'support.dart';

void main() {
  const engine = Engine(testFonts);
  setUpAll(startEngine);

  test('a signature shows on a field with a color of its own', () async {
    final doc = await PdfDocument.openFile('test/fixtures/claim.pdf');
    addTearDown(doc.dispose);
    final field = (await engine.readFields(doc)).firstWhere((f) => f.name == 'signed'), r = field.rect;
    Future<(int dark, int blue)> look(PdfDocument doc, String name) async {
      final page = await snap(doc, 1, name), height = doc.pages.first.height;
      var dark = 0, blue = 0;
      for (var y = (height - r.top).ceil() + 2; y < height - r.bottom - 2; y++) {
        for (var x = r.left.ceil() + 2; x < r.right - 2; x++) {
          final px = page.getPixel(x, y);
          if (px.r < 90) dark++;
          if (px.b - px.r > 20 && px.r > 150) blue++;
        }
      }
      return (dark, blue);
    }

    final before = await look(doc, 'signed-0');
    expect(before.$1, 0);
    expect(before.$2, greaterThan(4000), reason: 'the field is pale blue');
    final mark = Markup(
      id: Markup.newId(),
      type: MarkupType.signature,
      page: 1,
      rect: PdfRect(r.left + 10, r.top + 6, r.left + 110, r.bottom),
      color: 0x14213D,
      width: 3,
      strokes: [
        [PdfPoint(r.left + 12, r.bottom + 4), PdfPoint(r.left + 60, r.top + 2), PdfPoint(r.left + 108, r.bottom + 5)],
      ],
    );

    // Whether the field is empty or filled in, the signature shows, and so do the words.
    for (final answer in ['', 'Martin Osei']) {
      final form = tempPath('form.pdf'), clear = tempPath('clear.pdf'), signed = tempPath('signed.pdf');
      await engine.fillFields(doc, [(field, FieldChange.text(answer))], pages: {1});
      final words = (await look(doc, 'signed-words')).$1;
      final painted = await engine.paintedUnder(doc, {
        1: [mark.rect],
      });
      expect(painted[1], hasLength(1));
      await engine.save(doc, form);
      await engine.clearPaint(from: form, boxes: painted, to: clear);
      final open = await PdfDocument.openFile(clear);
      final (dark, blue) = await look(open, 'signed-1');
      expect(blue, 0);
      expect(dark, words == 0 ? 0 : greaterThan(words / 2), reason: 'letters have softer edges on white');
      await engine.applyMarkup(open, MarkupChange(add: [mark]));
      // Other viewers draw it from the file.
      await engine.save(open, signed);
      await open.dispose();
      final again = await PdfDocument.openFile(signed);
      expect((await look(again, 'signed-2')).$1, greaterThan(words + 60));
      expect((await engine.readFields(again)).firstWhere((f) => f.name == 'signed').value, answer);
      await again.dispose();
    }
  });
}
