/// Runs a small neural network, in plain Dart: the same on every device, without a library for each of them.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

/// Layers of numbers of the same size, one after the other. Each starts at a multiple of 16 numbers.
class Layers {
  Layers(this.count, this.width, this.height)
    : stride = (width * height / 16).ceil() * 4,
      data = Float32x4List((width * height / 16).ceil() * 4 * count);

  final int count, width, height;

  /// How many fours of numbers one layer takes.
  final int stride;
  final Float32x4List data;
  late final Float32List numbers = data.buffer.asFloat32List();
}

/// A network as `tool/paper/convert.py` writes it: its steps, then all of its weights.
class Net {
  Net(Uint8List file) {
    final data = ByteData.sublistView(file), text = data.getUint32(0, Endian.little);
    final head = jsonDecode(utf8.decode(Uint8List.sublistView(file, 4, 4 + text))) as Map;
    _steps = (head['steps'] as List).cast<Map<String, Object?>>();
    _weights = Float32List((file.length - 4 - text) ~/ 2);
    for (var i = 0; i < _weights.length; i++) {
      _weights[i] = _fromHalf(data.getUint16(4 + text + i * 2, Endian.little));
    }
  }

  late final List<Map<String, Object?>> _steps;
  late final Float32List _weights;

  /// What the last step makes of [input].
  Layers run(Layers input) {
    // Each result is let go as soon as nothing needs it any more.
    final last = <int, int>{};
    for (final (i, step) in _steps.indexed) {
      for (final from in step['from']! as List) {
        last[from as int] = i;
      }
    }
    final made = <int, Layers>{0: input};
    var used = 0;
    for (final (i, step) in _steps.indexed) {
      final from = [for (final n in step['from']! as List) made[n]!], a = from.first, cut = step['cut'] == true;
      Float32List take(int many) => Float32List.sublistView(_weights, used, used += many);
      made[i + 1] = switch (step['do']) {
        'mix' => _mix(a, take(a.count * (step['layers']! as int)), take(step['layers']! as int), cut),
        'slide' => () {
          final layers = step['layers']! as int, reach = step['reach']! as int, isAlone = step['alone'] == true;
          final each = (2 * reach + 1) * (2 * reach + 1);
          final weights = take(layers * each * (isAlone ? 1 : a.count));
          return _slide(a, weights, take(layers), reach, step['step']! as int, isAlone, cut);
        }(),
        'add' => _add(from, (step['shares']! as List).cast<num>(), cut),
        'double' => _double(a),
        'halve' => _halve(a),
        'mean' => _mean(a),
        'gate' => _gate(a, from[1]),
        final other => throw FormatException('Unknown step: $other'),
      };
      made.removeWhere((n, _) => (last[n] ?? _steps.length) <= i);
    }
    return made[_steps.length]!;
  }
}

double _fromHalf(int half) {
  final sign = half & 0x8000 == 0 ? 1.0 : -1.0, power = (half >> 10) & 31, part = half & 1023;
  return sign * (power == 0 ? part / 1024 * pow(2, -14) : (1 + part / 1024) * pow(2, power - 15));
}

/// Every number becomes a mixture of those at the same place in all layers.
Layers _mix(Layers from, Float32List weights, Float32List added, bool cut) {
  final to = Layers(added.length, from.width, from.height), many = from.count, fours = (many + 3) ~/ 4;
  final parts = Float32x4List(fours * added.length), flat = parts.buffer.asFloat32List();
  for (var o = 0; o < added.length; o++) {
    flat.setRange(o * fours * 4, o * fours * 4 + many, weights, o * many);
  }
  final block = Float32x4List(fours * 16);
  for (var at = 0; at < from.stride; at += 4) {
    _gather(from.data, from.stride, at, many, block);
    _mixBlock(block, parts, fours, added, to.data, to.stride, at, cut);
  }
  return to;
}

@pragma('vm:unsafe:no-bounds-checks')
void _gather(Float32x4List from, int stride, int at, int many, Float32x4List block) {
  for (var i = 0, p = at, q = 0; i < many; i++, p += stride, q += 4) {
    block[q] = from[p];
    block[q + 1] = from[p + 1];
    block[q + 2] = from[p + 2];
    block[q + 3] = from[p + 3];
  }
}

