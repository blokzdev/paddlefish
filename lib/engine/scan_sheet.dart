/// Changing words that are part of a picture, as in a scan. They are taken off the paper, moved along, or drawn anew, all in
/// the picture itself, so that a scan stays one and looks it.
library;

import 'dart:math';
import 'dart:typed_data';

import 'package:collection/collection.dart';
import 'package:image/image.dart' as img;
import 'package:pdfrx_engine/pdfrx_engine.dart' show PdfRect;

import 'fonts.dart';
import 'ink.dart';
import 'page_code.dart';
import 'page_parts.dart';

/// Where a word goes, along its line and up from the page's corner.
typedef ScanPlace = ({double start, double end, double base});

/// The outlines of a word at size 1, starting at 0.
class DrawnWord {
  DrawnWord._(this._edges, this.left, this.right);

  /// Null if no font on this device has all of its letters.
  static DrawnWord? of(String word, TextLook look, FontPaths fonts) {
    final paths = fonts.face(look.type, bold: look.bold, italic: look.italic), edges = <Edge>[];
    var pen = 0.0, left = double.infinity, right = double.negativeInfinity;
    for (final rune in word.runes) {
      final font = FontShelf.instance.covering(rune, paths);
      if (font == null || needsShaping(rune)) return null;
      final own = edgesOf(font.outline(rune), (x, y) => (pen + x, y));
      for (final (x1, _, x2, _) in own) {
        left = min(left, min(x1, x2));
        right = max(right, max(x1, x2));
      }
      edges.addAll(own);
      pen += font.advance(rune);
    }
    return edges.isEmpty ? null : DrawnWord._(edges, left, right);
  }

  final List<Edge> _edges;
  final double left, right;
}

class ScanSheet {
  /// [placed] puts the unit square where [picture] is on the page.
  ScanSheet(this.picture, Matrix placed)
    : _toPage = Matrix(1 / picture.width, 0, 0, -1 / picture.height, 0, 1).then(placed);
  final img.Image picture;

  /// From pixels to the page.
  final Matrix _toPage;

