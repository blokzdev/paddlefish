/// Words that are part of a picture, as in a scan: how they look, taking them off the paper, and moving them on it.
library;

import 'dart:math';
import 'dart:typed_data';

import 'package:collection/collection.dart';
import 'package:image/image.dart' as img;

import 'fonts.dart';
import 'ink.dart';
import 'native.dart';
import 'page_parts.dart' show TextLook;

/// A word on a line, from where its first letter starts to where its last one ends.
typedef InkWord = ({String text, double start, double end});

/// A line of words in a picture. It runs along ([ux], [uy]), and its letters are somewhere from [low] to [high].
class InkLine {
  const InkLine(this.words, this.ux, this.uy, this.low, this.high);
  final List<InkWord> words;
  final double ux, uy, low, high;

  /// The same line, turned around its middle.
  InkLine turned(double angle) {
    if (angle == 0) return this;
    final c = cos(angle), s = sin(angle), middle = (low + high) / 2;
    final center = (words.first.start + words.last.end) / 2, half = (high - low) / 2;
    // Seen from where they were, the new directions are (c, s) and (-s, c).
    double along(double u) => center * c + middle * s + (u - center) / c;
    final across = middle * c - center * s;
    return InkLine(
      [for (final w in words) (text: w.text, start: along(w.start), end: along(w.end))],
      ux * c - uy * s,
      uy * c + ux * s,
      across - half,
      across + half,
    );
  }
}

/// How the letters of a line look, how high they stand, where the ink of each word really starts and ends, and in which
/// direction it all runs.
typedef InkLook = ({TextLook look, double baseline, List<InkWord> words, double ux, double uy});

/// Works out how each of [lines] looks from [page], a drawing with [scale] pixels to a point. Null where there is nothing
/// to be seen.
List<InkLook?> lookAtInk(img.Image page, double scale, PageOrigin origin, List<InkLine> said, FontPaths fonts) {
  final slant = _slantOf(page, scale, origin, said), lines = [for (final l in said) l.turned(slant)];
  final faces = [
    for (final type in Typeface.values)
      for (final (bold, italic) in const [(false, false), (true, false), (false, true), (true, true)])
        if (FontShelf.instance.load(fonts.face(type, bold: bold, italic: italic).first) case final font?)
          _Face(font, TextLook(type: type, bold: bold, italic: italic)),
  ];
  final seen = [
    for (final l in lines)
      if (_Strip.of(page, scale, origin, l) case final strip?)
        (strip: strip, all: strip.snap(l.words, scale))
      else
        null,
  ];
  final fits = [
    for (final line in seen)
      if (line case (:final strip, :final all))
        () {
          final words = _widest(all);
          // Where they stand hardly depends on the font.
          final row = _fit(faces.first, words.take(2).toList(), strip, scale, [
            for (var y = strip.height ~/ 2; y < strip.height; y++) y,
          ]).row;
          return [
            for (final f in faces) _fit(f, words, strip, scale, [row]),
          ];
        }()
      else
        null,
  ];
  // A few words say little about a font, but a page seldom mixes many.
  int lettersIn(List<InkWord> words) => words.map((w) => w.text.length).sum;
  final overall = [for (var f = 0; f < faces.length; f++) fits.nonNulls.map((fit) => fit[f].likeness).average];
  return [
    for (final (i, line) in seen.indexed)
      if ((line, fits[i]) case ((:final strip, :final all), final fit?))
        () {
          final letters = lettersIn(all);
          // Many fonts are a little darker than ours, or drawn differently, so anything but plain has to be clearly better.
          double score(int f) =>
              fit[f].likeness * letters +
              overall[f] * 16 -
              ((faces[f].look.bold ? 0.06 : 0) + (faces[f].look.italic ? 0.06 : 0)) * letters;
          final f = [for (var f = 0; f < faces.length; f++) (score(f), f)].reduce((a, b) => b.$1 > a.$1 ? b : a).$2;
          final (:size, :row, likeness: _) = _fit(faces[f], _widest(all), strip, scale, [
            fit[f].row - 1,
            fit[f].row,
            fit[f].row + 1,
          ]);
          return (
            look: faces[f].look.copyWith(size: size, color: strip.color),
            baseline: strip.top - row / scale,
            words: all,
            ux: lines[i].ux,
            uy: lines[i].uy,
          );
        }()
      else
        null,
  ];
}

