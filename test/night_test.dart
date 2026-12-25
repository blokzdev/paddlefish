import 'package:flutter_test/flutter_test.dart';
import 'package:paddlefish/features/viewer/night.dart';
import 'package:paddlefish/features/viewer/night_document.dart';
import 'package:pdfrx/pdfrx.dart';

import 'engine/support.dart';

void main() {
  setUpAll(startEngine);

  // Scans need their picture darkened. Text, photos and drawings must not have theirs turned into negatives.
  for (final (name, scan) in const [('scan', true), ('report', false), ('rich', false), ('form', false)]) {
    test('$name is ${scan ? '' : 'not '}a picture of paper', () async {
      final document = await PdfDocument.openFile('test/fixtures/$name.pdf');
      addTearDown(document.dispose);
      expect(await isPaperPictured(document), scan);
    });
  }

  test('what is written in a field turns light, and paper stays dark', () async {
    final document = await PdfDocument.openFile('test/fixtures/form.pdf');
    addTearDown(document.dispose);
    Future<PdfImage> atNight(PdfDocument d) async =>
        (await nightText.toneCurve!.run<Future<PdfImage?>>(() => d.pages.first.render(flags: nightText.renderFlags)))!;
    int light(PdfImage image) => [
      for (var i = 0; i < image.pixels.length; i += 4)
        if (image.pixels[i] > 190 && image.pixels[i + 1] > 190 && image.pixels[i + 2] > 190) i,
    ].length;
    final before = await atNight(document), after = await atNight(NightDocument(document, photosOn: (_) => const []));
    addTearDown(before.dispose);
    addTearDown(after.dispose);
    // The fields themselves were bright before, and "North" was dark on them.
    expect(light(after), lessThan(light(before)));
    expect(after.pixels.take(3), [18, 18, 18]);
  });
}