  /// Takes [gone] off the paper, puts each of [moved] where it goes, and writes [fresh]. The lines of [text] stand on
  /// [ScanText.baselines], and its letters are about [size] high. [redrawn] has some words as our own font draws them, to
  /// see how heavy the scan is. Returns false if something else is where a word goes.
  bool change(
    ScanText text,
    double size, {
    required List<ScanWord> gone,
    required Map<ScanWord, ScanPlace> moved,
    required List<({DrawnWord word, TextLook look, ScanPlace at})> fresh,
    required Map<ScanWord, DrawnWord> redrawn,
  }) {
    final along = _toPage.then(Matrix(text.ux, -text.uy, text.uy, text.ux, 0, 0)), back = along.inverse;
    // Pixels to a point.
    final scale = sqrt(back.size.abs()), em = size * scale;
    PdfRect pixels(double start, double end, double base) =>
        back.box(PdfRect(start - size * 0.4, base + size, end + size * 0.4, base - size * 0.35));
    final wide = [
      for (final w in [...gone, ...moved.keys]) pixels(w.start, w.end, text.baselines[w.line]),
      for (final p in [...moved.values, ...fresh.map((f) => f.at)]) pixels(p.start, p.end, p.base),
    ].reduce((a, b) => a.merge(b)).inflate(em * 1.5, em * 1.5);
    final x0 = max(0, wide.left.floor()), y0 = max(0, wide.bottom.floor());
    final area = _Area(
      picture,
      x0,
      y0,
      min(picture.width, wide.right.ceil()) - x0,
      min(picture.height, wide.top.ceil()) - y0,
    );
    if (area.width < 1 || area.height < 1) throw const CannotFollow();
    area.look(em);

    // Whose ink is whose.
    final owner = <ScanWord, List<int>>{}, going = [...gone, ...moved.keys];
    for (final spot in area.spots(max(2, (em * 0.2).round()))) {
      final shares = <ScanWord, int>{};
      for (final i in spot.core) {
        final (u, v) = along(x0 + i % area.width + 0.5, y0 + i ~/ area.width + 0.5);
        for (final w in text.words) {
          final base = text.baselines[w.line], edge = size * 0.12;
          if (v < base - size * 0.32 || v > base + size || u < w.start - edge || u > w.end + edge) continue;
          shares.update(w, (n) => n + 1, ifAbsent: () => 1);
        }
      }
      if (shares.isEmpty) continue;
      final best = shares.entries.reduce((a, b) => b.value > a.value ? b : a);
      if (best.value * 2 > spot.core.length && going.contains(best.key)) (owner[best.key] ??= []).addAll(spot.all);
    }

    Cover drawn(DrawnWord word, double size, double start, double base) {
      final m = Matrix(size, 0, 0, size, start - word.left * size, base).then(back);
      return coverOf([
        for (final (a, b, c, d) in word._edges)
          if ((m(a, b), m(c, d)) case ((final x1, final y1), (final x2, final y2))) (x1, y1, x2, y2),
      ]);
    }

    var seen = 0.0, usual = 0.0;
    for (final MapEntry(key: w, value: word) in redrawn.entries) {
      if (owner[w] case final pixels?) {
        seen += area.inkOn(pixels);
        usual += drawn(word, size, w.start, text.baselines[w.line]).amounts.sum;
      }
    }
    final weight = usual == 0 ? 1.0 : (seen / usual).clamp(1.0, 2.0);

    // Off with all of it first, so that nothing is moved twice.
    final lifted = {for (final w in moved.keys) w: area.lift(owner[w] ?? const [])};
    area.clear(owner.values.expand((p) => p).toList(), em);

    var isClear = true;
    for (final (w, to) in moved.entries.map((e) => (e.key, e.value))) {
      final ((x1, y1), (x2, y2)) = (back(w.start, text.baselines[w.line]), back(to.start, to.base));
      if (!area.drop(lifted[w]!, (x2 - x1).round(), (y2 - y1).round())) isClear = false;
    }
    for (final (:word, :look, :at) in fresh) {
      final cover = heavier(drawn(word, look.size, at.start, at.base), weight);
      // As sharp or as soft as what is around it.
      final soft = soften(cover), blur = _blurOf(cover.amounts), more = _blurOf(soft.amounts);
      if (!area.draw((area.blur - blur).abs() < (area.blur - more).abs() ? cover : soft, look.color)) isClear = false;
    }
    area.settle();
    return isClear;
  }
}

/// How much of some ink is just the faint edges of letters.
double _blurOf(Float32List ink) {
  var faint = 0, all = 0;
  for (final a in ink) {
    if (a > 0.15) all++;
    if (a > 0.15 && a < 0.85) faint++;
  }
  return all == 0 ? 0 : faint / all;
}

/// Some pixels that touch each other: the well covered ones, and those with the faint edges around them.
typedef _Spot = ({List<int> core, List<int> all});

/// What a pixel had on top of the paper: where it was, and how much of each color.
typedef _Lifted = List<(int x, int y, int r, int g, int b)>;

/// A part of a picture that is being changed.
class _Area {
  _Area(this.picture, this.x0, this.y0, this.width, this.height)
    : _was = [for (var c = 0; c < 3; c++) Float32List(max(0, width * height))],
      _ink = Float32List(max(0, width * height)) {
    for (var y = 0, i = 0; y < height; y++) {
      for (var x = 0; x < width; x++, i++) {
        final p = picture.getPixel(x0 + x, y0 + y);
        _was[0][i] = p.r.toDouble();
        _was[1][i] = p.g.toDouble();
        _was[2][i] = p.b.toDouble();
      }
    }
  }

  final img.Image picture;
  final int x0, y0, width, height;

  /// Red, green and blue as they are now.
  final List<Float32List> _was;

  /// The bare paper, without anything on it.
  late List<Float32List> _paper;

  /// How much of each pixel is covered, from 0 to 1.
  final Float32List _ink;

