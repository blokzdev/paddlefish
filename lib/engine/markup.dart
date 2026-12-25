/// The marks Paddlefish can place on a page, as plain immutable data.
///
/// The PDF itself is the source of truth; a [Markup] is what we read out of it or are about to write into it.
/// Coordinates are page space: points, origin bottom left, before page rotation.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:pdfrx_engine/pdfrx_engine.dart' show PdfPoint, PdfRect;

import '../l10n/l10n.dart';

export 'package:pdfrx_engine/pdfrx_engine.dart' show PdfPoint, PdfRect;

enum MarkupType {
  highlight,
  underline,
  strikeout,
  squiggly,
  pen,
  marker,
  rectangle,
  ellipse,
  line,
  arrow,
  text,
  note,
  image,
  stamp,
  signature,

  /// Something another app made that we can show, move and delete, but not restyle.
  other;

  String get label => switch (this) {
    highlight => l10n.highlightMark,
    underline => l10n.underlineMark,
    strikeout => l10n.strikethroughMark,
    squiggly => l10n.wavyLine,
    pen => l10n.drawing,
    marker => l10n.marker,
    rectangle => l10n.box,
    ellipse => l10n.oval,
    line => l10n.line,
    arrow => l10n.arrow,
    text => l10n.text,
    note => l10n.comment,
    image => l10n.picture,
    stamp => l10n.stamp,
    signature => l10n.signature,
    other => l10n.annotation,
  };

  bool get isTextMark => index <= squiggly.index;
  bool get isInk => this == pen || this == marker;
  bool get isLine => this == line || this == arrow;
  bool get isShape => this == rectangle || this == ellipse;
  bool get isPicture => this == image || this == stamp || this == signature;
  bool get hasStroke => isInk || isShape || isLine;
  bool get canMove => !isTextMark;
  bool get canResize => canMove && this != note;
}

enum MarkupFont { sans, serif, hand }

enum MarkupAlign { left, center, right }

class Markup {
  const Markup({
    required this.id,
    required this.type,
    required this.page,
    required this.rect,
    this.color = 0xF2B705,
    this.fill,
    this.opacity = 1,
    this.width = 2,
    this.quads = const [],
    this.strokes = const [],
    this.text = '',
    this.author = '',
    this.modified,
    this.font = MarkupFont.sans,
    this.fontSize = 14,
    this.align = MarkupAlign.left,
    this.turns = 0,
    this.image,
  });

  final String id;
  final MarkupType type;

  /// 1-based.
  final int page;
  final PdfRect rect;

  /// 0xRRGGBB.
  final int color;
  final int? fill;
  final double opacity;
  final double width;

  /// One box per line of marked text.
  final List<PdfRect> quads;
  final List<List<PdfPoint>> strokes;

  /// The words of a text box or a stamp, or the comment attached to any other mark.
  final String text;
  final String author;
  final DateTime? modified;
  final MarkupFont font;
  final double fontSize;
  final MarkupAlign align;

  /// Quarter turns clockwise, so text reads upright on rotated pages.
  final int turns;

  /// Encoded PNG or JPEG for [MarkupType.isPicture]. Null once read back from a file.
  final Uint8List? image;

  /// Whether we hold everything needed to write this mark again from scratch.
  bool get isRebuildable => type != MarkupType.other && (!type.isPicture || image != null || strokes.isNotEmpty);

  /// Whether this carries a comment: words that the page itself doesn't show.
  bool get hasComment => text.isNotEmpty && !const {MarkupType.text, MarkupType.stamp, MarkupType.other}.contains(type);

  /// Whether [other] is the same mark but for its comment, so that nothing has to be drawn again.
  bool looksLike(Markup other) =>
      id == other.id &&
      page == other.page &&
      (type != MarkupType.text || text == other.text) &&
      identical(quads, other.quads) &&
      identical(strokes, other.strokes) &&
      identical(image, other.image) &&
      extras == other.extras;

  static final _random = Random.secure();
  static String newId() => 'pf-${List.generate(4, (_) => _random.nextInt(1 << 16).toRadixString(16)).join()}';

  Markup copyWith({
    String? id,
    int? page,
    PdfRect? rect,
    int? color,
    int? Function()? fill,
    double? opacity,
    double? width,
    List<PdfRect>? quads,
    List<List<PdfPoint>>? strokes,
    String? text,
    String? author,
    DateTime? modified,
    MarkupFont? font,
    double? fontSize,
    MarkupAlign? align,
    MarkupType? type,
  }) => Markup(
    id: id ?? this.id,
    type: type ?? this.type,
    page: page ?? this.page,
    rect: rect ?? this.rect,
    color: color ?? this.color,
    fill: fill == null ? this.fill : fill(),
    opacity: opacity ?? this.opacity,
    width: width ?? this.width,
    quads: quads ?? this.quads,
    strokes: strokes ?? this.strokes,
    text: text ?? this.text,
    author: author ?? this.author,
    modified: modified ?? this.modified,
    font: font ?? this.font,
    fontSize: fontSize ?? this.fontSize,
    align: align ?? this.align,
    turns: turns,
    image: image,
  );

