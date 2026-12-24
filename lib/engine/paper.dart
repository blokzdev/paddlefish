/// Finds the sheet of paper in a photo, and makes it flat.
library;

import 'dart:math';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// The corners of a sheet in a photo, clockwise from its top left, as shares of the photo's width and height.
typedef Corners = List<Point<double>>;

/// All of a photo.
const Corners wholePhoto = [Point(0, 0), Point(1, 0), Point(1, 1), Point(0, 1)];

/// Whether [corners] can be those of a sheet: none of them lies inside the others, and there is something between them.
bool isSheet(Corners corners) {
  for (var i = 0; i < 4; i++) {
    if (corners[i].distanceTo(corners[(i + 1) % 4]) < 0.05) return false;
  }
  for (var i = 0; i < 4; i++) {
    final a = corners[i], b = corners[(i + 1) % 4], c = corners[(i + 2) % 4];
    if ((b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x) < 0.004) return false;
  }
  return true;
}

/// Where the sheet of paper seems to be in [photo], and whether that is sure enough to act on. Null if nothing looks like one.
///
/// The edges of a sheet are the longest straight lines around something bright. So this looks for straight lines, tries
/// what four of them can enclose, and takes the shape whose sides are really there from corner to corner, but no further:
/// a line that goes on beyond the corner belongs to a table or a floor.
({Corners corners, bool isSure})? findPaper(img.Image photo) {
  final small = _Dots.from(photo, 360)..close(4);
  final edges = _Edges(small);
  final lines = _lines(edges);
  final found = _bestShape(edges, lines);
  if (found == null) return null;
  return (corners: _refined(photo, found), isSure: found.isSure);
}

/// A picture as three layers of numbers, one for each color.
class _Dots {
  _Dots(this.width, this.height) : layers = List.generate(3, (_) => Float32List(width * height));

  factory _Dots.from(img.Image photo, int longest) {
    final scale = min(1.0, longest / max(photo.width, photo.height));
    final small = scale == 1
        ? photo
        : img.copyResize(photo, width: (photo.width * scale).round(), interpolation: img.Interpolation.average);
    final dots = _Dots(small.width, small.height), one = small.maxChannelValue / 255;
    var i = 0;
    for (final p in small) {
      dots.layers[0][i] = p.r / one;
      dots.layers[1][i] = p.g / one;
      dots.layers[2][i++] = p.b / one;
    }
    return dots;
  }

  final int width, height;
  final List<Float32List> layers;

  /// Paints over everything dark and thin, such as writing, which is full of edges that aren't the paper's.
  void close(int reach) {
    for (final (i, layer) in layers.indexed) {
      layers[i] = _spread(_spread(layer, reach, max), reach, min);
    }
  }

  Float32List _spread(Float32List from, int reach, double Function(double, double) pick) {
    final across = Float32List(from.length), to = Float32List(from.length);
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        var v = from[y * width + x];
        for (var k = max(0, x - reach); k <= min(width - 1, x + reach); k++) {
          v = pick(v, from[y * width + k]);
        }
        across[y * width + x] = v;
      }
    }
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        var v = across[y * width + x];
        for (var k = max(0, y - reach); k <= min(height - 1, y + reach); k++) {
          v = pick(v, across[k * width + x]);
        }
        to[y * width + x] = v;
      }
    }
    return to;
  }
}

