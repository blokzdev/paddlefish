import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

/// Night pages: near black instead of black, so letters don't glare, and light grays stay apart.
///
/// PDFium recolors text and drawings and leaves pictures as they are.
final nightText = PdfDarkModeSettings(toneCurve: PdfDarkModeToneCurve((l) => 0.07 + 0.86 * pow(1 - l, 0.6)));

/// The same for pages that are pictures of paper: light turns dark and the other way around, and colors keep their hue.
final nightScan = ColorFilter.matrix([
  for (var row = 0; row < 3; row++) ...[
    for (var column = 0; column < 3; column++) 0.86 * ((row == column ? 1 : 0) - 2 * _light[column]),
    0,
    255 * 0.93,
  ],
  ...const [0, 0, 0, 1, 0],
]);

const _light = [0.299, 0.587, 0.114];

/// What [nightScan] makes of one color, given and returned as 0xRRGGBB.
int nightOf(int r, int g, int b) {
  final shift = 255 * 0.93 - 0.86 * 2 * (_light[0] * r + _light[1] * g + _light[2] * b);
  int turn(int v) => (0.86 * v + shift).round().clamp(0, 255);
  return turn(r) << 16 | turn(g) << 8 | turn(b);
}

/// Whether the paper in [document] is part of a picture, as in a scan. Those pages stay bright when only text is
/// recolored. Photos don't count: paper is light and even.
Future<bool> isPaperPictured(PdfDocument document) async {
  final pages = document.pages, step = max(1, pages.length ~/ 5);
  var seen = 0, bright = 0;
  for (var i = 0; i < pages.length && seen < 5; i += step) {
    final image = await pages[i].render(
      fullWidth: 60,
      fullHeight: 60 * pages[i].height / pages[i].width,
      annotationRenderingMode: PdfAnnotationRenderingMode.none,
      flags: PdfPageRenderFlags.darkMode,
    );
    if (image == null) continue;
    seen++;
    if (_looksLikePaper(image)) bright++;
    image.dispose();
  }
  return bright * 2 > seen;
}

bool _looksLikePaper(PdfImage image) {
  final p = image.pixels;
  final light = [
    for (var i = 0; i + 3 < p.length; i += 4) p[i] * _light[2] + p[i + 1] * _light[1] + p[i + 2] * _light[0],
  ]..sort();
  if (light.isEmpty) return false;
  final paper = light[light.length ~/ 2];
  return paper > 150 && light.where((l) => (l - paper).abs() < 20).length > light.length * 0.55;
}
