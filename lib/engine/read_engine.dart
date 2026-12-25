/// Making scans searchable: drawing pages for a text reader, and putting what it saw behind the picture as unseen text.
library;

import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:collection/collection.dart';
import 'package:image/image.dart' as img;
import 'package:pdfrx_engine/pdfrx_engine.dart' show PdfRect;

import 'fonts.dart' show Turn;
import 'native.dart';
import 'page_code.dart';
import 'page_look.dart';
import 'page_parts.dart' show picturesOn;
import 'plain_pdf.dart';
import 'unseen_text.dart';

/// A page as a gray picture, one byte a pixel, turned as the reader sees it and then [turns] quarters more.
class ScanPicture {
  const ScanPicture(this.page, this.pixels, this.width, this.height, this.turns);
  final int page, width, height, turns;
  final Uint8List pixels;
}

/// One word in a picture. [corners] are x and y in pixels, clockwise from where the word's top starts.
class SeenWord {
  const SeenWord(this.text, this.line, this.corners, [this.letters = const []]);
  final String text;

  /// Words with the same number stand on one line.
  final int line;
  final List<double> corners;

  /// Where the middle of each letter is, if the reader says so.
  final List<(double, double)> letters;
}

/// What was read in a [ScanPicture].
class PageReading {
  PageReading(ScanPicture picture, this.words)
    : page = picture.page,
      width = picture.width,
      height = picture.height,
      turns = picture.turns;
  final int page, width, height, turns;
  final List<SeenWord> words;
}

/// Whether [page] shows words that aren't there as text: a picture of a page, or letters drawn as shapes. Once read, by us
/// or by a scanner, it isn't one any more, however little it says.
bool looksScanned(FPDF_PAGE page) {
  final objects = objectsOn(page);
  if (objects.isEmpty) return false;
  final letters = withTextPage(page, lettersOf).where((l) => !l.isBlank && l.object != 0).toList();
  if (letters.isEmpty) return true;
  // A scan may have a page number or a stamp added as real text.
  if (letters.length > 100 || letters.map((l) => l.object).toSet().any(_isUnseen)) return false;
  final origin = PageOrigin.of(page), all = origin.width * origin.height;
  final whole = PdfRect(origin.x, origin.y + origin.height, origin.x + origin.width, origin.y);
  return using((a) {
    final l = a<Float>(), b = a<Float>(), r = a<Float>(), t = a<Float>();
    return objects.any((o) {
      if (!const {FPDF_PAGEOBJ_IMAGE, FPDF_PAGEOBJ_FORM}.contains(pdf.FPDFPageObj_GetType(o))) return false;
      if (pdf.FPDFPageObj_GetBounds(o, l, b, r, t) == 0) return false;
      final box = PdfRect(l.value, t.value, r.value, b.value);
      if (!touch(box, whole)) return false;
      final w = min(box.right, whole.right) - max(box.left, whole.left);
      return w * (min(box.top, whole.top) - max(box.bottom, whole.bottom)) > all * 0.4;
    });
  });
}

/// Whether the text object at address [object] is there to be found but not to be seen.
bool _isUnseen(int object) => pdf.FPDFTextObj_GetTextRenderMode(Pointer.fromAddress(object)).value == 3;

/// Whether the unseen text on [page] lies beside the words its picture shows. Some scanners only say roughly where a word
/// is, and in the widths of another font, so that a line runs on over bare paper.
bool hasSlipped(FPDF_PAGE page) {
  if (picturesOn(objectsOn(page)).nonNulls.isEmpty) return false;
  final known = <int, bool>{};
  bool isUnseen(Letter l) => !l.isBlank && l.object != 0 && (known[l.object] ??= _isUnseen(l.object));
  final words = [
    for (final w in withTextPage(
      page,
      lettersOf,
    ).splitBetween((a, b) => !isUnseen(a) || !isUnseen(b) || (a.x - b.x).abs() + (a.y - b.y).abs() > b.box.height * 3))
      if (isUnseen(w.first)) w.map((l) => l.box).reduce((a, b) => a.merge(b)),
  ];
  if (words.length < 10) return false;

  final look = drawSeen(page, 1), origin = PageOrigin.of(page), w = look.width, h = look.height;
  final colors = look.getBytes(order: img.ChannelOrder.rgb), light = Uint8List(w * h);
  for (var i = 0; i < light.length; i++) {
    light[i] = (colors[i * 3] * 3 + colors[i * 3 + 1] * 6 + colors[i * 3 + 2]) ~/ 10;
  }
  final paper = (light.toList()..sort())[light.length ~/ 2];
  bool isBare(PdfRect box) {
    final top = origin.y + origin.height;
    for (var y = max(0, (top - box.top).floor()); y < min(h, (top - box.bottom).ceil()); y++) {
      for (var x = max(0, (box.left - origin.x).floor()); x < min(w, (box.right - origin.x).ceil()); x++) {
        if ((light[y * w + x] - paper).abs() > 40) return false;
      }
    }
    return true;
  }

  // Good ones have up to 3 in 100 words on bare paper, such as specks taken for a dot. Those that slipped have 20.
  return words.where(isBare).length > words.length * 0.1;
}