/// How strong the edge is at every dot, from 0 to 1, and which way it gets brighter.
class _Edges {
  _Edges(_Dots dots) : width = dots.width, height = dots.height {
    final n = width * height, change = Float32List(n);
    strength = Float32List(n);
    dx = Float32List(n);
    dy = Float32List(n);
    for (final layer in dots.layers) {
      for (var y = 1; y < height - 1; y++) {
        for (var x = 1; x < width - 1; x++) {
          final i = y * width + x;
          final a = layer[i - width - 1], b = layer[i - width], c = layer[i - width + 1];
          final d = layer[i - 1], e = layer[i + 1];
          final f = layer[i + width - 1], g = layer[i + width], h = layer[i + width + 1];
          final gx = (c + 2 * e + h - a - 2 * d - f) / 8, gy = (f + 2 * g + h - a - 2 * b - c) / 8;
          final size = sqrt(gx * gx + gy * gy);
          if (size > change[i]) {
            change[i] = size;
            dx[i] = gx / size;
            dy[i] = gy / size;
          }
        }
      }
    }
    // Only the ridge of every edge, or a soft one would count several times.
    for (var y = 1; y < height - 1; y++) {
      for (var x = 1; x < width - 1; x++) {
        final i = y * width + x, size = change[i];
        if (size < 1.5) continue;
        final step = dx[i].abs() > dy[i].abs()
            ? (dy[i] / dx[i] > 0.41
                  ? width + 1
                  : dy[i] / dx[i] < -0.41
                  ? 1 - width
                  : 1)
            : (dx[i] / dy[i] > 0.41
                  ? width + 1
                  : dx[i] / dy[i] < -0.41
                  ? width - 1
                  : width);
        if (size < change[i + step] || size < change[i - step]) continue;
        // Faint edges count too, as white paper on a white table has no others.
        strength[i] = size / (size + 6);
      }
    }
  }

  final int width, height;
  late final Float32List strength, dx, dy;
}

/// The dots where x * nx + y * ny = off. The way of the normal is where it gets brighter, or into the picture at its edges.
class _Line {
  _Line(double angle, this.off, {this.isBorder = false}) : nx = cos(angle), ny = sin(angle);
  final double nx, ny, off;
  final bool isBorder;

  /// How much of it is there, summed up along the line: with the bright side where the normal points, and the other way.
  late final Float32List bright, dark;

  /// How many dots of it are there at all, however faint, summed up in the same way.
  late final Float32List seen;
  late final int _start;

  double at(double x, double y) => y * nx - x * ny;

  void measure(_Edges edges) {
    final reach = (edges.width + edges.height).toInt();
    _start = -reach;
    bright = Float32List(2 * reach + 2);
    dark = Float32List(2 * reach + 2);
    seen = Float32List(2 * reach + 2);
    if (isBorder) return;
    for (var t = -reach; t <= reach; t++) {
      var best = 0.0, other = 0.0;
      for (var away = -2.0; away <= 2; away++) {
        final x = (nx * (off + away) - ny * t).round(), y = (ny * (off + away) + nx * t).round();
        if (x < 0 || y < 0 || x >= edges.width || y >= edges.height) continue;
        final i = y * edges.width + x, along = edges.dx[i] * nx + edges.dy[i] * ny;
        if (along > 0.9) best = max(best, edges.strength[i]);
        if (along < -0.9) other = max(other, edges.strength[i]);
      }
      bright[t + reach + 1] = bright[t + reach] + best;
      dark[t + reach + 1] = dark[t + reach] + other;
      seen[t + reach + 1] = seen[t + reach] + (best + other > 0 ? 1 : 0);
    }
  }

  double between(Float32List sums, double a, double b) {
    final from = (min(a, b) - _start).round().clamp(0, sums.length - 1);
    final to = (max(a, b) - _start).round().clamp(0, sums.length - 1);
    return sums[to] - sums[from];
  }

  Point<double>? cross(_Line other) {
    final d = nx * other.ny - ny * other.nx;
    if (d.abs() < 0.3) return null;
    return Point((off * other.ny - other.off * ny) / d, (nx * other.off - other.nx * off) / d);
  }
}

