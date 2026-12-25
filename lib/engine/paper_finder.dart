/// Finds the sheet of paper in a photo.
///
/// A small neural network says of every place in a photo how much it looks like a corner of a sheet. It knows paper on busy
/// desks, crumpled receipts and cards in a hand, but now and then it takes one corner for another. The sides of a sheet
/// tell: they are edges from corner to corner, and end there. So of all the shapes that its corners could make, the one wins
/// that both agree on.
library;

import 'dart:math';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'net.dart';
import 'paper.dart';

class PaperFinder {
  /// From the bytes of `assets/paper/corners.net`.
  PaperFinder(Uint8List network) : _net = Net(network);

  final Net _net;

  /// Where the sheet seems to be, and whether that is sure enough to act on. Null if nothing looks like one.
  ({Corners corners, bool isSure})? find(img.Image photo) {
    final fine = _Dots.from(photo, 1200), edges = _Edges(_Dots.from(photo, 360)..close(4));
    // With some room around it, as a corner may lie on the edge of the photo.
    final whole = _Look(_net, fine, -0.2, -0.2, 1.2, 1.2), guess = _bestShape(edges, [whole]);
    if (guess == null) return null;
    // The second look, from closer up, is more exact. And what both see is seldom wrong.
    final xs = [for (final p in guess.corners) p.x], ys = [for (final p in guess.corners) p.y];
    final (left, right, top, bottom) = (xs.reduce(min), xs.reduce(max), ys.reduce(min), ys.reduce(max));
    final aside = (right - left) * 0.3, above = (bottom - top) * 0.3;
    final close = _Look(_net, fine, left - aside, top - above, right + aside, bottom + above);
    final best = _bestShape(edges, [close, whole])!;
    final corners = _refined(fine, best.corners);
    // Where paper fills the photo, its writing can look like a sheet. But the paper goes on beyond it.
    if (!best.isSure && _goesOn(fine, corners)) return null;
    return (corners: corners, isSure: best.isSure);
  }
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

/// What the network sees between two corners of a rectangle, which may reach beyond the photo.
class _Look {
  _Look(Net net, _Dots dots, this.left, this.top, this.right, this.bottom) {
    const size = 256;
    final input = Layers(3, size, size);
    // Every dot is the mean of all that it stands for. Beyond the photo, its edge goes on.
    (Int32List, int) places(double from, double to, int all) {
      final each = (to - from) * all / size, n = max(1, each.ceil());
      return (
        Int32List.fromList([
          for (var i = 0; i < size * n; i++) (from * all + (i + 0.5) * each / n).floor().clamp(0, all - 1),
        ]),
        n,
      );
    }

    final (xs, nx) = places(left, right, dots.width);
    final (ys, ny) = places(top, bottom, dots.height);
    for (var l = 0; l < 3; l++) {
      // It learned blue first.
      final from = dots.layers[2 - l];
      var p = l * input.stride * 4;
      for (var y = 0; y < size; y++) {
        for (var x = 0; x < size; x++) {
          var sum = 0.0;
          for (var v = y * ny; v < (y + 1) * ny; v++) {
            for (var u = x * nx; u < (x + 1) * nx; u++) {
              sum += from[ys[v] * dots.width + xs[u]];
            }
          }
          input.numbers[p++] = sum / (nx * ny * 255);
        }
      }
    }
    final seen = net.run(input);
    _likely = Float32List(4 * _side * _side);
    for (var i = 0; i < _likely.length; i++) {
      _likely[i] = 1 / (1 + exp(-seen.numbers[i]));
    }
  }

  static const _side = 128;
  final double left, top, right, bottom;

  /// How likely each place is a corner: first the top left one, then clockwise.
  late final Float32List _likely;

  double at(int corner, double x, double y) {
    final u = (x - left) / (right - left) * _side - 0.5, v = (y - top) / (bottom - top) * _side - 0.5;
    var best = 0.0;
    for (var dy = -1; dy <= 1; dy++) {
      for (var dx = -1; dx <= 1; dx++) {
        best = max(best, _between(corner, u + dx, v + dy) * (dx == 0 && dy == 0 ? 1 : 0.95));
      }
    }
    return best;
  }

