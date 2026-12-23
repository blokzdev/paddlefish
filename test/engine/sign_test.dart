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
    await engine.applyMarkup(doc, MarkupChange(add: [mark]));
    expect((await look(doc, 'signed-1')).$1, greaterThan(60));

    // Other viewers draw it from the file.
    final path = tempPath('signed.pdf');
    await engine.save(doc, path);
    final again = await PdfDocument.openFile(path);
    addTearDown(again.dispose);
    expect((await look(again, 'signed-2')).$1, greaterThan(60));
    expect((await engine.readFields(again)).where((f) => f.name == 'signed'), hasLength(1));

    // Moved away or gone, it leaves the field as it was.
    await engine.applyMarkup(again, MarkupChange(remove: [mark]));
    expect(await look(again, 'signed-3'), before);
    // What someone typed is never hidden.
    await engine.fillFields(doc, [(field, const FieldChange.text('Martin Osei'))], pages: {1});
    await engine.applyMarkup(doc, MarkupChange(remove: [mark], add: [mark.copyWith(color: 0x1D3FA8)]));
    expect((await look(doc, 'signed-4')).$1, greaterThan(60));
  });
}