/// The straight lines that most of the edges lie on, and the edges of the picture, which may cut the paper off.
List<_Line> _lines(_Edges edges) {
  const angles = 180;
  final w = edges.width, h = edges.height, reach = sqrt(w * w + h * h).ceil(), offs = reach + 1;
  // Halved, as neighbouring offsets are the same line.
  final votes = Float32List(angles * offs);
  final cosines = [for (var a = 0; a < angles; a++) cos(a * 2 * pi / angles)];
  final sines = [for (var a = 0; a < angles; a++) sin(a * 2 * pi / angles)];
  for (var y = 1; y < h - 1; y++) {
    for (var x = 1; x < w - 1; x++) {
      final i = y * w + x, weight = edges.strength[i];
      if (weight == 0) continue;
      final angle = (atan2(edges.dy[i], edges.dx[i]) / (2 * pi) * angles).round();
      for (var k = -3; k <= 3; k++) {
        final a = (angle + k) % angles;
        final off = (x * cosines[a] + y * sines[a] + reach) / 2;
        final low = off.floor(), share = off - low;
        votes[a * offs + low] += weight * (1 - share);
        if (low + 1 < offs) votes[a * offs + low + 1] += weight * share;
      }
    }
  }
  final found = <_Line>[], taken = <(int, int)>[];
  final order = [
    for (var i = 0; i < votes.length; i++)
      if (votes[i] > 12) i,
  ]..sort((a, b) => votes[b].compareTo(votes[a]));
  for (final i in order) {
    final a = i ~/ offs, off = i % offs;
    final isKnown = taken.any((t) {
      final apart = (t.$1 - a).abs();
      return min(apart, angles - apart) <= 4 && (t.$2 - off).abs() <= 4;
    });
    if (isKnown) continue;
    taken.add((a, off));
    found.add(_Line(a * 2 * pi / angles, off * 2.0 - reach));
    if (found.length == 36) break;
  }
  found.addAll([
    _Line(0, 0, isBorder: true),
    _Line(pi / 2, 0, isBorder: true),
    _Line(pi, -(w - 1.0), isBorder: true),
    _Line(3 * pi / 2, -(h - 1.0), isBorder: true),
  ]);
  for (final line in found) {
    line.measure(edges);
  }
  return found;
}

/// The four lines around what looks most like a sheet of paper, as its corners in dots of [edges].
({Corners corners, bool isSure, int width, int height})? _bestShape(_Edges edges, List<_Line> lines) {
  final w = edges.width, h = edges.height;
  final pairs = <(_Line, _Line)>[];
  for (var i = 0; i < lines.length; i++) {
    for (var j = i + 1; j < lines.length; j++) {
      final a = lines[i], b = lines[j];
      if (a.isBorder && b.isBorder) continue;
      // Opposite sides are nearly parallel. How near depends on how slanted the photo is.
      if ((a.nx * b.nx + a.ny * b.ny).abs() > 0.8) pairs.add((a, b));
    }
  }
  Corners? best;
  var sides = const <_Line>[];
  var most = 0.0;
  for (var i = 0; i < pairs.length; i++) {
    final (a, c) = pairs[i];
    for (var j = i + 1; j < pairs.length; j++) {
      final (b, d) = pairs[j];
      if (identical(a, b) || identical(a, d) || identical(c, b) || identical(c, d)) continue;
      if ([a, b, c, d].where((l) => l.isBorder).length > 2) continue;
      final corners = [a.cross(b), b.cross(c), c.cross(d), d.cross(a)].whereType<Point<double>>().toList();
      if (corners.length < 4) continue;
      if (corners.any((p) => p.x < -w * 0.1 || p.y < -h * 0.1 || p.x > w * 1.1 || p.y > h * 1.1)) continue;
      final area = _area(corners);
      if (area.abs() < w * h * 0.08 || !_isConvex(corners)) continue;
      final cx = corners.fold(0.0, (s, p) => s + p.x) / 4, cy = corners.fold(0.0, (s, p) => s + p.y) / 4;
      var score = 0.0;
      for (final (side, from, to) in [
        (a, corners[3], corners[0]),
        (b, corners[0], corners[1]),
        (c, corners[1], corners[2]),
        (d, corners[2], corners[3]),
      ]) {
        final s = side.at(from.x, from.y), e = side.at(to.x, to.y), length = (e - s).abs();
        if (length < 20) {
          score = -1;
          break;
        }
        if (side.isBorder) {
          score -= length * 0.35;
          continue;
        }
        final isBrightInside = side.nx * cx + side.ny * cy > side.off;
        final inside = isBrightInside ? side.bright : side.dark, outside = isBrightInside ? side.dark : side.bright;
        final there = side.between(inside, s, e) + 0.4 * side.between(outside, s, e);
        final low = min(s, e), high = max(s, e), more = length * 0.2;
        final beyond = [
          for (final sums in [inside, outside]) ...[
            side.between(sums, low - more, low - 5),
            side.between(sums, high + 5, high + more),
          ],
        ].reduce((a, b) => a + b);
        score += there - 0.45 * max(0, length - there) - 0.6 * beyond;
      }
      if (score > most) (best, sides, most) = (corners, [b, c, d, a], score);
    }
  }
  if (best == null) return null;
  // How strong its sides are, and how much of them is there, each as a share of their length.
  var around = 0.0, length = 0.0, seen = 0.0, least = 1.0;
  for (final (i, side) in sides.indexed) {
    final from = best[i], to = best[(i + 1) % 4], long = from.distanceTo(to);
    around += long;
    if (side.isBorder) continue;
    final there = side.between(side.seen, side.at(from.x, from.y), side.at(to.x, to.y));
    length += long;
    seen += there;
    least = min(least, there / long);
  }
  final strength = most / around, share = seen / length;
  // White paper on a white table has faint edges, but all of them. A box printed on a page has strong ones. Measured on
  // photos of paper, of empty tables and of pages without an edge in sight, hardly anything that passes here is wrong.
  final isSure =
      strength >= 0.3 && share >= 0.8 ||
      strength >= 0.18 && share >= 0.88 && least >= 0.6 && !sides.any((l) => l.isBorder);
  return (corners: best, isSure: isSure, width: w, height: h);
}

