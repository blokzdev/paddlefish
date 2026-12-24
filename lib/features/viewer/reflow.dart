import 'dart:math';

import 'package:pdfrx_engine/pdfrx_engine.dart';

/// A run of text in reading order, rebuilt from where its characters sit on the page.
class TextBlock {
  const TextBlock(this.text, this.box, {this.heading = false});
  final String text;

  /// Where it is on the page.
  final PdfRect box;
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
  void take(int start, int end) {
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

  /// Takes what stands at the same height, one cell of a table after the other: words with a wide gap between them. A
  /// number on its own, as at the end of an entry in a table of contents, stays with its words.
  void takeRow(int end) {
    var from = start, last = -1;
    for (var i = start; i < end && i < page.charRects.length; i++) {
      if (full[i].trim().isEmpty) continue;
      final gap = last < 0 ? 0 : page.charRects[i].left - page.charRects[last].right;
      if (gap > page.charRects[i].height * 1.5 &&
          _letter.hasMatch(full.substring(from, i)) &&
          _letter.hasMatch(full.substring(i, end))) {
        take(from, i);
        from = i;
      }
      last = i;
    }
    take(from, end);
  }

  for (var i = 0; i < full.length; i++) {
    if (full[i] != '\n') continue;
    takeRow(i);
    start = i + 1;
  }
  takeRow(full.length);
  return lines;
}

/// Puts lines that are written into the page after what is below them back where they are read, as with a note beside a
/// list or a title that was added last. Columns stay one after the other: neither is below the other.
List<_Line> _inOrder(List<_Line> lines) {
  bool isUnder(PdfRect low, PdfRect high) {
    final shared = min(low.right, high.right) - max(low.left, high.left);
    return low.top <= high.bottom && shared > min(low.width, high.width) / 2;
  }

  final ordered = <_Line>[];
  for (final line in lines) {
    final at = ordered.indexWhere((l) => isUnder(l.box, line.box));
    at < 0 ? ordered.add(line) : ordered.insert(at, line);
  }
  return ordered;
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

final _letter = RegExp(r'\p{L}', unicode: true);

/// How headings begin.
final _title = RegExp(r'^["“(]?[\p{Lu}\d]', unicode: true);

/// Turns a page of positioned text into paragraphs and headings that can be laid out at any size.
///
/// PDFs don't say where paragraphs are, so we look for the same clues a reader does: a gap, a short last line, an
/// indent, or a change in size. [running] are lines to leave out at the edges of the page: see [edgesOf].
List<TextBlock> reflow(PdfPageText page, {Set<String> running = const {}}) {
  final lines = _inOrder(_linesOf(page));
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

  /// Many headings are hardly larger than the text, or only bolder, which the page doesn't tell us. What gives them away
  /// is that they are short, don't end like a sentence, and keep more distance from what is above than from the text
  /// that they are about.
  bool isTitle(int i) {
    final line = lines[i], next = lines.elementAtOrNull(i + 1);
    if (isBig(line)) return true;
    if (next == null || isBig(next) || line.text.length > 70 || !_title.hasMatch(line.text)) return false;
    if (_finished.hasMatch(line.text) || line.text.endsWith(',') || _item.hasMatch(line.text)) return false;
    // Not a cell of a table, nor a label.
    final letters = _letter.allMatches(line.text).length;
    if (letters < 4 || letters < line.text.length * 0.6 || next.text.length <= 30) return false;
    final below = line.box.bottom - next.box.top;
    final (left, right) = columnOf(i + 1);
    final leads = below.abs() < usual * 1.6 && (next.box.left - line.box.left).abs() < usual * 1.5;
    if (!leads || line.box.right > left + (right - left) * 0.85) return false;
    final above = i == 0 ? double.infinity : lines[i - 1].box.bottom - line.box.top;
    // The top of a column has nothing above it.
    final extra = above < -usual * 1.5 ? double.infinity : above - below;
    final reach = (next.box.right - left) / (right - left), after = lines.elementAtOrNull(i + 2)?.text.length ?? 0;
    if (line.size > usual * 1.1 && reach > 0.6) return extra > 0;
    if (line.size < usual * 0.95 || after <= 20 || !_title.hasMatch(next.text)) return false;
    // On its own, with as much room around it as there is between paragraphs. In a list, all lines have that.
    if (below > usual * 0.8 && reach > 0.6) {
      final further = lines.elementAtOrNull(i + 2)?.box;
      final isListed = further != null && (next.box.bottom - further.top - below).abs() < usual * 0.2;
      return extra > -usual * 0.1 && !isListed;
    }
    return extra > usual * 0.4 && reach > 0.8 && next.text.length > 40;
  }

  final blocks = <TextBlock>[];
  final words = StringBuffer();
  var heading = false, box = lines.first.box;

  void close() {
    if (words.isNotEmpty) blocks.add(TextBlock('$words', box, heading: heading));
    words.clear();
  }

  for (final (i, line) in lines.indexed) {
    final big = isTitle(i);
    if (i > 0) {
      final previous = lines[i - 1], gap = previous.box.bottom - line.box.top;
      final (left, right) = columnOf(i - 1);
      // In narrow columns a line may just have had no room for the next word.
      final word = line.text.split(' ').first.length * line.box.width / line.text.length;
      final hadRoom = previous.box.right + usual * 0.3 + word < right;
      final isNew = _finished.hasMatch(previous.text) && !_lower.hasMatch(line.text);
      final short = previous.box.right < left + (right - left) * 0.72 && (hadRoom || isNew);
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
    box = words.isEmpty ? line.box : box.merge(line.box);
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
