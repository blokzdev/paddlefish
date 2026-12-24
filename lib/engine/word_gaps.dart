/// Words that a text reader ran together, although they stand apart on the paper.
library;

import 'dart:math';
import 'dart:typed_data';

import 'read_engine.dart';

/// [words], with those taken apart that have a gap in [picture] like the ones between the words around them. Only a word
/// whose reader says where its letters are can be.
List<SeenWord> takeApart(ScanPicture picture, List<SeenWord> words) {
  final inks = [for (final w in words) _Ink.of(picture, w)];

  /// How far it is from one word of a line to the next, by the number of the line.
  final spaces = <int, List<double>>{};
  for (var i = 1; i < words.length; i++) {
    final a = inks[i - 1], b = inks[i];
    if (a == null || b == null || a.word.line != b.word.line) continue;
    final space = b.start - a.end;
    if (space > 0 && space < a.height * 2) (spaces[b.word.line] ??= []).add(space / a.height);
  }
  if (spaces.isEmpty) return words;
  final usual = _middle([for (final of in spaces.values) ...of]);
  return [
    for (final (i, w) in words.indexed)
      if (inks[i] case final ink?)
        ...ink.apart(switch (spaces[w.line]) {
          final own? when own.length > 1 => _middle(own),
          _ => usual,
        })
      else
        w,
  ];
}

double _middle(List<double> of) => (of..sort())[of.length ~/ 2];

/// Where along a word there is ink.
class _Ink {
  _Ink(this.word, this.width, this.height, this.gaps, this._first, this._last);
  final SeenWord word;
  final double width, height;

  /// Columns without ink between others with some, counted from where the word starts.
  final List<({int from, int to})> gaps;
  final int _first, _last;

  /// Places along the line that the word stands on.
  double get start => _along(word.corners[0], word.corners[1]) + _first;
  double get end => _along(word.corners[0], word.corners[1]) + _last + 1;
  double _along(double x, double y) => (x * _acrossX + y * _acrossY) / width;
  double get _acrossX => word.corners[2] - word.corners[0];
  double get _acrossY => word.corners[3] - word.corners[1];

  static _Ink? of(ScanPicture picture, SeenWord word) {
    final [ax, ay, bx, by, _, _, dx, dy] = word.corners;
    final width = _far(bx - ax, by - ay), height = _far(dx - ax, dy - ay);
    // Every second row of large letters says enough.
    final step = height > 30 ? 2 : 1, columns = width.floor(), rows = height ~/ step;
    if (columns < 4 || rows < 6) return null;
    final light = Uint8List(columns * rows), often = List.filled(256, 0);
    for (var c = 0, i = 0; c < columns; c++) {
      for (var r = 0; r < rows; r++, i++) {
        final x = (ax + (bx - ax) * c / width + (dx - ax) * r * step / height).round();
        final y = (ay + (by - ay) * c / width + (dy - ay) * r * step / height).round();
        final isInside = x >= 0 && y >= 0 && x < picture.width && y < picture.height;
        often[light[i] = isInside ? picture.pixels[y * picture.width + x] : 255]++;
      }
    }
    var paper = 0;
    for (var seen = 0; seen < light.length * 3 / 4; paper++) {
      seen += often[paper];
    }
    final contrast = paper - often.indexWhere((n) => n > 0);
    if (contrast < 40) return null;
    final ink = paper - contrast * 0.35, gaps = <({int from, int to})>[];
    int? first;
    var last = 0;
    for (var c = 0; c < columns; c++) {
      var dark = 0;
      for (var i = c * rows; i < (c + 1) * rows; i++) {
        if (light[i] < ink) dark++;
      }
      // One alone is a speck.
      if (dark * step < 2) continue;
      if (first != null && c > last + 1) gaps.add((from: last + 1, to: c));
      first ??= c;
      last = c;
    }
    return first == null ? null : _Ink(word, width, height, gaps, first, last);
  }

  /// The words in this one, if those around it stand [space] apart, as a share of their height.
  List<SeenWord> apart(double space) {
    final text = word.text, letters = word.letters;
    if (letters.length != text.length) return [word];
    final [ax, ay, ...] = word.corners;
    final places = [for (final (x, y) in letters) ((x - ax) * _acrossX + (y - ay) * _acrossY) / width];
    final wide = <({int from, int to, int letter})>[];
    var next = 0.0;
    for (final gap in gaps) {
      final letter = places.indexWhere((p) => p > (gap.from + gap.to) / 2), size = (gap.to - gap.from) / height;
      // Measured on 171 real documents: half a space finds nine of ten, and gaps in words stay below it. But a 1 often has
      // almost a space beside it, and a number in pieces is worse than two in one.
      final digits = letter < 1 ? 2 : _digit.allMatches(text.substring(letter - 1, letter + 1)).length;
      if (digits < 2 && size > space * (digits == 1 ? 0.8 : 0.5)) {
        wide.add((from: gap.from, to: gap.to, letter: letter));
      } else {
        next = max(next, size);
      }
    }
    // Letters that are set wide apart are one word all the same.
    if (wide.isEmpty || wide.length * 3 > text.length || wide.any((g) => (g.to - g.from) / height < next * 1.3)) {
      return [word];
    }
    final parts = <SeenWord>[];
    var letter = 0, from = 0.0;
    for (final end in [...wide, (from: width.round(), to: 0, letter: text.length)]) {
      final part = text.substring(letter, end.letter);
      if (part.isNotEmpty) {
        parts.add(SeenWord(part, word.line, _piece(from, end.from.toDouble()), letters.sublist(letter, end.letter)));
      }
      (letter, from) = (end.letter, end.to.toDouble());
    }
    return parts;
  }

  static final _digit = RegExp(r'\d');

  List<double> _piece(double from, double to) {
    final [ax, ay, _, _, _, _, dx, dy] = word.corners;
    final (fx, fy) = (_acrossX * from / width, _acrossY * from / width);
    final (tx, ty) = (_acrossX * to / width, _acrossY * to / width);
    return [ax + fx, ay + fy, ax + tx, ay + ty, dx + tx, dy + ty, dx + fx, dy + fy];
  }
}

double _far(double x, double y) => sqrt(x * x + y * y);