double _area(Corners c) {
  var sum = 0.0;
  for (var i = 0; i < 4; i++) {
    final p = c[i], q = c[(i + 1) % 4];
    sum += p.x * q.y - q.x * p.y;
  }
  return sum / 2;
}

bool _isConvex(Corners c) {
  var left = 0, right = 0;
  for (var i = 0; i < 4; i++) {
    final a = c[i], b = c[(i + 1) % 4], d = c[(i + 2) % 4];
    final ux = b.x - a.x, uy = b.y - a.y, vx = d.x - b.x, vy = d.y - b.y;
    final turn = (ux * vy - uy * vx) / (sqrt(ux * ux + uy * uy) * sqrt(vx * vx + vy * vy) + 1e-9);
    // Corners of paper stay between 40 and 140 degrees however it is photographed.
    if (turn.abs() < 0.64) return false;
    turn > 0 ? left++ : right++;
  }
  return left == 4 || right == 4;
}

/// Moves the sides to where the edge is in a larger picture.
Corners _refined(img.Image photo, ({Corners corners, bool isSure, int width, int height}) rough) {
  final dots = _Dots.from(photo, 1200), k = dots.width / rough.width;
  final corners = [for (final p in rough.corners) Point(p.x * k, p.y * k)];
  final sides = <(double, double, double)>[];
  for (var i = 0; i < 4; i++) {
    sides.add(_fit(dots, corners[i], corners[(i + 1) % 4], 2.5 * k));
  }
  final exact = <Point<double>>[];
  for (var i = 0; i < 4; i++) {
    final ((ax, ay, ao), (bx, by, bo)) = (sides[(i + 3) % 4], sides[i]);
    final d = ax * by - ay * bx;
    final p = d.abs() < 0.2 ? corners[i] : Point((ao * by - bo * ay) / d, (ax * bo - bx * ao) / d);
    exact.add(p.distanceTo(corners[i]) > 8 * k ? corners[i] : p);
  }
  final w = dots.width - 1.0, h = dots.height - 1.0;
  return _fromTopLeft([for (final p in exact) Point((p.x / w).clamp(0.0, 1.0), (p.y / h).clamp(0.0, 1.0))], w / h);
}

