import 'dart:math';

import 'package:pdfrx_engine/pdfrx_engine.dart';

/// One box per line for the characters from [start] up to [end], as text marks need.
List<PdfRect> lineBoxes(PdfPageText text, int start, int end) {
  final lines = <PdfRect>[];
  for (var i = max(0, start); i < min(end, text.charRects.length); i++) {
    final c = text.charRects[i];
    if (c.width <= 0 || c.height <= 0 || text.fullText[i].trim().isEmpty) continue;
    final last = lines.lastOrNull;
    if (last != null && _sameLine(last, c)) {
      lines.last = last.merge(c);
    } else {
      lines.add(c);
    }
  }
  return lines;
}

bool _sameLine(PdfRect line, PdfRect c) {
  final overlap = min(line.top, c.top) - max(line.bottom, c.bottom);
  // A new column can sit at the same height, so a big jump also starts a new box.
  return overlap > min(line.height, c.height) * 0.5 && c.left - line.right < line.height * 4 && c.right > line.left;
}

/// Index of the character nearest to [at], or null when the page has no text close by.
int? characterNear(PdfPageText text, PdfPoint at, {double reach = 40}) {
  int? best;
  var least = double.infinity;
  for (var i = 0; i < text.charRects.length; i++) {
    final c = text.charRects[i];
    if (c.width <= 0 || text.fullText[i].trim().isEmpty) continue;
    final dx = max(0.0, max(c.left - at.x, at.x - c.right));
    final dy = max(0.0, max(c.bottom - at.y, at.y - c.top));
    // Being on the right line matters more than being near along it.
    final d = dx + dy * 4;
    if (d < least) (least, best) = (d, i);
  }
  return least <= reach * 4 ? best : null;
}

/// The run of characters, start and end, between two points on the page. Null where there is no text nearby.
(int, int)? wordsBetween(PdfPageText text, PdfPoint from, PdfPoint to) {
  final a = characterNear(text, from), b = characterNear(text, to);
  return a == null || b == null ? null : (min(a, b), max(a, b) + 1);
}

/// Stretches a run of characters to whole words: nobody means to mark half of one. Scripts that write without spaces
/// have no words to go by and keep the run as it is.
(int, int) wholeWords(PdfPageText text, int start, int end) {
  final s = text.fullText;
  bool joined(int i) => i > 0 && i < s.length && _inWord.hasMatch(s[i - 1]) && _inWord.hasMatch(s[i]);
  while (joined(start)) {
    start--;
  }
  while (joined(end)) {
    end++;
  }
  return (start, end);
}

final _inWord = RegExp(
  r"(?![\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Thai}\p{Script=Khmer}\p{Script=Lao}])[\p{L}\p{M}\p{N}'’]",
  unicode: true,
);

/// The words under [quads], for showing what a highlight covers.
String wordsUnder(PdfPageText text, List<PdfRect> quads) {
  final out = StringBuffer();
  var gap = false;
  for (var i = 0; i < text.charRects.length && i < text.fullText.length; i++) {
    final c = text.charRects[i], x = c.center.x, y = c.center.y;
    // Line breaks have no place of their own, but they do part words.
    if (text.fullText[i].trim().isEmpty) {
      gap = true;
    } else if (quads.any((q) => x >= q.left && x <= q.right && y >= q.bottom && y <= q.top)) {
      if (gap && out.isNotEmpty) out.write(' ');
      gap = false;
      out.write(text.fullText[i]);
    }
  }
  return '$out';
}