  /// Where there are table lines and the like, which stay whatever happens to the words next to them.
  late final Uint8List _rules;

  /// How soft its letters are.
  late final double blur;

  double _light(List<Float32List> of, int i) => of[0][i] * 0.3 + of[1][i] * 0.6 + of[2][i] * 0.1;

  /// Tells ink and paper apart. Paper may be lighter in some places than in others.
  void look(double em) {
    final counts = List.filled(256, 0), n = width * height;
    for (var i = 0; i < n; i++) {
      counts[_light(_was, i).round().clamp(0, 255)]++;
    }
    final levels = InkLevels.of(counts);
    if (levels == null) throw const CannotFollow();
    final bare = Float32List(n);
    for (var i = 0; i < n; i++) {
      bare[i] = levels.cover(_light(_was, i)) < 0.12 ? 1 : 0;
    }
    // Right next to letters, there is some dirt from saving pictures small.
    final clean = _around(bare, 3);
    for (var i = 0; i < n; i++) {
      if (clean[i] < 0.99) bare[i] *= 0.01;
    }
    // Letters are thin, so that far around them there's always some paper.
    final reach = max(2, (em * 0.8).round()), weight = _around(bare, reach);
    final far = [for (var c = 0; c < 3; c++) _middle(_was[c], bare)];
    _paper = [
      for (var c = 0; c < 3; c++)
        () {
          final sum = _around(Float32List.fromList([for (var i = 0; i < n; i++) _was[c][i] * bare[i]]), reach);
          for (var i = 0; i < n; i++) {
            sum[i] = weight[i] > 0.0002 ? sum[i] / weight[i] : far[c];
          }
          return sum;
        }(),
    ];
    for (var i = 0; i < n; i++) {
      final paper = _light(_paper, i);
      _ink[i] = ((paper - _light(_was, i)) / (levels.paper - levels.ink)).clamp(0, 1);
    }
    // Rules, table lines and the edge of a dark panel run on much further than any letter does.
    _rules = clearRules(_ink, width, height, (em * 1.7).round());
    blur = _blurOf(_ink);
  }

  static double _middle(Float32List values, Float32List bare) {
    final kept = [
      for (var i = 0; i < values.length; i += 7)
        if (bare[i] > 0) values[i],
    ]..sort();
    return kept.isEmpty ? 255 : kept[kept.length ~/ 2];
  }

  /// The average of all pixels up to [reach] away.
  Float32List _around(Float32List of, int reach) {
    Float32List along(Float32List from, int step, int length, int across, int lines) {
      final out = Float32List(from.length);
      for (var line = 0; line < lines; line++) {
        final start = line * across;
        var sum = 0.0, n = 0;
        for (var k = -reach; k < length; k++) {
          if (k + reach < length) {
            sum += from[start + (k + reach) * step];
            n++;
          }
          if (k - reach - 1 >= 0) {
            sum -= from[start + (k - reach - 1) * step];
            n--;
          }
          if (k >= 0) out[start + k * step] = sum / n;
        }
      }
      return out;
    }

    return along(along(of, 1, width, width, height), width, height, 1, width);
  }

  /// Everything on the paper, piece by piece, with the faint edges up to [reach] pixels around each.
  List<_Spot> spots(int reach) {
    final n = width * height, owner = Int32List(n), spots = <_Spot>[];
    for (var i = 0; i < n; i++) {
      if (_rules[i] == 1) owner[i] = -1;
    }
    for (var first = 0; first < n; first++) {
      if (owner[first] != 0 || _ink[first] < 0.35) continue;
      final core = [first], id = spots.length + 1;
      owner[first] = id;
      for (var k = 0; k < core.length; k++) {
        for (final next in _beside(core[k])) {
          if (owner[next] != 0 || _ink[next] < 0.35) continue;
          owner[next] = id;
          core.add(next);
        }
      }
      spots.add((core: core, all: [...core]));
    }
    // The edges go to whichever is nearest.
    var ring = [
      for (final (i, s) in spots.indexed)
        for (final p in s.core) (i, p),
    ];
    for (var step = 0; step <= reach; step++) {
      final next = <(int, int)>[];
      for (final (i, p) in ring) {
        for (final q in _beside(p)) {
          if (owner[q] != 0) continue;
          owner[q] = i + 1;
          spots[i].all.add(q);
          next.add((i, q));
        }
      }
      ring = next;
    }
    return spots;
  }

