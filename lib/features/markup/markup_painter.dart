import 'dart:math';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../engine/engine.dart';
import '../viewer/night.dart';
import '../viewer/page_spot.dart';

/// Font family on screen for each font in the PDF. They are the same files, so nothing shifts when text lands.
String familyOf(MarkupFont font) => switch (font) {
  MarkupFont.sans => 'Noto Sans',
  MarkupFont.serif => 'Noto Serif',
  MarkupFont.hand => 'Caveat',
};

TextStyle textStyleOf(Markup m, double zoom) => TextStyle(
  fontFamily: familyOf(m.font),
  fontSize: m.fontSize * zoom,
  height: 1.3,
  letterSpacing: 0,
  color: Color(0xFF000000 | m.color),
);

/// Draws one mark over the page the way the PDF will, while it is being made or moved.
class DraftPainter extends CustomPainter {
  DraftPainter(this.mark, this.spot, this.picture, {this.night = false});
  final Markup mark;
  final PageSpot spot;
  final ui.Image? picture;

  /// Whether the page is dark, where ink turns light.
  final bool night;

  @override
  void paint(Canvas canvas, Size size) {
    final isTurned = night && mark.type != MarkupType.image && mark.type != MarkupType.highlight;
    if (isTurned) canvas.saveLayer(Offset.zero & size, Paint()..colorFilter = nightScan);
    _draw(canvas);
    if (isTurned) canvas.restore();
  }

  void _draw(Canvas canvas) {
    final m = mark, zoom = spot.zoom, box = spot.box(m.rect);
    final color = Color(0xFF000000 | m.color).withValues(alpha: m.opacity);
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = m.width * zoom
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.clipRect(spot.rect);
    switch (m.type) {
      case MarkupType.highlight:
        final paint = Paint()
          ..color = night ? Color(0xFF000000 | nightOf(m.color >> 16, m.color >> 8 & 0xFF, m.color & 0xFF)) : color
          ..blendMode = night ? BlendMode.screen : BlendMode.multiply;
        for (final q in m.quads) {
          canvas.drawRect(spot.box(q), paint);
        }
      case MarkupType.underline || MarkupType.squiggly || MarkupType.strikeout:
        line.strokeWidth = max(1, zoom);
        for (final q in m.quads) {
          final b = spot.box(q), y = m.type == MarkupType.strikeout ? b.center.dy : b.bottom - zoom;
          canvas.drawLine(Offset(b.left, y), Offset(b.right, y), line);
        }
      case MarkupType.pen || MarkupType.marker || MarkupType.signature when m.strokes.isNotEmpty:
        for (final s in m.strokes.where((s) => s.isNotEmpty)) {
          canvas.drawPath(strokePath(s, spot.point), line);
        }
      case MarkupType.line:
        canvas.drawLine(spot.point(m.strokes.first.first), spot.point(m.strokes.first.last), line);
      case MarkupType.arrow:
        final a = m.strokes.first.first, arrow = arrowHead(a, m.strokes.first.last, m.width);
        canvas
          ..drawLine(spot.point(a), spot.point(arrow.neck), line)
          ..drawPath(Path()..addPolygon(arrow.head.map(spot.point).toList(), true), Paint()..color = color);
      case MarkupType.rectangle || MarkupType.ellipse:
        final draw = m.type == MarkupType.rectangle ? canvas.drawRect : canvas.drawOval;
        if (m.fill != null) draw(box, Paint()..color = Color(0xFF000000 | m.fill!).withValues(alpha: m.opacity));
        draw(box, line);
      case MarkupType.text:
        TextPainter(
            text: TextSpan(text: m.text, style: textStyleOf(m, zoom)),
            textAlign: TextAlign.values.byName(m.align.name),
            textDirection: TextDirection.ltr,
          )
          ..layout(minWidth: box.width - 8 * zoom, maxWidth: box.width - 8 * zoom)
          ..paint(canvas, box.topLeft + Offset(4 * zoom, 4 * zoom))
          ..dispose();
      case MarkupType.image || MarkupType.stamp || MarkupType.signature when picture != null:
        final from = Rect.fromLTWH(0, 0, picture!.width.toDouble(), picture!.height.toDouble());
        canvas.drawImageRect(picture!, from, box, Paint()..filterQuality = FilterQuality.medium);
      default:
        // Something we can move but not draw. The frame shows where it will go.
        canvas.drawRect(box, Paint()..color = color.withValues(alpha: 0.18));
    }
  }

  @override
  bool shouldRepaint(DraftPainter old) => true;
}

/// A smooth path through [points], the same curve the PDF gets.
Path strokePath(List<PdfPoint> points, Offset Function(PdfPoint) to) {
  final s = smoothStroke(points), start = to(s.start), path = Path()..moveTo(start.dx, start.dy);
  if (s.curves.isEmpty) path.lineTo(start.dx + 0.01, start.dy);
  for (final (c1, c2, end) in s.curves) {
    final a = to(c1), b = to(c2), e = to(end);
    path.cubicTo(a.dx, a.dy, b.dx, b.dy, e.dx, e.dy);
  }
  return path;
}