/// The line through the strongest edges close to the one from [a] to [b], as its normal and offset.
(double, double, double) _fit(_Dots dots, Point<double> a, Point<double> b, double reach) {
  final length = a.distanceTo(b), tx = (b.x - a.x) / length, ty = (b.y - a.y) / length, nx = -ty, ny = tx;
  final seen = <(double, double)>[];
  for (var s = 0.04; s <= 0.96; s += 0.0115) {
    final x = a.x + (b.x - a.x) * s, y = a.y + (b.y - a.y) * s;
    var best = 0.0, at = 0.0;
    for (var away = -reach; away <= reach; away += 1) {
      final step = _step(dots, x + nx * away, y + ny * away, nx, ny);
      if (step > best) (best, at) = (step, away);
    }
    if (best > 4) seen.add((s * length, at));
  }
  var slope = 0.0, off = 0.0;
  if (seen.length >= 12) {
    var kept = seen;
    for (var round = 0; round < 6; round++) {
      final n = kept.length, mx = kept.fold(0.0, (s, p) => s + p.$1) / n, my = kept.fold(0.0, (s, p) => s + p.$2) / n;
      var xy = 0.0, xx = 0.0;
      for (final (x, y) in kept) {
        xy += (x - mx) * (y - my);
        xx += (x - mx) * (x - mx);
      }
      slope = xx == 0 ? 0 : xy / xx;
      off = my - slope * mx;
      final far = [for (final (x, y) in kept) (y - slope * x - off).abs()]..sort();
      final limit = max(1.2, 2 * far[far.length ~/ 2]);
      final closer = [
        for (final p in kept)
          if ((p.$2 - slope * p.$1 - off).abs() <= limit) p,
      ];
      if (closer.length < 10 || closer.length == n) break;
      kept = closer;
    }
  }
  final px = a.x + nx * off,
      py = a.y + ny * off,
      dx = tx + nx * slope,
      dy = ty + ny * slope,
      size = sqrt(dx * dx + dy * dy);
  final fx = -dy / size, fy = dx / size;
  return (fx, fy, fx * px + fy * py);
}

/// How much the colors change at a place, from one side of an edge to the other.
double _step(_Dots dots, double x, double y, double nx, double ny) {
  var most = 0.0;
  final ax = (x - nx * 2).round(), ay = (y - ny * 2).round(), bx = (x + nx * 2).round(), by = (y + ny * 2).round();
  if (ax < 0 || ay < 0 || bx < 0 || by < 0) return 0;
  if (ax >= dots.width || bx >= dots.width || ay >= dots.height || by >= dots.height) return 0;
  for (final layer in dots.layers) {
    most = max(most, (layer[ay * dots.width + ax] - layer[by * dots.width + bx]).abs());
  }
  return most;
}

/// Clockwise, and starting with the corner nearest to the photo's own top left.
Corners _fromTopLeft(Corners corners, double shape) {
  final around = _area(corners) > 0 ? corners : corners.reversed.toList();
  var first = 0;
  for (var i = 1; i < 4; i++) {
    if (around[i].x * shape + around[i].y < around[first].x * shape + around[first].y) first = i;
  }
  return [for (var i = 0; i < 4; i++) around[(first + i) % 4]];
}