  Iterable<int> _beside(int i) sync* {
    final x = i % width, y = i ~/ width;
    for (var j = max(0, y - 1); j <= min(height - 1, y + 1); j++) {
      for (var k = max(0, x - 1); k <= min(width - 1, x + 1); k++) {
        if (j != y || k != x) yield j * width + k;
      }
    }
  }

  double inkOn(List<int> pixels) => pixels.map((i) => _ink[i]).sum;

  _Lifted lift(List<int> pixels) => [
    for (final i in pixels)
      (
        i % width,
        i ~/ width,
        (_was[0][i] - _paper[0][i]).round(),
        (_was[1][i] - _paper[1][i]).round(),
        (_was[2][i] - _paper[2][i]).round(),
      ),
  ];

  /// Leaves bare paper at [pixels], with the grain it has close by.
  void clear(List<int> pixels, double em) {
    final gone = {...pixels}, random = Random(1), reach = max(3, em.round());
    final near = _around(_ink, 3);
    for (final i in gone) {
      final x = i % width, y = i ~/ width;
      int? grain;
      for (var k = 0; k < 8 && grain == null; k++) {
        final at =
            (y + random.nextInt(reach * 2 + 1) - reach).clamp(0, height - 1) * width +
            (x + random.nextInt(reach * 2 + 1) - reach).clamp(0, width - 1);
        if (near[at] < 0.01) grain = at;
      }
      for (var c = 0; c < 3; c++) {
        final rough = grain == null ? 0.0 : (_was[c][grain] - _paper[c][grain]).clamp(-12.0, 12.0);
        _was[c][i] = (_paper[c][i] + rough).clamp(0, 255);
      }
    }
    for (final i in gone) {
      _ink[i] = 0;
    }
  }

  /// Puts what was [lifted] down again, moved by ([dx], [dy]). Returns whether the place was free.
  bool drop(_Lifted lifted, int dx, int dy) {
    var taken = 0;
    for (final (x, y, r, g, b) in lifted) {
      final to = (x + dx, y + dy);
      if (to.$1 < 0 || to.$2 < 0 || to.$1 >= width || to.$2 >= height) {
        taken++;
        continue;
      }
      final i = to.$2 * width + to.$1;
      if (_ink[i] > 0.35) taken++;
      for (final (c, v) in [r, g, b].indexed) {
        _was[c][i] = (_was[c][i] + v).clamp(0, 255);
      }
    }
    return taken * 60 <= lifted.length;
  }

  /// Lays [color] on what [cover] covers, in pixels of the picture. Returns whether the place was free.
  bool draw(Cover cover, int color) {
    final (:left, :top, width: across, height: down, :amounts) = cover;
    var taken = 0, all = 0;
    for (var k = 0; k < amounts.length; k++) {
      final amount = amounts[k];
      if (amount == 0) continue;
      final x = left + k % across - x0, y = top + k ~/ across - y0, isIn = x >= 0 && y >= 0 && x < width && y < height;
      if (amount > 0.5) all++;
      if (amount > 0.5 && (!isIn || _ink[y * width + x] > 0.35)) taken++;
      if (!isIn) continue;
      for (final (c, shift) in const [16, 8, 0].indexed) {
        final i = y * width + x;
        _was[c][i] += ((color >> shift & 255) - _was[c][i]) * amount;
      }
    }
    return taken * 60 <= all;
  }

  /// Writes the changes into the picture.
  void settle() {
    for (var y = 0, i = 0; y < height; y++) {
      for (var x = 0; x < width; x++, i++) {
        picture.setPixelRgb(x0 + x, y0 + y, _was[0][i].round(), _was[1][i].round(), _was[2][i].round());
      }
    }
  }
}