/// Draws page [number] at 300 dots per inch, or as sharp as a reader needs.
ScanPicture drawForReading(FPDF_DOCUMENT doc, int number, {int turns = 0}) => withPage(doc, number, (page) {
  final all = pdf.FPDFPage_GetRotation(page) + turns, origin = PageOrigin.of(page);
  final upright = Turn(PdfRect(0, origin.height, origin.width, 0), all);
  final scale = min(300 / 72, 3600 / max(origin.width, origin.height));
  // Android's reader wants even sizes, and Windows' at least 40 pixels.
  final w = max(25, (upright.width * scale / 2).round()) * 2, h = max(25, (upright.height * scale / 2).round()) * 2;
  final bitmap = pdf.FPDFBitmap_Create(w, h, 0);
  if (bitmap == nullptr) throw const EngineException('There is not enough memory to read this page.');
  try {
    pdf.FPDFBitmap_FillRect(bitmap, 0, 0, w, h, 0xFFFFFFFF);
    pdf.FPDF_RenderPageBitmap(bitmap, page, 0, 0, w, h, turns & 3, 0);
    final stride = pdf.FPDFBitmap_GetStride(bitmap), gray = Uint8List(w * h);
    final colors = pdf.FPDFBitmap_GetBuffer(bitmap).cast<Uint8>().asTypedList(stride * h);
    for (var y = 0, to = 0; y < h; y++) {
      for (var x = 0, i = y * stride; x < w; x++, i += 4) {
        gray[to++] = (colors[i] * 29 + colors[i + 1] * 150 + colors[i + 2] * 77) >> 8;
      }
    }
    return ScanPicture(number, gray, w, h, all & 3);
  } finally {
    pdf.FPDFBitmap_Destroy(bitmap);
  }
});

/// What was put behind pages.
typedef Added = ({int words, int pages});

/// Writes a copy of [from] to [to] with the words of [readings] behind what the pages show. Pages that had
/// to be turned to be read stay turned, if this [turnsPages]. A page built in a way that can't be added to stays as it
/// is. The copy has no password.
Added addReadings({
  required String from,
  String? password,
  required List<PageReading> readings,
  bool turnsPages = true,
  required String to,
}) => withFile(from, password: password, (before) {
  saveDocument(before, to, keepSecurity: false, subsetFonts: false);
  final file = PlainPdf.parse(File(to).readAsBytesSync());
  final numbers = file.pageNumbers, unseen = UnseenText(file);
  final odd = <PageReading>{};
  var words = 0, pages = 0;
  for (final reading in readings) {
    try {
      withPage(before, reading.page, (seen) {
        final page = file.dictOf(PdfRef(numbers[reading.page - 1]))!, code = PageCode.of(file, page);
        final fresh = _write(reading, seen, code, unseen);
        if (fresh == 0) return;
        final contents = code.finish();
        if (turnsPages) page['/Rotate'] = PdfAtom('${reading.turns * 90}');
        page
          ..['/Resources'] = code.resources
          ..['/Contents'] = file.add(PdfData.pack(contents));
        words += fresh;
        pages++;
      });
    } on EngineException {
      odd.add(reading);
    }
  }
  unseen.finish();
  file.dropUnused();
  file.save(to);
  final changed = withFile(
    to,
    (after) => {
      for (final r in readings)
        if (!looksTheSame(after, before, r.page, const [])) r,
    },
  );
  odd.addAll(changed);
  if (odd.isNotEmpty && odd.length == readings.length) {
    throw EngineException("Page ${odd.first.page} is built in a way Paddlefish can't add to. Nothing was changed.");
  }
  if (changed.isEmpty) return (words: words, pages: pages);
  final others = [
    for (final r in readings)
      if (!odd.contains(r)) r,
  ];
  return addReadings(from: from, password: password, readings: others, turnsPages: turnsPages, to: to);
});

/// Writes the words over their pictures. Returns how many went in.
int _write(PageReading reading, FPDF_PAGE seen, PageCode code, UnseenText unseen) {
  final origin = PageOrigin.of(seen);
  final place = Turn(PdfRect(origin.x, origin.y + origin.height, origin.x + origin.width, origin.y), reading.turns);
  PagePoint point(SeenWord w, int corner) => place.map(
    w.corners[corner * 2] * place.width / reading.width,
    (reading.height - w.corners[corner * 2 + 1]) * place.height / reading.height,
  );
  // Real text on the page stays the only copy of what it says.
  final there = [
    for (final l in withTextPage(seen, lettersOf))
      if (!l.isBlank) ((l.box.left + l.box.right) / 2, (l.box.top + l.box.bottom) / 2),
  ];
  bool isThere(SeenWord w) {
    final box = around([for (var c = 0; c < 4; c++) point(w, c)]);
    return there.any((p) => p.$1 > box.left && p.$1 < box.right && p.$2 > box.bottom && p.$2 < box.top);
  }

  final fresh = reading.words.where((w) => w.text.trim().isNotEmpty && !isThere(w));
  final lines = <UnseenLine>[];
  for (final words in fresh.splitBetween((a, b) => a.line != b.line)) {
    // Readers box each word by itself, so "on" comes out lower than "off". One line has one height and one direction.
    var x = 0.0, y = 0.0;
    for (final w in words) {
      final start = point(w, 3), end = point(w, 2);
      x += end.$1 - start.$1;
      y += end.$2 - start.$2;
    }
    final length = sqrt(x * x + y * y);
    if (length < 0.5) continue;
    (x, y) = (x / length, y / length);
    final spans = [
      for (final w in words)
        around([
          for (var c = 0; c < 4; c++)
            (point(w, c).$1 * x + point(w, c).$2 * y, point(w, c).$2 * x - point(w, c).$1 * y),
        ]),
    ];
    lines.add((
      words: [for (final (i, w) in words.indexed) (text: w.text.trim(), start: spans[i].left, end: spans[i].right)],
      ux: x,
      uy: y,
      low: spans.map((s) => s.bottom).min,
      high: spans.map((s) => s.top).max,
    ));
  }
  if (lines.isNotEmpty) code.append('q ${unseen.write(code, lines)} Q');
  return lines.map((l) => l.words.length).sum;
}
