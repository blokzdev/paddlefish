import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:paddlefish/engine/engine.dart';
import 'package:paddlefish/features/scan/scan_reader.dart';

void main() {
  /// A page with these lines, the first one twice as high as the others.
  PageReading page(List<String> lines) => PageReading(ScanPicture(1, Uint8List(0), 1000, 1400, 0), [
    for (final (i, line) in lines.indexed)
      for (final (j, word) in line.split(' ').indexed)
        SeenWord(word, i, [
          for (final (x, y) in const [(0, 0), (1, 0), (1, 1), (0, 1)]) ...[
            j * 120.0 + x * 110,
            i * 60.0 + y * (i == 0 ? 40 : 20),
          ],
        ]),
  ]);

  const text = ['Please find the two reports of the survey crew', 'which were asked for in autumn, and the photos'];

  test('a scan is called what stands largest at its top', () {
    expect(titleOf(page(['Survey notes, autumn 2026', ...text])), 'Survey notes, autumn 2026');
    expect(titleOf(page(['Q&A for the crew', ...text])), 'Q&A for the crew');
  });

  test('misread letters are no name', () {
    for (final line in ['ooces «= Peproved Projects', 'ror 5 aan [== eum', 'br. 5. Py. elu', '— = |']) {
      expect(titleOf(page([line, ...text])), isNot(contains(line.split(' ').first)), reason: line);
    }
    // Nor is a good line on a page that is otherwise a mess.
    expect(titleOf(page(['Survey notes', 'xK3 jJ7q wQe9 pLp0o zZz1 mM8n', 'rR5t vVb2 kKk9 lL0p oOo3 hHh7'])), isNull);
  });
}
