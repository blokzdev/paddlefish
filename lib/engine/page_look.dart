/// Drawing pages to compare them.
library;

import 'dart:ffi';
import 'dart:math';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:pdfrx_engine/pdfrx_engine.dart' show PdfRect;

import '../l10n/l10n.dart';
import 'image_objects.dart';
import 'native.dart';

/// Draws a page without its rotation. [scale] is pixels per point, and [marks] draws what lies on top too.
img.Image drawPage(FPDF_DOCUMENT doc, int number, double scale, {bool marks = false}) =>
    withPage(doc, number, (page) => drawSeen(page, scale, marks: marks));

/// The same for a page that is open.
img.Image drawSeen(FPDF_PAGE page, double scale, {bool marks = false}) {
  final box = PageOrigin.of(page), turns = pdf.FPDFPage_GetRotation(page);
  final w = max(1, (box.width * scale).round()), h = max(1, (box.height * scale).round());
  final bitmap = pdf.FPDFBitmap_Create(w, h, 0);
  if (bitmap == nullptr) throw EngineException(l10n.notEnoughMemoryDisplayPage);
  try {
    pdf.FPDFBitmap_FillRect(bitmap, 0, 0, w, h, 0xFFFFFFFF);
    // Turn the page back while drawing, so pictures of it are always in raw page directions.
    pdf.FPDF_RenderPageBitmap(bitmap, page, 0, 0, w, h, (4 - turns) & 3, marks ? FPDF_ANNOT : 0);
    return readBitmap(bitmap)!;
  } finally {
    pdf.FPDFBitmap_Destroy(bitmap);
  }
}

/// Whether page [number] still looks as it did, apart from [areas].
bool looksTheSame(FPDF_DOCUMENT doc, FPDF_DOCUMENT original, int number, List<PdfRect> areas) {
  const scale = 1.5;
  final before = drawPage(original, number, scale), after = drawPage(doc, number, scale);
  if (before.width != after.width || before.height != after.height) return false;
  final origin = withPage(doc, number, PageOrigin.of), black = img.ColorRgb8(0, 0, 0);
  for (final r in areas) {
    final x1 = ((r.left - origin.x) * scale).floor() - 2, x2 = ((r.right - origin.x) * scale).ceil() + 2;
    final y1 = ((origin.y + origin.height - r.top) * scale).floor() - 2;
    final y2 = ((origin.y + origin.height - r.bottom) * scale).ceil() + 2;
    for (final side in [before, after]) {
      img.fillRect(side, x1: x1, y1: y1, x2: x2, y2: y2, color: black);
    }
  }
  final w = before.width, h = before.height;
  final a = before.getBytes(order: img.ChannelOrder.rgb), b = after.getBytes(order: img.ChannelOrder.rgb);
  int light(Uint8List p, int x, int y) {
    final i = (y * w + x) * 3;
    return (p[i] * 3 + p[i + 1] * 6 + p[i + 2]) ~/ 10;
  }

  // Edges may land a hair differently, so a pixel only counts when nothing right beside it matches either.
  bool odd(Uint8List one, Uint8List other, int x, int y) {
    final v = light(one, x, y);
    for (var j = max(0, y - 1); j <= min(h - 1, y + 1); j++) {
      for (var i = max(0, x - 1); i <= min(w - 1, x + 1); i++) {
        if ((light(other, i, j) - v).abs() <= 60) return false;
      }
    }
    return true;
  }

  var wrong = 0;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      if ((light(a, x, y) - light(b, x, y)).abs() <= 60) continue;
      if ((odd(a, b, x, y) || odd(b, a, x, y)) && ++wrong > 6) return false;
    }
  }
  return true;
}