/// Most of the time goes here: sixteen places at once, for one layer after the other.
@pragma('vm:unsafe:no-bounds-checks')
void _mixBlock(
  Float32x4List block,
  Float32x4List parts,
  int fours,
  Float32List added,
  Float32x4List to,
  int stride,
  int at,
  bool cut,
) {
  final zero = Float32x4.zero(), count = added.length;
  for (var o = 0, w = 0, p = at; o < count; o++, p += stride) {
    var a = Float32x4.splat(added[o]), b = a, c = a, d = a;
    for (var i = 0, q = 0; i < fours; i++, w++, q += 16) {
      final part = parts[w];
      final w0 = part.shuffle(Float32x4.xxxx), w1 = part.shuffle(Float32x4.yyyy);
      a += w0 * block[q] + w1 * block[q + 4];
      b += w0 * block[q + 1] + w1 * block[q + 5];
      c += w0 * block[q + 2] + w1 * block[q + 6];
      d += w0 * block[q + 3] + w1 * block[q + 7];
      final w2 = part.shuffle(Float32x4.zzzz), w3 = part.shuffle(Float32x4.wwww);
      a += w2 * block[q + 8] + w3 * block[q + 12];
      b += w2 * block[q + 9] + w3 * block[q + 13];
      c += w2 * block[q + 10] + w3 * block[q + 14];
      d += w2 * block[q + 11] + w3 * block[q + 15];
    }
    if (cut) {
      a = a.max(zero);
      b = b.max(zero);
      c = c.max(zero);
      d = d.max(zero);
    }
    to[p] = a;
    to[p + 1] = b;
    to[p + 2] = c;
    to[p + 3] = d;
  }
}

/// Every number becomes a mixture of those around it, up to [reach] away: in its own layer if it [isAlone], else in all.
Layers _slide(Layers from, Float32List weights, Float32List added, int reach, int step, bool isAlone, bool cut) {
  final w = from.width, h = from.height, side = 2 * reach + 1, count = added.length;
  final whole = Layers(isAlone ? 1 : count, w, h), to = Layers(count, w ~/ step, h ~/ step);
  final aside = [for (var i = 0; i < side; i++) Layers(1, w, h)];
  void finish(int o) {
    final out = isAlone ? 0 : o, bias = Float32x4.splat(added[o]), zero = Float32x4.zero();
    final a = whole.data, s = whole.stride * out, n = whole.stride;
    for (var i = 0; i < n; i++) {
      final v = a[s + i] + bias;
      a[s + i] = cut ? v.max(zero) : v;
    }
    if (step == 1) {
      to.data.setRange(o * to.stride, (o + 1) * to.stride, a, s);
    } else {
      final f = whole.numbers, t = to.numbers;
      for (var y = 0, p = o * to.stride * 4; y < h; y += step) {
        for (var x = 0, q = s * 4 + y * w; x < w; x += step) {
          t[p++] = f[q + x];
        }
      }
    }
  }

  for (var i = 0; i < from.count; i++) {
    _aside(from, i, reach, aside);
    if (isAlone) whole.data.fillRange(0, whole.stride, Float32x4.zero());
    for (var o = isAlone ? i : 0; o < (isAlone ? i + 1 : count); o++) {
      final first = (isAlone ? o : o * from.count + i) * side * side, out = (isAlone ? 0 : o) * whole.stride;
      for (var dy = -reach; dy <= reach; dy++) {
        // Beyond the edge there is nothing.
        final top = max(0, -dy), rows = h - dy.abs();
        for (var dx = 0; dx < side; dx++) {
          final weight = weights[first + (dy + reach) * side + dx];
          _addTo(whole.data, out + top * w ~/ 4, aside[dx].data, (top + dy) * w ~/ 4, rows * w ~/ 4, weight);
        }
      }
      if (isAlone) finish(o);
    }
  }
  if (!isAlone) {
    for (var o = 0; o < count; o++) {
      finish(o);
    }
  }
  return to;
}