  /// Moves and scales the mark, and everything drawn inside it, to fill [to].
  Markup fitInto(PdfRect to) {
    final sx = rect.width == 0 ? 1.0 : to.width / rect.width;
    final sy = rect.height == 0 ? 1.0 : to.height / rect.height;
    PdfPoint map(PdfPoint p) => PdfPoint(to.left + (p.x - rect.left) * sx, to.bottom + (p.y - rect.bottom) * sy);
    return copyWith(
      rect: to,
      // A signature is a picture made of strokes, so its line grows with it.
      width: type == MarkupType.signature ? width * min(sx, sy) : width,
      strokes: [for (final s in strokes) s.map(map).toList()],
      quads: [
        for (final q in quads)
          () {
            final a = map(PdfPoint(q.left, q.bottom)), b = map(PdfPoint(q.right, q.top));
            return PdfRect(a.x, b.y, b.x, a.y);
          }(),
      ],
    );
  }

  /// What standard PDF keys can't hold. Stored next to them so other apps are unaffected.
  String get extras => jsonEncode({
    'v': 1,
    't': type.name,
    'r': [rect.left, rect.top, rect.right, rect.bottom],
    'w': width,
    'c': color,
    'o': _round(opacity),
    if (fill != null) 'f': fill,
    if (type == MarkupType.text) ...{'n': font.name, 's': fontSize, 'a': align.name},
    if (turns != 0) 'q': turns,
    if (type == MarkupType.signature && strokes.isNotEmpty)
      'k': [
        for (final s in strokes)
          [
            for (final p in s) ...[_round(p.x), _round(p.y)],
          ],
      ],
  });

  static double _round(double v) => (v * 100).roundToDouble() / 100;
}

/// The box that surrounds [points], grown by [pad].
PdfRect boundsOf(Iterable<PdfPoint> points, {double pad = 0}) {
  var l = double.infinity, b = double.infinity, r = double.negativeInfinity, t = double.negativeInfinity;
  for (final p in points) {
    l = min(l, p.x);
    r = max(r, p.x);
    b = min(b, p.y);
    t = max(t, p.y);
  }
  if (l > r) return PdfRect.empty;
  return PdfRect(l - pad, t + pad, r + pad, b - pad);
}

/// Drops points that don't change the shape of a stroke by more than [tolerance] points.
List<PdfPoint> simplifyStroke(List<PdfPoint> points, {double tolerance = 0.25}) {
  if (points.length < 3) return points;
  final keep = List.filled(points.length, false);
  keep.first = keep.last = true;
  final stack = [(0, points.length - 1)];
  while (stack.isNotEmpty) {
    final (from, to) = stack.removeLast();
    var worst = 0.0, at = -1;
    final a = points[from], b = points[to];
    final dx = b.x - a.x, dy = b.y - a.y, len2 = dx * dx + dy * dy;
    for (var i = from + 1; i < to; i++) {
      final p = points[i];
      final t = len2 == 0 ? 0.0 : (((p.x - a.x) * dx + (p.y - a.y) * dy) / len2).clamp(0.0, 1.0);
      final ex = p.x - a.x - t * dx, ey = p.y - a.y - t * dy;
      final d = ex * ex + ey * ey;
      if (d > worst) (worst, at) = (d, i);
    }
    if (worst > tolerance * tolerance) {
      keep[at] = true;
      stack
        ..add((from, at))
        ..add((at, to));
    }
  }
  return [
    for (var i = 0; i < points.length; i++)
      if (keep[i]) points[i],
  ];
}

/// A smooth curve through [points]: a start point followed by cubic segments (two control points and an end).
///
/// Both the on-screen preview and the saved PDF use this, so a stroke never changes shape when it lands.
({PdfPoint start, List<(PdfPoint, PdfPoint, PdfPoint)> curves}) smoothStroke(List<PdfPoint> points) {
  final curves = <(PdfPoint, PdfPoint, PdfPoint)>[];
  for (var i = 0; i < points.length - 1; i++) {
    final p0 = points[max(0, i - 1)], p1 = points[i], p2 = points[i + 1], p3 = points[min(points.length - 1, i + 2)];
    curves.add((
      PdfPoint(p1.x + (p2.x - p0.x) / 6, p1.y + (p2.y - p0.y) / 6),
      PdfPoint(p2.x - (p3.x - p1.x) / 6, p2.y - (p3.y - p1.y) / 6),
      p2,
    ));
  }
  return (start: points.first, curves: curves);
}

/// The shaft end and the three corners of an arrow head for a line from [a] to [b].
({PdfPoint neck, List<PdfPoint> head}) arrowHead(PdfPoint a, PdfPoint b, double width) {
  final dx = b.x - a.x, dy = b.y - a.y, len = sqrt(dx * dx + dy * dy);
  if (len == 0) return (neck: b, head: [b, b, b]);
  final ux = dx / len, uy = dy / len;
  final size = min(len, 6 + width * 3.2), half = size * 0.42;
  final base = PdfPoint(b.x - ux * size, b.y - uy * size);
  return (
    neck: PdfPoint(b.x - ux * size * 0.8, b.y - uy * size * 0.8),
    head: [b, PdfPoint(base.x - uy * half, base.y + ux * half), PdfPoint(base.x + uy * half, base.y - ux * half)],
  );
}