/// The sheet between [corners] of [photo], seen from straight above. If [clean], its paper becomes white and shadows go.
img.Image flatten(img.Image photo, Corners corners, {bool clean = true, int longest = 3000}) {
  final w = photo.width, h = photo.height;
  // All of a photo is no sheet, and stays as it is. Of a sheet the outermost hair goes, where the table shines through.
  final isWhole = wholePhoto.every(corners.contains);
  final middle = corners.reduce((a, b) => a + b) * 0.25, keep = isWhole ? 1.0 : 0.994;
  final on = [for (final p in corners.map((p) => middle + (p - middle) * keep)) Point(p.x * (w - 1), p.y * (h - 1))];
  final across = max(on[0].distanceTo(on[1]), on[3].distanceTo(on[2])) + 1;
  final down = max(on[0].distanceTo(on[3]), on[1].distanceTo(on[2])) + 1;
  final shape = isWhole ? h / w : _likeKnownPaper(_shapeOf(on, w, h) ?? down / across);
  // As many dots as the longer side has in the photo.
  final long = min(longest.toDouble(), max(across, down));
  final wide = max(1, (shape > 1 ? long / shape : long).round()),
      high = max(1, (shape > 1 ? long : long * shape).round());
  final from = photo.format == img.Format.uint8 && photo.numChannels >= 3 && !photo.hasPalette
      ? photo
      : photo.convert(format: img.Format.uint8, numChannels: 3);
  final flat = Uint8List(wide * high * 3);
  final dots = from.toUint8List(), channels = from.numChannels, row = from.rowStride;
  final (a, b, c, d, e, f, g, k) = _view(on, wide, high);
  var i = 0;
  for (var y = 0; y < high; y++) {
    for (var x = 0; x < wide; x++) {
      final z = g * x + k * y + 1, sx = (a * x + b * y + c) / z, sy = (d * x + e * y + f) / z;
      final left = sx.floor().clamp(0, w - 1), top = sy.floor().clamp(0, h - 1);
      final right = min(left + 1, w - 1), below = min(top + 1, h - 1);
      final u = (sx - left).clamp(0.0, 1.0), v = (sy - top).clamp(0.0, 1.0);
      for (var n = 0; n < 3; n++) {
        final p = dots[top * row + left * channels + n] * (1 - u) + dots[top * row + right * channels + n] * u;
        final q = dots[below * row + left * channels + n] * (1 - u) + dots[below * row + right * channels + n] * u;
        flat[i++] = (p * (1 - v) + q * v).round();
      }
    }
  }
  final page = img.Image.fromBytes(width: wide, height: high, bytes: flat.buffer, numChannels: 3);
  if (clean) whiten(page);
  return page;
}

/// Whether what is printed on a flat [page] is too blurred to read.
///
/// Blurring takes a lot from a sharp edge and hardly anything from a blurred one. The limit is where a text reader stopped
/// finding words on real photos that were blurred more and more.
bool looksBlurred(img.Image page) {
  const longest = 1600;
  final scale = longest / max(page.width, page.height);
  final small = scale >= 1
      ? page
      : img.copyResize(
          page,
          width: max(1, (page.width * scale).round()),
          height: max(1, (page.height * scale).round()),
          interpolation: img.Interpolation.average,
        );
  final w = small.width, h = small.height;
  final light = Float32List(w * h);
  for (final dot in small) {
    light[dot.y * w + dot.x] = dot.luminance.toDouble();
  }
  final now = _boxed(light, w, h, 1), then = _boxed(now, w, h, 2);
  // Not at the rim, where the table may show.
  final edge = min(w, h) ~/ 25;
  double left(int next) {
    final counts = Uint32List(1024);
    var all = 0;
    for (var y = edge; y < h - edge - 1; y++) {
      for (var x = edge; x < w - edge - 1; x++) {
        final i = y * w + x;
        counts[min(1023, ((now[i + next] - now[i]).abs() * 4).toInt())]++;
        all++;
      }
    }
    var strong = 1023;
    for (var most = all ~/ 50; strong > 0 && (most -= counts[strong]) > 0; strong--) {}
    // On an empty page there is nothing to go by.
    final from = max(strong / 8, 4.0);
    var before = 0.0, after = 0.0, count = 0;
    for (var y = edge; y < h - edge - 1; y++) {
      for (var x = edge; x < w - edge - 1; x++) {
        final i = y * w + x, step = (now[i + next] - now[i]).abs();
        if (step <= from) continue;
        before += step;
        after += (then[i + next] - then[i]).abs();
        count++;
      }
    }
    return count < 200 ? 0 : after / before;
  }

  return max(left(1), left(w)) > 0.9;
}

/// Every dot as the mean of those up to [reach] away.
Float32List _boxed(Float32List from, int w, int h, int reach) {
  Float32List along(Float32List dots, int lines, int long, int line, int step) {
    final to = Float32List(dots.length);
    for (var l = 0; l < lines; l++) {
      final start = l * line;
      double at(int i) => dots[start + i.clamp(0, long - 1) * step];
      var sum = 0.0;
      for (var i = -reach; i <= reach; i++) {
        sum += at(i);
      }
      for (var i = 0; i < long; i++) {
        to[start + i * step] = sum / (2 * reach + 1);
        sum += at(i + reach + 1) - at(i - reach);
      }
    }
    return to;
  }

  return along(along(from, h, w, w, 1), w, h, 1, w);
}