/// How crooked a page lies under the lines it is said to have. Some programs find the words but don't tell.
double _slantOf(img.Image page, double scale, PageOrigin origin, List<InkLine> lines) {
  double length(InkLine l) => l.words.last.end - l.words.first.start;
  final long = lines.where((l) => length(l) > (l.high - l.low) * 8).sorted((a, b) => length(b).compareTo(length(a)));
  if (long.isEmpty) return 0;
  double sharpness(double angle) {
    var sum = 0.0;
    for (final l in long.take(6)) {
      final line = l.turned(angle), tall = line.high - line.low;
      var before = -1.0;
      // Seen straight on, the rows with letters and the rows between them differ most.
      for (var v = line.low - tall * 0.6; v < line.high + tall * 0.6; v += 1 / scale) {
        var row = 0.0, n = 0;
        for (var u = line.words.first.start; u < line.words.last.end; u += 2 / scale) {
          final px = ((u * line.ux - v * line.uy - origin.x) * scale).floor();
          final py = ((origin.y + origin.height - u * line.uy - v * line.ux) * scale).floor();
          if (px < 0 || py < 0 || px >= page.width || py >= page.height) continue;
          row += page.getPixel(px, py).g;
          n++;
        }
        if (n == 0) continue;
        row /= n;
        if (before >= 0) sum += (row - before) * (row - before);
        before = row;
      }
    }
    return sum;
  }

  final (_, angle) = [for (var i = -17; i <= 17; i++) (sharpness(i * 0.002), i * 0.002)]
      .reduce((a, b) => b.$1 > a.$1 ? b : a);
  return sharpness(angle) > sharpness(0) * 1.15 ? angle : 0;
}

/// The words that say most about how a line looks.
List<InkWord> _widest(List<InkWord> words) =>
    words.sorted((a, b) => (b.end - b.start).compareTo(a.end - a.start)).take(4).toList();

/// How well a font covers the letters seen, up to 1, at which size, and on which row of the strip they stand.
typedef _Fit = ({double size, int row, double likeness});

_Fit _fit(_Face face, List<InkWord> words, _Strip strip, double scale, List<int> rows) {
  final size = face.sizeOf(words);
  final stamps = [for (final w in words) ?face.stamp(w, size, strip.from, scale)];
  if (stamps.isEmpty) return (size: size, row: rows.last, likeness: -1);
  return [for (final row in rows) (size: size, row: row, likeness: stamps.map((s) => strip.likeness(s, row)).average)]
      .reduce((a, b) => b.likeness > a.likeness ? b : a);
}

/// One of our fonts, to compare what is seen with.
class _Face {
  _Face(this.font, this.look);
  final LoadedFont font;
  final TextLook look;

  /// Where the ink of [word] starts and ends at size 1. Null if it can't be drawn.
  (double, double)? _reach(String word) {
    final runes = word.runes.toList();
    if (runes.isEmpty || !runes.every(font.coverage.has)) return null;
    final first = font.outline(runes.first), last = font.outline(runes.last);
    if (first.isEmpty || last.isEmpty) return null;
    final before = runes.take(runes.length - 1).map(font.advance).sum;
    return (first.map((p) => p.$2).min, before + last.map((p) => p.$2).max);
  }