  double _between(int corner, double u, double v) {
    final x = u.floor(), y = v.floor(), fx = u - x, fy = v - y;
    double at(int x, int y) =>
        x < 0 || y < 0 || x >= _side || y >= _side ? 0 : _likely[(corner * _side + y) * _side + x];
    return (at(x, y) * (1 - fx) + at(x + 1, y) * fx) * (1 - fy) +
        (at(x, y + 1) * (1 - fx) + at(x + 1, y + 1) * fx) * fy;
  }

  /// The three likeliest places for each corner, as far as there are any.
  late final List<Point<double>> spots = () {
    final spots = <Point<double>>[];
    for (var c = 0; c < 4; c++) {
      final left = Float32List.fromList(Float32List.sublistView(_likely, c * _side * _side, (c + 1) * _side * _side));
      void around(int x, int y, int reach, void Function(int x, int y, int i) see) {
        for (var v = max(0, y - reach); v <= min(_side - 1, y + reach); v++) {
          for (var u = max(0, x - reach); u <= min(_side - 1, x + reach); u++) {
            see(u, v, v * _side + u);
          }
        }
      }

      for (var n = 0; n < 3; n++) {
        var most = 0;
        for (var i = 1; i < left.length; i++) {
          if (left[i] > left[most]) most = i;
        }
        final top = left[most], x = most % _side, y = most ~/ _side;
        if (top < 0.05) break;
        var sx = 0.0, sy = 0.0, all = 0.0;
        around(x, y, 4, (u, v, i) {
          if (left[i] < top / 2) return;
          sx += left[i] * u;
          sy += left[i] * v;
          all += left[i];
        });
        spots.add(
          Point(
            this.left + (sx / all + 0.5) / _side * (right - this.left),
            this.top + (sy / all + 0.5) / _side * (bottom - this.top),
          ),
        );
        around(x, y, 10, (_, _, i) => left[i] = 0);
      }
    }
    return spots;
  }();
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

/// The shape of a sheet among the spots that the network saw in [looks].
({Corners corners, bool isSure})? _bestShape(_Edges edges, List<_Look> looks) {
  final w = edges.width - 1.0, h = edges.height - 1.0;
  final shares = <Point<double>>[], dots = <Point<double>>[];
  for (final look in looks) {
    for (final spot in look.spots) {
      final dot = Point(spot.x * w, spot.y * h);
      if (dots.any((d) => d.distanceTo(dot) < 6)) continue;
      shares.add(spot);
      dots.add(dot);
    }
  }
  final n = dots.length;
  final likely = [
    for (final look in looks)
      [
        for (final p in shares) [for (var c = 0; c < 4; c++) look.at(c, p.x, p.y)],
      ],
  ];
  final sides = <int, double>{};
  double side(int a, int b) => sides[a * n + b] ??= _sideFrom(edges, dots[a], dots[b]);

  var most = double.negativeInfinity, isSure = false;
  List<int>? best;
  for (var a = 0; a < n; a++) {
    for (var b = a + 1; b < n; b++) {
      for (var c = b + 1; c < n; c++) {
        for (var d = c + 1; d < n; d++) {
          final four = [a, b, c, d];
          final x = four.fold(0.0, (s, i) => s + dots[i].x) / 4, y = four.fold(0.0, (s, i) => s + dots[i].y) / 4;
          double angle(int i) => atan2(dots[i].y - y, dots[i].x - x);
          four.sort((i, j) => angle(i).compareTo(angle(j)));
          final corners = [for (final i in four) dots[i]];
          if (_area(corners) < w * h * 0.004 || !_isConvex(corners)) continue;
          var score = 0.0, least = 1.0;
          for (final of in likely) {
            // Which of the four is the top left one depends on how the sheet lies.
            var top = -1.0, low = 0.0;
            for (var turn = 0; turn < 4; turn++) {
              final each = [for (var c = 0; c < 4; c++) of[four[(c + turn) % 4]][c]],
                  sum = each.reduce((a, b) => a + b);
              if (sum > top) (top, low) = (sum, each.reduce(min));
            }
            score += top / 4;
            least = min(least, low);
          }
          var there = 0.0, around = 0.0;
          for (var i = 0; i < 4; i++) {
            there += side(four[i], four[(i + 1) % 4]);
            around += corners[i].distanceTo(corners[(i + 1) % 4]);
          }
          score += there / around / 2;
          if (score > most) (most, best, isSure) = (score, four, least + there / around / 2 >= 0.6);
        }
      }
    }
  }
  if (best == null) return null;
  return (corners: [for (final i in best) shares[i]], isSure: isSure);
}

/// How much of a side there is from [a] to [b], with the sheet to the right: as many dots as there are if it is all there,
/// and brighter than what is beside it. Less if it goes on beyond, as the edge of a table does.
double _sideFrom(_Edges edges, Point<double> a, Point<double> b) {
  final length = a.distanceTo(b), tx = (b.x - a.x) / length, ty = (b.y - a.y) / length, more = length * 0.2;
  var brighter = 0.0, darker = 0.0, beyond = 0.0;
  for (var t = -more; t < length + more; t++) {
    var best = 0.0, other = 0.0;
    for (var away = -2; away <= 2; away++) {
      final x = (a.x + tx * t - ty * away).round(), y = (a.y + ty * t + tx * away).round();
      if (x < 0 || y < 0 || x >= edges.width || y >= edges.height) continue;
      final i = y * edges.width + x, along = edges.dy[i] * tx - edges.dx[i] * ty;
      if (along > 0.9) best = max(best, edges.strength[i]);
      if (along < -0.9) other = max(other, edges.strength[i]);
    }
    if (t >= 0 && t < length) {
      brighter += best;
      darker += other;
    } else if (t < -5 || t > length + 5) {
      beyond += best + other;
    }
  }
  final there = brighter + 0.4 * darker;
  return there - 0.45 * max(0, length - there) - 0.6 * beyond;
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

/// Moves the sides to the edge that is right beside them. One that is further away is rather something printed.
Corners _refined(_Dots dots, Corners rough) {
  final w = dots.width - 1.0, h = dots.height - 1.0, reach = max(dots.width, dots.height) / 240;
  final corners = [for (final p in rough) Point(p.x * w, p.y * h)];
  final sides = [for (var i = 0; i < 4; i++) _fit(dots, corners[i], corners[(i + 1) % 4], reach)];
  final exact = <Point<double>>[];
  for (var i = 0; i < 4; i++) {
    final ((ax, ay, ao), (bx, by, bo)) = (sides[(i + 3) % 4], sides[i]);
    final d = ax * by - ay * bx;
    final p = d.abs() < 0.2 ? corners[i] : Point((ao * by - bo * ay) / d, (ax * bo - bx * ao) / d);
    exact.add(p.distanceTo(corners[i]) > reach * 1.2 ? corners[i] : p);
  }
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

/// Whether one of the sides has the same color on both of its sides, so that it can't be the edge of a sheet.
bool _goesOn(_Dots dots, Corners corners) {
  final w = dots.width - 1.0, h = dots.height - 1.0, away = max(w, h) * 0.012;
  for (var i = 0; i < 4; i++) {
    final a = Point(corners[i].x * w, corners[i].y * h);
    final b = Point(corners[(i + 1) % 4].x * w, corners[(i + 1) % 4].y * h), length = a.distanceTo(b);
    if (length == 0) continue;
    final nx = -(b.y - a.y) / length * away, ny = (b.x - a.x) / length * away;
    final spots = <(int, int)>[];
    for (var s = 0.04; s < 0.97; s += 0.0115) {
      final x = a.x + (b.x - a.x) * s, y = a.y + (b.y - a.y) * s;
      final (ix, iy, ox, oy) = ((x + nx).round(), (y + ny).round(), (x - nx).round(), (y - ny).round());
      if ([ix, ox].any((v) => v < 0 || v > w) || [iy, oy].any((v) => v < 0 || v > h)) continue;
      spots.add((iy * dots.width + ix, oy * dots.width + ox));
    }
    // A side along the edge of the photo has nothing beyond it.
    if (spots.length < 20) continue;
    // The one in the middle, so that writing beside the edge doesn't count.
    double usual(Float32List layer, int Function((int, int)) of) =>
        ([for (final s in spots) layer[of(s)]]..sort())[spots.length ~/ 2];
    if (dots.layers.every((l) => (usual(l, (s) => s.$1) - usual(l, (s) => s.$2)).abs() < 3)) return true;
  }
  return false;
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