/// The way from a flat page of [wide] by [high] dots back into the photo, for
/// x' = (a x + b y + c) / (g x + k y + 1) and y' = (d x + e y + f) / (g x + k y + 1).
(double, double, double, double, double, double, double, double) _view(Corners on, int wide, int high) {
  final [p, q, r, s] = on;
  final w = max(1, wide - 1), h = max(1, high - 1);
  final ex = p.x - q.x + r.x - s.x, ey = p.y - q.y + r.y - s.y;
  final ax = q.x - r.x, ay = q.y - r.y, bx = s.x - r.x, by = s.y - r.y, size = ax * by - bx * ay;
  final g = size == 0 ? 0.0 : (ex * by - bx * ey) / size, k = size == 0 ? 0.0 : (ax * ey - ex * ay) / size;
  return (
    (q.x - p.x + g * q.x) / w,
    (s.x - p.x + k * s.x) / h,
    p.x,
    (q.y - p.y + g * q.y) / w,
    (s.y - p.y + k * s.y) / h,
    p.y,
    g / w,
    k / h,
  );
}

/// How much higher than wide a sheet really is that looks slanted in a photo of [w] by [h] dots. Null if that can't be told.
///
/// A slanted sheet is shorter than it should be. How its sides run together says by how much, as in "Whiteboard scanning
/// and image enhancement" by Zhang and He. They also work out how wide the camera sees, which goes wrong for sheets seen
/// from right above. Phones don't differ much in that, so here it is given.
double? _shapeOf(Corners on, int w, int h) {
  final [a, b, d, c] = [for (final p in on) Point(p.x - w / 2, p.y - h / 2)];
  double cross(Point<double> p, Point<double> q, Point<double> r) =>
      p.x * (q.y - r.y) - p.y * (q.x - r.x) + q.x * r.y - q.y * r.x;
  final k2 = cross(a, d, c) / cross(b, d, c), k3 = cross(a, d, b) / cross(c, d, b), focus = 0.8 * max(w, h);
  double length(double x, double y, double z) => sqrt((x * x + y * y) / (focus * focus) + z * z);
  final shape = length(k3 * c.x - a.x, k3 * c.y - a.y, k3 - 1) / length(k2 * b.x - a.x, k2 * b.y - a.y, k2 - 1);
  return shape.isFinite ? shape : null;
}

/// A4, Letter and Legal, if it is about one of them, upright or lying.
double _likeKnownPaper(double shape) {
  for (final known in const [1.4142, 1.2941, 1.6471]) {
    for (final it in [known, 1 / known]) {
      if ((shape / it - 1).abs() < 0.035) return it;
    }
  }
  return shape.clamp(0.05, 20);
}

