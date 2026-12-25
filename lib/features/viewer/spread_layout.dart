import 'package:flutter/widgets.dart';
import 'package:pdfrx/pdfrx.dart';

/// Pages two by two like an open book, one pair below the other or beside it. A page on its own, such as a cover, is in the
/// middle.
class SpreadLayout extends PdfPageLayoutStrategy {
  const SpreadLayout({required this.isSideways, this.margin = 8});
  final bool isSideways;
  final double margin;

  @override
  PdfPageLayout resolve(PdfPageLayoutContext context) {
    final down = FacingPagesLayout(margin: margin, fitMode: PdfFitMode.fit).resolve(context);
    if (down.spreads.isEmpty || !context.paged) return down;
    // Every slot is as big as the view. The pages go to the middle of theirs: sideways, a cover on its own would otherwise
    // pull the next page into sight.
    final slots = down.spreadSlots, pages = [...down.pageLayouts], width = down.documentSize.width;
    for (final (i, spread) in down.spreads.indexed) {
      final toMiddle = width / 2 - down.spreadBounds[i].center.dx;
      final by = isSideways ? Offset(i * width + toMiddle, -slots[i].top) : Offset(toMiddle, 0);
      for (final n in spread.pageNumbers) {
        pages[n - 1] = pages[n - 1].shift(by);
      }
    }
    final size = down.documentSize;
    return PdfPageLayout(
      pageLayouts: pages,
      documentSize: isSideways ? Size(width * slots.length, size.height / slots.length) : size,
      margin: margin,
      fitMode: PdfFitMode.fit,
      primaryAxis: isSideways ? Axis.horizontal : Axis.vertical,
      spreads: down.spreads,
    );
  }

  @override
  bool operator ==(Object other) => other is SpreadLayout && other.margin == margin && other.isSideways == isSideways;

  @override
  int get hashCode => Object.hash(margin, isSideways);
}
