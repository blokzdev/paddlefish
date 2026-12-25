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
