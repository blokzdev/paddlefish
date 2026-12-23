import 'package:flutter_test/flutter_test.dart';
import 'package:paddlefish/features/viewer/night.dart';
import 'package:pdfrx_engine/pdfrx_engine.dart';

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
}