  /// The size at which [words] come out as wide as they are.
  double sizeOf(List<InkWord> words) {
    final sizes = [
      for (final w in words)
        if (_reach(w.text) case (final from, final to) when to > from)
          ((w.end - w.start) / (to - from), w.end - w.start),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    if (sizes.isEmpty) return words.map((w) => w.end - w.start).max;
    // The middle one, as some words may have been misread.
    final all = sizes.map((s) => s.$2).sum;
    var sum = 0.0;
    return sizes.firstWhere((s) => (sum += s.$2) >= all / 2).$1;
  }

  /// Draws [word] where it is seen, in pixels from [left] and from the line it stands on.
  Cover? stamp(InkWord word, double size, double left, double scale) {
    final reach = _reach(word.text);
    if (reach == null || size * scale > 600) return null;
    final (from, to) = reach;
    final across = (word.end - word.start) / (to - from) * scale;
    var pen = (word.start - left) * scale - from * across;
    final edges = <Edge>[];
    for (final rune in word.text.runes) {
      edges.addAll(edgesOf(font.outline(rune), (x, y) => (pen + x * across, -y * size * scale)));
      pen += font.advance(rune) * across;
    }
    return soften(coverOf(edges));
  }
}

/// A line cut out of a page and laid straight.
class _Strip {
  _Strip(this.from, this.top, this.width, this.height, this.pad, this._ink, this.color);

  /// Where its first column and its first row are.
  final double from, top;
  final int width, height;

  /// How many rows there are above and below where the line should be, in case it isn't.
  final int pad;

  /// How much of each pixel is covered, from 0 to 1.
  final Float32List _ink;
  final int color;

  /// [words] with their ends moved to where the ink ends. Text readers are a little off, and some by a letter or two.
  List<InkWord> snap(List<InkWord> words, double scale) {
    // Pieces of ink side by side, with paper from top to bottom between them.
    final pieces = <(int, int)>[], em = (height - pad * 2) * 0.8;
    int? open;
    for (var x = 0; x <= width; x++) {
      final isInked =
          x < width && Iterable.generate(height - pad * 2, (y) => _ink[(pad + y) * width + x]).any((v) => v > 0.4);
      if (isInked) {
        open ??= x;
      } else if (open != null) {
        if (x - open > em * 0.04) pieces.add((open, x));
        open = null;
      }
    }
    final places = [for (final w in words) ((w.start - from) * scale, (w.end - from) * scale)];
    final (first, last) = (places.first.$1, places.last.$2);
    final near = pieces.where((p) => p.$2 > first - em * 0.2 && p.$1 < last + em * 0.2).toList();
    var (sum, found) = _cut(near, places, em);
    // Some readers get the width of a line quite wrong, and that of every word with it.
    if (near.isNotEmpty) {
      final from = near.first.$1, part = (near.last.$2 - from) / (last - first);
      if (part > 0.6 && part < 1.5) {
        final (other, cut) = _cut(near, [
          for (final (a, b) in places) (from + (a - first) * part, from + (b - first) * part),
        ], em);
        if (other - 1 > sum) (sum, found) = (other, cut);
      }
    }
    if (found.isEmpty) return words;
    return [
      for (final (i, w) in words.indexed)
        (text: w.text, start: from + found[i].$1 / scale, end: from + found[i].$2 / scale),
    ];
  }

  /// Makes as many words of [pieces] as there are [places] for them. They end where there's a wide gap close to where they
  /// should, and are about as wide as they should be. Tells how well that went, too.
  static (double, List<(int, int)>) _cut(List<(int, int)> pieces, List<(double, double)> places, double em) {
    final n = places.length, all = pieces.length;
    if (all < n) return (double.negativeInfinity, const []);
    double worth(int i, int gap) {
      final from = pieces[gap - 1].$2, to = pieces[gap].$1, expected = (places[i].$2 + places[i + 1].$1) / 2;
      return min(to - from, em * 0.3) / em * 10 - ((from + to) / 2 - expected).abs() / em * 0.5;
    }

    // How good it gets with a number of words made of the first few pieces, and how many of them the last word leaves.
    final best = List.generate(n + 1, (_) => List.filled(all + 1, double.negativeInfinity));
    final left = List.generate(n + 1, (_) => List.filled(all + 1, 0));
    best[0][0] = 0;
    for (var i = 1; i <= n; i++) {
      final wide = places[i - 1].$2 - places[i - 1].$1;
      for (var to = i == n ? all : i; to <= (i == n ? all : all - 1); to++) {
        final end = i == n ? 0.0 : worth(i - 1, to);
        for (var from = i - 1; from < to; from++) {
          final sum = best[i - 1][from] + end - (pieces[to - 1].$2 - pieces[from].$1 - wide).abs() / em * 2;
          if (sum <= best[i][to]) continue;
          best[i][to] = sum;
          left[i][to] = from;
        }
      }
    }
    final ends = List.filled(n + 1, all);
    for (var i = n; i > 0; i--) {
      ends[i - 1] = left[i][ends[i]];
    }
    return (best[n][all], [for (var i = 0; i < n; i++) (pieces[ends[i]].$1, pieces[ends[i + 1] - 1].$2)]);
  }

