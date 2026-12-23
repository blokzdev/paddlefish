import 'package:flutter_test/flutter_test.dart';
import 'package:paddlefish/features/viewer/page_moves.dart';
import 'package:paddlefish/features/viewer/search_model.dart';
import 'package:paddlefish/features/viewer/search_results.dart';
import 'package:pdfrx_engine/pdfrx_engine.dart';

void main() {
  bool finds(String typed, String text) => SearchModel.patternFor(typed)!.hasMatch(text);

  test('finds words however the page has them', () {
    expect(finds('River', 'the RIVER was low'), isTrue);
    expect(finds('gravel bars', 'most of the gravel\r\nbars'), isTrue);
    expect(finds('position', 'each net posi-\r\ntion twice'), isTrue);
    expect(finds("don't", 'they don’t know'), isTrue);
    expect(finds('"low river"', 'a “low river” is'), isTrue);
    expect(finds('2019-2024', 'from 2019–2024'), isTrue);
    expect(finds('ÉTÉ', 'cet été'), isTrue);
  });

  test('takes everything typed literally', () {
    expect(finds('a.b', 'axb'), isFalse);
    expect(finds('(4) + 1', 'is (4) + 1'), isTrue);
    expect(finds(r'$5 [each]', r'costs $5 [each]'), isTrue);
    expect(SearchModel.patternFor('  '), isNull);
  });

  test('shows a match with the words around it', () {
    const text = 'The crew could walk most of the gravel bars without getting their boots wet that whole long autumn.';
    final at = text.indexOf('gravel');
    final (before, found, after) = around(text, at, at + 6, reach: 20);
    expect(before, '…walk most of the ');
    expect(found, 'gravel');
    expect(after, ' bars without…');
  });

  test('finds the column a spot is in', () {
    // Words of 40 points with some room between them, as they come from a page.
    final lines = [
      for (var y = 700.0; y > 600; y -= 12)
        for (final left in [50.0, 310.0])
          for (var x = left; x < left + 200; x += 47.5) PdfRect(x, y, x + 40, y - 10),
    ];
    expect(columnAt(lines, const PdfPoint(100, 650)), const PdfRect(50, 700, 280, 594));
    expect(columnAt(lines, const PdfPoint(400, 650)), const PdfRect(310, 700, 540, 594));
    expect(columnAt(lines, const PdfPoint(100, 100)), isNull);
  });
}
