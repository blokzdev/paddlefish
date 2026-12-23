import 'dart:math';

import 'package:material_ui/material_ui.dart';

/// A line that shows what something being moved is in line with.
typedef Guide = (Offset from, Offset to);

/// Pulls [box] in line with the edges and middles of [others], or the middle of [page], if it is within [reach] of that
/// already. Also returns the lines to show for it.
(Rect, List<Guide>) lineUp(Rect box, Iterable<Rect> others, Rect page, {double reach = 6}) {
  /// How far to go along one side, and the boxes that then are in line.
  (double, List<Rect>) nearest(List<double Function(Rect)> marks) {
    var best = reach, by = 0.0;
    final found = <Rect>[];
    void look(Rect other, Iterable<double Function(Rect)> marks) {
      for (final mark in marks) {
        final off = mark(other) - mark(box);
        if (off.abs() < best - 0.01) {
          best = off.abs();
          by = off;
          found.clear();
        }
        if (off.abs() < reach && (off - by).abs() <= 0.01) found.add(other);
      }
    }

    // Only the middle of a page means something. Its edges are where the paper ends.
    look(page, [marks[1]]);
    for (final other in others) {
      look(other, marks);
    }
    return (by, found);
  }

  final across = [(Rect r) => r.left, (Rect r) => r.center.dx, (Rect r) => r.right];
  final down = [(Rect r) => r.top, (Rect r) => r.center.dy, (Rect r) => r.bottom];
  final (dx, inColumn) = nearest(across);
  final (dy, inRow) = nearest(down);
  final to = box.shift(Offset(dx, dy));
  const past = 10.0;
  return (
    to,
    [
      for (final mark in across)
        if (inColumn.where((r) => (mark(r) - mark(to)).abs() < 0.05).toList() case final met when met.isNotEmpty)
          (
            Offset(mark(to), met.fold(to.top, (y, r) => min(y, r.top)) - past),
            Offset(mark(to), met.fold(to.bottom, (y, r) => max(y, r.bottom)) + past),
          ),
      for (final mark in down)
        if (inRow.where((r) => (mark(r) - mark(to)).abs() < 0.05).toList() case final met when met.isNotEmpty)
          (
            Offset(met.fold(to.left, (x, r) => min(x, r.left)) - past, mark(to)),
            Offset(met.fold(to.right, (x, r) => max(x, r.right)) + past, mark(to)),
          ),
    ],
  );
}

class GuidePainter extends CustomPainter {
  GuidePainter(this.guides, this.color);
  final List<Guide> guides;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    for (final (from, to) in guides) {
      canvas
        ..drawLine(from, to, _pen(Colors.white, 3))
        ..drawLine(from, to, _pen(color, 1.25));
    }
  }

  static Paint _pen(Color color, double width) => Paint()
    ..color = color
    ..strokeWidth = width;

  @override
  bool shouldRepaint(GuidePainter old) => old.guides != guides || old.color != color;
}
