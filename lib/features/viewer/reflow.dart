import 'package:pdfrx_engine/pdfrx_engine.dart';

/// A run of text in reading order, rebuilt from where its characters sit on the page.
class TextBlock {
  const TextBlock(this.text, {this.heading = false});
  final String text;
  final bool heading;

  @override
  String toString() => heading ? '# $text' : text;
}

class _Line {
  _Line(this.text, this.box);
  final String text;
  final PdfRect box;
}

/// Turns a page of positioned text into paragraphs and headings that can be laid out at any size.
///
/// PDFs don't say where paragraphs are, so we look for the same clues a reader does: a gap, a short last line, an
/// indent, or a change in size.
List<TextBlock> reflow(PdfPageText page) {
  final lines = <_Line>[];
  var start = 0;
  final full = page.fullText;
  void take(int end) {
    final raw = full.substring(start, end);
    final text = raw.replaceAll(RegExp(r'[\s\u0000-\u001f]+'), ' ').trim();
    if (text.isNotEmpty) {
      final boxes = [
        for (var i = start; i < end && i < page.charRects.length; i++)
          if (full[i].trim().isNotEmpty) page.charRects[i],
      ];
      if (boxes.isNotEmpty) lines.add(_Line(text, boxes.reduce((a, b) => a.merge(b))));
    }
  }

  for (var i = 0; i < full.length; i++) {
    if (full[i] == '\n') {
      take(i);
      start = i + 1;
    }
  }
  take(full.length);
  if (lines.isEmpty) return const [];

  final heights = lines.map((l) => l.box.height).toList()..sort();
  final usual = heights[heights.length ~/ 2];
  final right = lines.map((l) => l.box.right).reduce((a, b) => a > b ? a : b);
  final left = lines.map((l) => l.box.left).reduce((a, b) => a < b ? a : b);
  final column = right - left;

  final blocks = <TextBlock>[];
  final words = StringBuffer();
  var heading = false;
  _Line? last;

  void close() {
    if (words.isNotEmpty) blocks.add(TextBlock(words.toString(), heading: heading));
    words.clear();
  }

  for (final line in lines) {
    final big = line.box.height > usual * 1.28 && line.text.length < 160;
    final previous = last;
    if (previous != null) {
      final gap = previous.box.bottom - line.box.top;
      final breaks =
          big != heading ||
          gap > usual * 1.1 ||
          gap < -usual * 1.5 ||
          line.box.left > previous.box.left + usual * 0.9 ||
          previous.box.right < left + column * 0.72 ||
          RegExp(r'^([•◦▪‣·–—*-]|\(?\d{1,3}[.)]|\(?[a-zA-Z][.)]) ').hasMatch(line.text);
      if (breaks) close();
    }
    heading = big;
    if (words.isNotEmpty) {
      final soFar = words.toString();
      final hyphenated = RegExp(r'\p{L}[-\u00ad\u2010]$', unicode: true).hasMatch(soFar);
      if (hyphenated && RegExp(r'^\p{Ll}', unicode: true).hasMatch(line.text)) {
        words
          ..clear()
          ..write(soFar.substring(0, soFar.length - 1));
      } else {
        words.write(' ');
      }
    }
    words.write(line.text);
    last = line;
  }
  close();
  return blocks;
}
