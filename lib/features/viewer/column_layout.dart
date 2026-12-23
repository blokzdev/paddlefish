import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:pdfrx/pdfrx.dart';

/// Pages under each other. One that is wider than most, such as a map between letters, is shown smaller. It would make
/// all the others small otherwise, as the widest page decides what fits on the screen.
class ColumnLayout extends PdfPageLayoutStrategy {
  const ColumnLayout({this.spacing = 10, this.margin = 8});
  final double spacing, margin;

  static const _paper = 595.0;

  /// How wide the widest page is shown: like the page in the middle when all are lined up by width, though never
  /// narrower than a sheet of ordinary paper.
  static double widthOf(List<PdfPage> pages) {
    final widths = [for (final p in pages) p.width]..sort();
    return min(widths.last, max(widths[(widths.length - 1) ~/ 2], _paper));
  }

  @override
  PdfPageLayout resolve(PdfPageLayoutContext context) {
    final width = widthOf(context.pages), places = <Rect>[];
    var top = margin;
    for (final page in context.pages) {
      final scale = min(1.0, width / page.width), size = Size(page.width, page.height) * scale;
      places.add(Offset(margin + (width - size.width) / 2, top) & size);
      top += size.height + spacing;
    }
    return PdfPageLayout(
      pageLayouts: places,
      documentSize: Size(width + 2 * margin, top - spacing + margin),
      margin: margin,
      primaryAxis: Axis.vertical,
    );
  }

  @override
  bool operator ==(Object other) => other is ColumnLayout && other.spacing == spacing && other.margin == margin;

  @override
  int get hashCode => Object.hash(spacing, margin);
}
