import 'dart:ui';

import 'package:pdfrx/pdfrx.dart' hide PdfPoint, PdfRect;

import '../../engine/engine.dart';

extension LaidOut on PdfViewerController {
  /// Whether the pages have places on the screen. The viewer calls itself ready a moment before that, and has no way to
  /// ask but to try.
  bool get isLaidOut {
    if (!isReady) return false;
    try {
      return layout.pageLayouts.length == pages.length && !viewSize.isEmpty;
    } on TypeError {
      return false;
    }
  }
}

/// Where one page sits on the screen right now, and how to get between the two.
class PageSpot {
  const PageSpot(this.page, this.rect);
  final PdfPage page;

  /// The page's box in the viewer's own coordinates.
  final Rect rect;

  static PageSpot? of(PdfViewerController pdf, int number) {
    if (!pdf.isLaidOut || number < 1 || number > pdf.pages.length) return null;
    final r = pdf.layout.pageLayouts[number - 1];
    return PageSpot(
      pdf.pages[number - 1],
      Rect.fromPoints(pdf.documentToLocal(r.topLeft), pdf.documentToLocal(r.bottomRight)),
    );
  }

  /// The page under [at], or the nearest one when [at] is just off a page.
  static PageSpot? under(PdfViewerController pdf, Offset at, {double reach = 0}) {
    if (!pdf.isLaidOut) return null;
    for (var n = 1; n <= pdf.pages.length; n++) {
      final spot = of(pdf, n);
      if (spot != null && spot.rect.inflate(reach).contains(at)) return spot;
    }
    return null;
  }

  int get number => page.pageNumber;

  /// Screen pixels per point.
  double get zoom => rect.width / page.width;

  /// Quarter turns marks need so they read upright here.
  int get turns => page.rotation.index;

  Offset point(PdfPoint p) => p.toOffsetInDocument(page: page, pageRect: rect);
  Rect box(PdfRect r) => r.toRectInDocument(page: page, pageRect: rect);

  PdfPoint toPage(Offset local) => (local - rect.topLeft).toPdfPoint(page: page, scaledPageSize: rect.size);
  PdfRect boxToPage(Rect local) => local.shift(-rect.topLeft).toPdfRect(page: page, scaledPageSize: rect.size);

  Offset clamp(Offset at) =>
      Offset(at.dx.clamp(rect.left, rect.right).toDouble(), at.dy.clamp(rect.top, rect.bottom).toDouble());

  /// Slides [box] the least distance that puts it on the page.
  Rect keepIn(Rect box) {
    double slide(double from, double to, double lo, double hi) => to - from > hi - lo
        ? lo - from
        : from < lo
        ? lo - from
        : to > hi
        ? hi - to
        : 0;
    return box.shift(
      Offset(slide(box.left, box.right, rect.left, rect.right), slide(box.top, box.bottom, rect.top, rect.bottom)),
    );
  }
}
