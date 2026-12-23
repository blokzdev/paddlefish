/// Letters as pixels: drawing outlines, and telling ink from paper.
library;

import 'dart:math';
import 'dart:typed_data';

import 'package:collection/collection.dart';

import 'native.dart';

/// A straight piece of an outline, from one point to another.
typedef Edge = (double, double, double, double);

/// How much of each pixel something covers, from 0 to 1, in the box where it covers any.
typedef Cover = ({int left, int top, int width, int height, Float32List amounts});

/// The outline of a letter in straight pieces, each point put where [place] says.
List<Edge> edgesOf(List<(int, double, double, bool)> outline, (double, double) Function(double x, double y) place) {
  final edges = <Edge>[], curve = <(double, double)>[];
  var (x, y) = (0.0, 0.0);
  void lineTo(double nx, double ny) {
    edges.add((x, y, nx, ny));
    (x, y) = (nx, ny);
  }

  for (final (type, ox, oy, _) in outline) {
    final (px, py) = place(ox, oy);
    if (type == FPDF_SEGMENT_MOVETO) {
      (x, y) = (px, py);
    } else if (type == FPDF_SEGMENT_LINETO) {
      lineTo(px, py);
    } else {
      curve.add((px, py));
      if (curve.length < 3) continue;
      final (x1, y1) = (x, y);
      for (var i = 1; i <= 6; i++) {
        final t = i / 6, s = 1 - t, a = s * s * s, b = 3 * s * s * t, c = 3 * s * t * t, d = t * t * t;
        lineTo(
          a * x1 + b * curve[0].$1 + c * curve[1].$1 + d * curve[2].$1,
          a * y1 + b * curve[0].$2 + c * curve[1].$2 + d * curve[2].$2,
        );
      }
      curve.clear();
    }
  }
  return edges;
}

/// Fills [edges], given in pixels.
Cover coverOf(List<Edge> edges) {
  final left = edges.map((e) => min(e.$1, e.$3)).min.floor() - 1,
      right = edges.map((e) => max(e.$1, e.$3)).max.ceil() + 1;
  final top = edges.map((e) => min(e.$2, e.$4)).min.floor() - 1, low = edges.map((e) => max(e.$2, e.$4)).max.ceil() + 1;
  final width = right - left, height = low - top, amounts = Float32List(width * height);
  const parts = 4;
  final rows = List.generate(height * parts, (_) => <(double, int)>[]);
  for (final (x1, y1, x2, y2) in edges) {
    if (y1 == y2) continue;
    final (a, b) = y1 < y2 ? (y1, y2) : (y2, y1);
    final from = ((a - top) * parts - 0.5).ceil(), to = ((b - top) * parts - 0.5).ceil();
    for (var row = from; row < to; row++) {
      final y = top + (row + 0.5) / parts;
      rows[row].add((x1 + (y - y1) / (y2 - y1) * (x2 - x1) - left, y1 < y2 ? 1 : -1));
    }
  }
  for (final (row, cuts) in rows.indexed) {
    cuts.sort((a, b) => a.$1.compareTo(b.$1));
    final line = row ~/ parts * width;
    var wound = 0;
    for (var i = 0; i + 1 < cuts.length; i++) {
      wound += cuts[i].$2;
      if (wound == 0) continue;
      final (from, to) = (cuts[i].$1, cuts[i + 1].$1);
      for (var x = from.floor(); x < to; x++) {
        amounts[line + x] += (min(to, x + 1.0) - max(from, x.toDouble())) / parts;
      }
    }
  }
  return (left: left, top: top, width: width, height: height, amounts: amounts);
}

/// Thicker strokes, by up to a pixel on each side, for [weight] times the ink.
Cover heavier(Cover cover, double weight) {
  final (:left, :top, :width, :height, :amounts) = cover;
  final thick = Float32List(amounts.length);
  double at(int i) => i < 0 || i >= amounts.length ? 0 : amounts[i];
  for (var i = 0; i < amounts.length; i++) {
    thick[i] = [at(i), at(i - 1), at(i + 1), at(i - width), at(i + width)].max;
  }
  final ink = amounts.sum, most = thick.sum - ink, part = most <= 0 ? 0 : (ink * (weight - 1) / most).clamp(0, 1);
  for (var i = 0; i < amounts.length; i++) {
    thick[i] = amounts[i] + (thick[i] - amounts[i]) * part;
  }
  return (left: left, top: top, width: width, height: height, amounts: thick);
}

/// Every pixel becomes the average of itself and those around it, as in a scan that isn't quite sharp.
Cover soften(Cover cover) {
  final (:left, :top, :width, :height, :amounts) = cover;
  Float32List along(Float32List from, int step) {
    final out = Float32List(from.length);
    for (var i = 0; i < from.length; i++) {
      out[i] = ((i >= step ? from[i - step] : 0) + from[i] + (i + step < from.length ? from[i + step] : 0)) / 3;
    }
    return out;
  }

  return (left: left, top: top, width: width, height: height, amounts: along(along(amounts, 1), width));
}

/// How bright paper and ink are. Ink is usually the darker one, but not on a blackboard.
class InkLevels {
  const InkLevels(this.paper, this.ink);
  final int paper, ink;

  /// Works it out from how many pixels there are of each brightness. Null if there is just one.
  static InkLevels? of(List<int> counts) {
    final all = counts.sum;
    int at(double share) {
      var sum = 0;
      for (var l = 0; l < 256; l++) {
        if ((sum += counts[l]) > all * share) return l;
      }
      return 255;
    }

    // Paper is what there is most of, give or take a little.
    var paper = 0, most = -1;
    for (var l = 0; l < 256; l++) {
      final near = counts.sublist(max(0, l - 6), min(256, l + 7)).sum;
      if (near > most) (paper, most) = (l, near);
    }
    final dark = at(0.005), bright = at(0.995);
    final ink = paper - dark >= bright - paper ? dark : bright;
    return (paper - ink).abs() < 40 ? null : InkLevels(paper, ink);
  }

  /// How much of a pixel this bright is covered with ink, from 0 to 1.
  double cover(num light) => ((paper - light) / (paper - ink)).clamp(0, 1).toDouble();
}

/// Takes everything out of [ink] that runs on for longer than [length] pixels: table lines, underlines and dark panels.
/// Returns 1 for each pixel that is part of one, or of its soft edge.
Uint8List clearRules(Float32List ink, int width, int height, int length) {
  final rule = Uint8List(ink.length);
  void scan(int from, int step, int count) {
    var run = 0;
    for (var k = 0; k <= count; k++) {
      if (k < count && ink[from + k * step] > 0.3) {
        run++;
        continue;
      }
      if (run > length) {
        for (var j = k - run; j < k; j++) {
          rule[from + j * step] = 1;
        }
      }
      run = 0;
    }
  }

  for (var y = 0; y < height; y++) {
    scan(y * width, 1, width);
  }
  for (var x = 0; x < width; x++) {
    scan(x, width, height);
  }
  final out = Uint8List.fromList(rule);
  for (var i = 0; i < ink.length; i++) {
    if (rule[i] == 0) continue;
    ink[i] = 0;
    for (final next in [i - width, i + width, i - 1, i + 1]) {
      if (next < 0 || next >= ink.length || rule[next] == 1 || ink[next] > 0.5) continue;
      ink[next] = 0;
      out[next] = 1;
    }
  }
  return out;
}
