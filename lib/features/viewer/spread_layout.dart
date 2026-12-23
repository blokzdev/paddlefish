import 'package:flutter/widgets.dart';
import 'package:pdfrx/pdfrx.dart';

/// Pages two by two like an open book, turned sideways as [SequentialPagesLayout] can do for single pages.
class SidewaysSpreadLayout extends PdfPageLayoutStrategy {
  const SidewaysSpreadLayout({this.margin = 8});
  final double margin;

  @override
  PdfPageLayout resolve(PdfPageLayoutContext context) {
    final down = FacingPagesLayout(margin: margin, fitMode: PdfFitMode.fit).resolve(context);
    if (down.spreads.isEmpty || !context.paged) return down;
    // Every slot is as big as the view. Lay them side by side, with the pages in the middle of theirs: a cover on its own
    // would otherwise pull the next page into sight.
    final slots = down.spreadSlots, pages = [...down.pageLayouts], width = down.documentSize.width;
    for (final (i, spread) in down.spreads.indexed) {
      final x = i * width + width / 2 - down.spreadBounds[i].center.dx;
      for (final n in spread.pageNumbers) {
        pages[n - 1] = pages[n - 1].translate(x, -slots[i].top);
      }
    }
    return PdfPageLayout(
      pageLayouts: pages,
      documentSize: Size(width * slots.length, down.documentSize.height / slots.length),
      margin: margin,
      fitMode: PdfFitMode.fit,
      primaryAxis: Axis.horizontal,
      spreads: down.spreads,
    );
  }

  @override
  bool operator ==(Object other) => other is SidewaysSpreadLayout && other.margin == margin;

  @override
  int get hashCode => margin.hashCode;
}
