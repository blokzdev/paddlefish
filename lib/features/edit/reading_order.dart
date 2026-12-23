import 'dart:math';

import '../../engine/engine.dart';
import 'edit_part.dart';

/// What is on [page] in the order it is read: columns one after another, but a table row by row. Pictures behind text come
/// last.
List<EditPart> inReadingOrder(int page, PageParts parts) {
  bool isBehind(PagePicture p) => parts.texts.any((t) => p.rect.merge(t.rect) == p.rect);
  return [
    ..._sort([
      for (final t in parts.texts) EditPart(page, text: t),
      for (final p in parts.pictures)
        if (!isBehind(p)) EditPart(page, picture: p),
    ]),
    for (final p in parts.pictures)
      if (isBehind(p)) EditPart(page, picture: p),
  ];
}

List<EditPart> _sort(List<EditPart> parts) {
  final (gutter, columns) = _split(parts, (r) => (r.left, r.right));
  final (gap, rows) = _split(parts, (r) => (-r.top, -r.bottom));
  if (columns == null && rows == null) return parts;
  // A wide gap sets apart a title from what is below it, whatever columns there are.
  final (first, rest) = rows != null && (columns == null || gap > gutter * 1.5 || _isTable(parts)) ? rows : columns!;
  return [..._sort(first), ..._sort(rest)];
}

/// Splits [parts] at the widest gap along one side of the page, if there is any.
(double, (List<EditPart>, List<EditPart>)?) _split(
  List<EditPart> parts,
  (double from, double to) Function(PdfRect) side,
) {
  final sorted = [for (final p in parts) (p, side(p.rect))]..sort((a, b) => a.$2.$1.compareTo(b.$2.$1));
  var end = double.negativeInfinity, widest = 0.0, at = 0;
  for (final (i, (_, (from, to))) in sorted.indexed) {
    if (i > 0 && from - end > widest) (widest, at) = (from - end, i);
    end = max(end, to);
  }
  if (at == 0) return (0, null);
  // Whatever isn't split keeps the order it had.
  final first = sorted.take(at).map((s) => s.$1).toSet();
  return (widest, (parts.where(first.contains).toList(), parts.where((p) => !first.contains(p)).toList()));
}

/// Whether most of [parts] are single lines of text that stand beside another one.
bool _isTable(List<EditPart> parts) {
  final lines = [
    for (final p in parts)
      if (p.text case final t? when t.lines.length == 1) t,
  ];
  bool hasMate(TextBlock t) => lines.any(
    (other) => !identical(other, t) && (other.start.y - t.start.y).abs() < min(other.look.size, t.look.size) * 0.3,
  );
  return lines.where(hasMate).length > parts.length * 0.5;
}