/// Makes the paper of a flat [page] white, wherever light falls on it and wherever there is a shadow. What is printed keeps
/// its colors.
void whiten(img.Image page) {
  final dots = page.toUint8List(), w = page.width, h = page.height;
  final cell = max(8, max(w, h) ~/ 56), across = (w / cell).ceil(), down = (h / cell).ceil();
  // The brightest that is common in every part of the page, which is its paper if there is any.
  final paper = [for (var n = 0; n < 3; n++) Float32List(across * down)];
  for (var cy = 0; cy < down; cy++) {
    for (var cx = 0; cx < across; cx++) {
      final counts = [for (var n = 0; n < 3; n++) Uint32List(256)];
      var all = 0;
      for (var y = cy * cell; y < min(h, (cy + 1) * cell); y += 2) {
        for (var x = cx * cell; x < min(w, (cx + 1) * cell); x += 2) {
          for (var n = 0; n < 3; n++) {
            counts[n][dots[(y * w + x) * 3 + n]]++;
          }
          all++;
        }
      }
      for (var n = 0; n < 3; n++) {
        var left = all ~/ 5, v = 255;
        while (v > 0 && (left -= counts[n][v]) >= 0) {
          v--;
        }
        paper[n][cy * across + cx] = max(1, v).toDouble();
      }
    }
  }
  final light = Float32List.fromList([
    for (var i = 0; i < across * down; i++) (paper[0][i] + 2 * paper[1][i] + paper[2][i]) / 4,
  ]);
  // A photo or a dark box on the page has no paper in it. It gets the light of the paper around it.
  final sorted = [...light]..sort(), usual = sorted[sorted.length * 3 ~/ 4];
  // Something else can also be bright, but then it has another color. Shadows hardly change that of the paper.
  final bright = [
    for (final (i, v) in light.indexed)
      if (v >= usual * 0.8) i,
  ];
  double tint(int n, int i) => paper[n][i] / paper[1][i];
  final [red, blue] = [
    for (final n in const [0, 2]) ([for (final i in bright) tint(n, i)]..sort())[bright.length ~/ 2],
  ];
  final isPaper = [
    for (final (i, v) in light.indexed)
      v > usual * 0.45 && (tint(0, i) / red - 1).abs() < 0.12 && (tint(2, i) / blue - 1).abs() < 0.12,
  ];
  for (var round = 0; round < max(across, down) && isPaper.contains(false); round++) {
    final next = [...isPaper];
    for (var i = 0; i < isPaper.length; i++) {
      if (isPaper[i]) continue;
      final x = i % across, y = i ~/ across;
      final around = [
        for (var yy = max(0, y - 1); yy <= min(down - 1, y + 1); yy++)
          for (var xx = max(0, x - 1); xx <= min(across - 1, x + 1); xx++)
            if (isPaper[yy * across + xx]) yy * across + xx,
      ];
      if (around.isEmpty) continue;
      for (final layer in paper) {
        layer[i] = around.fold(0.0, (s, j) => s + layer[j]) / around.length;
      }
      next[i] = true;
    }
    isPaper.setAll(0, next);
  }
  // A box in light gray is lighter than that, but still darker than what is around it. Paper gets darker little by little.
  final smooth = [
    for (final layer in paper) _blurred(_blurred(_brightest(layer, across, down), across, down), across, down),
  ];
  for (var y = 0; y < h; y++) {
    final gy = ((y + 0.5) / cell - 0.5).clamp(0.0, down - 1.0),
        y0 = gy.floor(),
        y1 = min(y0 + 1, down - 1),
        v = gy - y0;
    for (var x = 0; x < w; x++) {
      final gx = ((x + 0.5) / cell - 0.5).clamp(0.0, across - 1.0), x0 = gx.floor(), x1 = min(x0 + 1, across - 1);
      final u = gx - x0;
      for (var n = 0; n < 3; n++) {
        final layer = smooth[n];
        final white =
            (layer[y0 * across + x0] * (1 - u) + layer[y0 * across + x1] * u) * (1 - v) +
            (layer[y1 * across + x0] * (1 - u) + layer[y1 * across + x1] * u) * v;
        final i = (y * w + x) * 3 + n, share = dots[i] / white;
        // Nearly white is white, and ink gets back the black that a dim photo takes from it.
        final even = (share - 0.12) / 0.8;
        dots[i] = even >= 1
            ? 255
            : even <= 0
            ? 0
            : (even * 255).round();
      }
    }
  }
}

Float32List _brightest(Float32List from, int w, int h) => Float32List.fromList([
  for (var y = 0; y < h; y++)
    for (var x = 0; x < w; x++)
      [
        for (var yy = max(0, y - 1); yy <= min(h - 1, y + 1); yy++)
          for (var xx = max(0, x - 1); xx <= min(w - 1, x + 1); xx++) from[yy * w + xx],
      ].reduce(max),
]);

Float32List _blurred(Float32List from, int w, int h) => Float32List.fromList([
  for (var y = 0; y < h; y++)
    for (var x = 0; x < w; x++)
      () {
        var sum = 0.0, n = 0;
        for (var yy = max(0, y - 1); yy <= min(h - 1, y + 1); yy++) {
          for (var xx = max(0, x - 1); xx <= min(w - 1, x + 1); xx++) {
            sum += from[yy * w + xx];
            n++;
          }
        }
        return sum / n;
      }(),
]);