/// One layer moved sideways, from [reach] to the right up to [reach] to the left.
void _aside(Layers from, int layer, int reach, List<Layers> to) {
  final w = from.width, h = from.height, n = w * h, start = layer * from.stride * 4, f = from.numbers;
  for (var d = -reach; d <= reach; d++) {
    final t = to[d + reach].numbers;
    if (d <= 0) {
      t.setRange(-d, n, f, start);
    } else {
      t.setRange(0, n - d, f, start + d);
    }
    for (var y = 0; y < h; y++) {
      for (var x = d <= 0 ? 0 : w - d; x < (d <= 0 ? -d : w); x++) {
        t[y * w + x] = 0;
      }
    }
  }
}

@pragma('vm:unsafe:no-bounds-checks')
void _addTo(Float32x4List to, int at, Float32x4List from, int start, int many, double share) {
  final s = Float32x4.splat(share);
  for (var i = 0; i < many; i++) {
    to[at + i] = to[at + i] + s * from[start + i];
  }
}

Layers _add(List<Layers> from, List<num> shares, bool cut) {
  final a = from.first, to = Layers(a.count, a.width, a.height), zero = Float32x4.zero();
  for (final (i, layers) in from.indexed) {
    _addTo(to.data, 0, layers.data, 0, to.data.length, shares[i].toDouble());
  }
  if (cut) {
    for (var i = 0; i < to.data.length; i++) {
      to.data[i] = to.data[i].max(zero);
    }
  }
  return to;
}

/// Twice as wide and high, with smooth steps between the numbers.
Layers _double(Layers from) {
  final w = from.width, h = from.height, to = Layers(from.count, w * 2, h * 2), f = from.numbers, t = to.numbers;
  for (var l = 0; l < from.count; l++) {
    final s = l * from.stride * 4;
    var p = l * to.stride * 4;
    for (var y = 0; y < h * 2; y++) {
      final near = s + (y >> 1) * w, far = s + ((y >> 1) + (y.isOdd ? 1 : -1)).clamp(0, h - 1) * w;
      for (var x = 0; x < w * 2; x++) {
        final a = x >> 1, b = x.isOdd ? min(a + 1, w - 1) : max(a - 1, 0);
        t[p++] = 0.5625 * f[near + a] + 0.1875 * (f[near + b] + f[far + a]) + 0.0625 * f[far + b];
      }
    }
  }
  return to;
}

/// Half as wide and high, with the largest number of those around.
Layers _halve(Layers from) {
  final w = from.width, h = from.height, to = Layers(from.count, w ~/ 2, h ~/ 2), f = from.numbers, t = to.numbers;
  for (var l = 0; l < from.count; l++) {
    final s = l * from.stride * 4;
    var p = l * to.stride * 4;
    for (var y = 0; y < h; y += 2) {
      for (var x = 0; x < w; x += 2) {
        var most = f[s + y * w + x];
        for (var v = max(0, y - 1); v <= min(h - 1, y + 1); v++) {
          for (var u = max(0, x - 1); u <= min(w - 1, x + 1); u++) {
            final n = f[s + v * w + u];
            if (n > most) most = n;
          }
        }
        t[p++] = most;
      }
    }
  }
  return to;
}

/// One number for each layer.
Layers _mean(Layers from) {
  final to = Layers(from.count, 1, 1), n = from.width * from.height;
  for (var l = 0; l < from.count; l++) {
    var sum = 0.0;
    for (var i = 0; i < n; i++) {
      sum += from.numbers[l * from.stride * 4 + i];
    }
    to.numbers[l * to.stride * 4] = sum / n;
  }
  return to;
}

/// Lets each layer through as far as [gate] says, from -3 (not at all) to 3 (whole).
Layers _gate(Layers from, Layers gate) {
  final to = Layers(from.count, from.width, from.height);
  for (var l = 0; l < from.count; l++) {
    final share = ((gate.numbers[l * gate.stride * 4] + 3) / 6).clamp(0.0, 1.0);
    _addTo(to.data, l * to.stride, from.data, l * from.stride, from.stride, share);
  }
  return to;
}
