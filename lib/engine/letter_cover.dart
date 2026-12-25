/// Boxes over words in a picture. The words that go with a scan are often only roughly where the picture shows them, and a
/// box around them would leave the edge of a letter in sight, or a whole one.
library;

import 'dart:math';
import 'dart:typed_data';

import 'package:collection/collection.dart';
import 'package:image/image.dart' as img;
import 'package:pdfrx_engine/pdfrx_engine.dart' show PdfRect;

import 'native.dart';
import 'page_look.dart';

/// Some pixels that touch each other, and how many of them a box covers.
typedef _Blot = ({int left, int top, int right, int bottom, int covered, int size});

/// A page as it looks, to see where its letters end.
class LetterCover {
  LetterCover(FPDF_PAGE page) : this._(page, PageOrigin.of(page));

  LetterCover._(FPDF_PAGE page, this._origin)
    : _scale = min(2.0, 4000 / max(_origin.width, _origin.height)),
      _look = drawSeen(page, min(2.0, 4000 / max(_origin.width, _origin.height)));

  final PageOrigin _origin;
  final double _scale;
  final img.Image _look;

  /// [box], grown until it hides every letter it is about: those it covers in part, and the rest of the same word.
  /// Null if there is not a letter below it, which means that the words are somewhere else. The word is [turned] if it runs
  /// up or down the page.
  PdfRect? around(PdfRect box, {bool turned = false}) {
    final high = max(4.0, (turned ? box.width : box.height) * _scale);
    final top = _origin.y + _origin.height;
    final left = (box.left - _origin.x) * _scale, right = (box.right - _origin.x) * _scale;
    final above = (top - box.top) * _scale, below = (top - box.bottom) * _scale;
    // Far enough to find the rest of a word on either side, and the feet of its letters.
    final along = high * 4, across = high;
    final x0 = max(0, (left - (turned ? across : along)).floor()),
        y0 = max(0, (above - (turned ? along : across)).floor());
    final x1 = min(_look.width, (right + (turned ? across : along)).ceil());
    final y1 = min(_look.height, (below + (turned ? along : across)).ceil());
    if (x1 - x0 < 2 || y1 - y0 < 2) return null;

    bool isCovered(int x, int y) => x + 0.5 >= left && x + 0.5 <= right && y + 0.5 >= above && y + 0.5 <= below;
    final blots = _blots(x0, y0, x1, y1, isCovered).where((b) {
      final w = b.right - b.left, h = b.bottom - b.top, thin = min(w, h), long = max(w, h);
      // Rules, frames and photos are no letters.
      return !(turned ? w > high * 1.8 : h > high * 1.8) && !(long > high * 1.5 && thin < high * 0.12);
    }).toList();
    final own = blots.where((b) => b.covered > b.size * 0.3).sortedBy<num>((b) => -b.covered);
    if (own.isEmpty) return null;

    // Letters of a word stand closer together than words do. Where one is thin, such as the 1 in 12, that is hard to tell,
    // but the word is about as wide as the one behind it.
    final rest = blots.toSet();
    _Blot wordAround(_Blot letter, {double long = 0}) {
      var word = letter;
      num apart(_Blot e) =>
          turned ? max(e.top - word.bottom, word.top - e.bottom) : max(e.left - word.right, word.left - e.right);
      bool isBeside(_Blot e) => turned
          ? min(e.right, word.right) - max(e.left, word.left) > (e.right - e.left) * 0.3
          : min(e.bottom, word.bottom) - max(e.top, word.top) > (e.bottom - e.top) * 0.3;
      while (true) {
        final next = rest.where(isBeside).sortedBy(apart).firstOrNull;
        if (next == null) return word;
        final both = _both(word, next), tall = turned ? word.right - word.left : word.bottom - word.top;
        final isMissing = _long(word, turned) < long * 0.92 && _long(both, turned) < long * 1.25;
        if (apart(next) > (isMissing ? high * 0.3 : max(tall * 0.14, high * 0.08))) return word;
        word = both;
        rest.remove(next);
      }
    }

    var (l, t, r, b) = (left, above, right, below);
    for (final (i, letter) in own.indexed) {
      if (!rest.remove(letter)) continue;
      final word = wordAround(letter, long: i > 0 ? 0 : (turned ? below - above : right - left));
      (l, t, r, b) = (min(l, word.left - 1), min(t, word.top - 1), max(r, word.right + 1), max(b, word.bottom + 1));
    }
    return PdfRect(l / _scale + _origin.x, top - t / _scale, r / _scale + _origin.x, top - b / _scale);
  }

  static int _long(_Blot b, bool turned) => turned ? b.bottom - b.top : b.right - b.left;

  static _Blot _both(_Blot a, _Blot b) => (
    left: min(a.left, b.left),
    top: min(a.top, b.top),
    right: max(a.right, b.right),
    bottom: max(a.bottom, b.bottom),
    covered: a.covered + b.covered,
    size: a.size + b.size,
  );

  List<_Blot> _blots(int x0, int y0, int x1, int y1, bool Function(int x, int y) isCovered) {
    final w = x1 - x0, h = y1 - y0, light = Uint8List(w * h), many = Uint32List(256);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final p = _look.getPixel(x0 + x, y0 + y);
        many[light[y * w + x] = (p.r * 3 + p.g * 6 + p.b) ~/ 10]++;
      }
    }
    // Paper is what there is most of.
    var paper = 0;
    for (var v = 0; v < 256; v++) {
      if (many[v] > many[paper]) paper = v;
    }
    final seen = Uint8List(w * h), out = <_Blot>[], todo = <int>[];
    bool isInk(int i) => (light[i] - paper).abs() > 48;
    for (var start = 0; start < light.length; start++) {
      if (seen[start] != 0 || !isInk(start)) continue;
      var (left, top, right, bottom, covered, size) = (w, h, 0, 0, 0, 0);
      seen[start] = 1;
      todo.add(start);
      while (todo.isNotEmpty) {
        final i = todo.removeLast(), x = i % w, y = i ~/ w;
        (left, top, right, bottom) = (min(left, x), min(top, y), max(right, x + 1), max(bottom, y + 1));
        size++;
        if (isCovered(x0 + x, y0 + y)) covered++;
        for (var ny = max(0, y - 1); ny <= min(h - 1, y + 1); ny++) {
          for (var nx = max(0, x - 1); nx <= min(w - 1, x + 1); nx++) {
            final n = ny * w + nx;
            if (seen[n] == 0 && isInk(n)) {
              seen[n] = 1;
              todo.add(n);
            }
          }
        }
      }
      out.add((left: x0 + left, top: y0 + top, right: x0 + right, bottom: y0 + bottom, covered: covered, size: size));
    }
    return out;
  }
}
