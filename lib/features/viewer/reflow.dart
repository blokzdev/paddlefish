import 'dart:math';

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
  _Line(this.text, List<PdfRect> letters)
    : box = letters.reduce((a, b) => a.merge(b)),
      size = (letters.map((b) => b.height).toList()..sort())[letters.length * 4 ~/ 5];
  final String text;
  final PdfRect box;

  /// How tall its tall letters are. Not the box: one bracket or quote mark would make that taller.
  final double size;
}

List<_Line> _linesOf(PdfPageText page) {
  final lines = <_Line>[], full = page.fullText;
  var start = 0;
  void take(int end) {
    // Some words split over two lines come with a mark of their own in place of the hyphen.
    final raw = full.substring(start, end).replaceAll('\u0002', '\u00ad');
    final text = raw.replaceAll(RegExp(r'[\s\u0000-\u001f]+'), ' ').replaceAll(RegExp(r'\u00ad(?=\S)'), '').trim();
    if (text.isEmpty) return;
    final boxes = [
      for (var i = start; i < end && i < page.charRects.length; i++)
        if (full[i].trim().isNotEmpty) page.charRects[i],
    ];
    if (boxes.isNotEmpty) lines.add(_Line(text, boxes));
  }

  for (var i = 0; i < full.length; i++) {
    if (full[i] != '\n') continue;
    take(i);
    start = i + 1;
  }
  take(full.length);
  return lines;
}

/// The lines set apart at the very top and bottom of a page, where running titles and page numbers live. Numbers are left
/// out, so that "Page 12" and "Page 13" come out the same.
Set<String> edgesOf(PdfPageText page) => {for (final l in _edges(_linesOf(page))) _plain(l.text)};

double _usualSize(List<_Line> lines) => (lines.map((l) => l.size).toList()..sort())[lines.length ~/ 2];

/// Up to three small lines at either end, if there is a gap between them and the rest.
Set<_Line> _edges(List<_Line> lines) {
  if (lines.length < 3) return const {};
  final usual = _usualSize(lines), down = [...lines]..sort((a, b) => b.box.top.compareTo(a.box.top));
  Iterable<_Line> from(List<_Line> ordered) {
    for (var n = 3; n > 0; n--) {
      if (n >= ordered.length) continue;
      final a = ordered[n - 1].box, b = ordered[n].box;
      final gap = max(a.bottom - b.top, b.bottom - a.top);
      final small = ordered.take(n).every((l) => l.size < usual * 1.28 && l.text.length < 160);
      if (gap > usual * 0.8 && small) return ordered.take(n);
    }
    return const [];
  }

  return {...from(down), ...from(down.reversed.toList())};
}

String _plain(String text) => text.toLowerCase().replaceAll(RegExp(r'\d+'), '#');

final _item = RegExp(r'^([•◦▪‣·–—*-]|\(?\d{1,3}[.)]|\(?[a-zA-Z][.)]) ');

/// As in a table of contents, where only the numbers tell the lines apart.
final _entry = RegExp(r'^\d{1,3} \p{Lu}', unicode: true);
final _split = RegExp(r'\p{L}[-\u00ad\u2010]$', unicode: true);
final _lower = RegExp(r'^\p{Ll}', unicode: true);
final _finished = RegExp(r'[.!?:;…]["”’)\]]*$');

/// Turns a page of positioned text into paragraphs and headings that can be laid out at any size.
///
/// PDFs don't say where paragraphs are, so we look for the same clues a reader does: a gap, a short last line, an
/// indent, or a change in size. [running] are lines to leave out at the edges of the page: see [edgesOf].
List<TextBlock> reflow(PdfPageText page, {Set<String> running = const {}}) {
  final lines = _linesOf(page);
  if (running.isNotEmpty) {
    final edges = _edges(lines);
    lines.removeWhere((l) => edges.contains(l) && running.contains(_plain(l.text)));
  }
  if (lines.isEmpty) return const [];

  final usual = _usualSize(lines);

  bool isBig(_Line line) => line.size > usual * 1.28 && line.text.length < 160;

  /// Where the column around line [i] begins and ends, going by the lines near it that start at about the same place.
  /// Titles don't count, and a few lines may stick out: either can go over two columns.
  (double, double) columnOf(int i) {
    final near = [
      for (var j = max(0, i - 12); j < min(lines.length, i + 13); j++)
        if (j == i || (!isBig(lines[j]) && (lines[j].box.left - lines[i].box.left).abs() < usual * 3)) lines[j].box,
    ];
    final rights = near.map((b) => b.right).toList()..sort();
    return (near.map((b) => b.left).reduce(min), rights[((rights.length - 1) * 0.8).ceil()]);
  }

  final blocks = <TextBlock>[];
  final words = StringBuffer();
  var heading = false;

  void close() {
    if (words.isNotEmpty) blocks.add(TextBlock('$words', heading: heading));
    words.clear();
  }

  for (final (i, line) in lines.indexed) {
    final big = isBig(line);
    if (i > 0) {
      final previous = lines[i - 1], gap = previous.box.bottom - line.box.top;
      final (left, right) = columnOf(i - 1);
      final short = previous.box.right < left + (right - left) * 0.72;
      // At the top of the next column a paragraph may simply go on.
      final nextColumn = gap < -usual * 1.5;
      final breaks =
          big != heading ||
          short ||
          _item.hasMatch(line.text) ||
          (_entry.hasMatch(line.text) && previous.box.right < left + (right - left) * 0.9) ||
          (nextColumn
              ? _finished.hasMatch(previous.text) || !_lower.hasMatch(line.text)
              : gap > usual * 1.1 || line.box.left > previous.box.left + usual * 0.9);
      if (breaks) close();
    }
    heading = big;
    if (words.isNotEmpty) {
      final soFar = '$words';
      if (_split.hasMatch(soFar) && _lower.hasMatch(line.text)) {
        words
          ..clear()
          ..write(soFar.substring(0, soFar.length - 1));
      } else {
        words.write(' ');
      }
    }
    words.write(line.text);
  }
  close();
  return blocks;
}