  /// How closely light and dark here follow [stamp] when it stands on [row], less what is amiss with the amount of ink. A
  /// scan is blurry, which changes how thick strokes look but not how much ink there is.
  double likeness(Cover stamp, int row) {
    var n = 0, a = 0.0, b = 0.0, aa = 0.0, bb = 0.0, ab = 0.0;
    for (var sy = 0; sy < stamp.height; sy++) {
      final y = sy + stamp.top + row;
      if (y < 0 || y >= height) continue;
      for (var sx = 0; sx < stamp.width; sx++) {
        final x = sx + stamp.left;
        if (x < 0 || x >= width) continue;
        final seen = _ink[y * width + x], drawn = stamp.amounts[sy * stamp.width + sx];
        n++;
        a += seen;
        b += drawn;
        aa += seen * seen;
        bb += drawn * drawn;
        ab += seen * drawn;
      }
    }
    final spread = (n * aa - a * a) * (n * bb - b * b);
    return spread <= 0 ? 0 : (n * ab - a * b) / sqrt(spread) - log(a / b).abs() * 0.3;
  }

  static _Strip? of(img.Image page, double scale, PageOrigin origin, InkLine line) {
    final tall = line.high - line.low;
    // A little of the paper on both sides tells the two apart when there is just one bold letter.
    final from = line.words.first.start - tall * 0.5, to = line.words.last.end + tall * 0.5;
    final pad = (tall * scale * 0.45).ceil(), top = line.high + pad / scale;
    final w = ((to - from) * scale).ceil(), h = (tall * scale).ceil() + pad * 2;
    if (h - pad * 2 < 6) return null;
    final light = Uint8List(w * h), at = Int32List(w * h);
    for (var y = 0; y < h; y++) {
      final v = top - (y + 0.5) / scale;
      for (var x = 0; x < w; x++) {
        final u = from + (x + 0.5) / scale;
        final px = ((u * line.ux - v * line.uy - origin.x) * scale).floor();
        final py = ((origin.y + origin.height - u * line.uy - v * line.ux) * scale).floor();
        if (px < 0 || py < 0 || px >= page.width || py >= page.height) {
          light[y * w + x] = 255;
          continue;
        }
        final p = page.getPixel(px, py);
        light[y * w + x] = (p.r * 3 + p.g * 6 + p.b) ~/ 10;
        at[y * w + x] = py * page.width + px;
      }
    }
    final counts = List.filled(256, 0);
    for (final l in light) {
      counts[l]++;
    }
    final levels = InkLevels.of(counts);
    if (levels == null) return null;
    final ink = Float32List(w * h), core = <int>[];
    for (var i = 0; i < light.length; i++) {
      ink[i] = levels.cover(light[i]);
    }
    clearRules(ink, w, h, (h * 1.2).round());
    for (var i = 0; i < light.length; i++) {
      if (ink[i] > 0.5) core.add(i);
    }
    if (core.isEmpty) return null;
    // Thin strokes are mixed with the paper, so only the strongest pixels show the color.
    core.sort((a, b) => (light[a] - levels.ink).abs().compareTo((light[b] - levels.ink).abs()));
    final sure = [
      for (final i in core.take(max(1, core.length ~/ 8))) page.getPixel(at[i] % page.width, at[i] ~/ page.width),
    ];
    int part(num Function(img.Pixel p) of) => sure.map(of).average.round();
    return _Strip(from, top, w, h, pad, ink, part((p) => p.r) << 16 | part((p) => p.g) << 8 | part((p) => p.b));
  }
}
