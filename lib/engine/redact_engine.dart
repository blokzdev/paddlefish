/// Taking things out of a document for good.
///
/// Each page is cut as exactly as possible: only the covered letters, shapes and image pixels go (see cutter.dart). Then
/// the page is drawn and compared with how it looked before. If anything outside the boxes changed, or something under a box could not be
/// cut, the page becomes a picture with the boxes painted in, which can hide nothing. At the end the finished file is
/// opened again and checked.
library;

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:pdfrx_engine/pdfrx_engine.dart' show PdfRect;

import 'cutter.dart';
import 'image_objects.dart';
import 'native.dart';
import 'plain_pdf.dart';
import 'scrub.dart';

/// What to take out: boxes by page number, in page space, and the words they cover.
class Redaction {
  const Redaction(this.areas, {this.words = const {}});
  final Map<int, List<PdfRect>> areas;
  final Set<String> words;
}

class RedactionReport {
  const RedactionReport({required this.pictured, required this.elsewhere, required this.attachments});

  /// Pages that had to become pictures.
  final List<int> pictured;

  /// Redacted words that also appear where nobody marked them, with the pages they are on.
  final Map<String, List<int>> elsewhere;

  /// Files that were tucked inside the document.
  final int attachments;
}

/// Writes a copy of [from] to [to] without anything [what] covers, and without hidden details. The copy has no password.
RedactionReport redactFile({required String from, String? password, required Redaction what, required String to}) {
  final work = '$to.cut';
  try {
    // First whatever lies on top of the pages, which PDFium handles well. The rest needs the file as plain data.
    final areas = <int, List<PdfRect>>{};
    final attachments = withFile(from, password: password, (doc) {
      what.areas.forEach((number, rects) {
        withPage(doc, number, (page) {
          final origin = PageOrigin.of(page);
          _removeMarks(page, areas[number] = [for (final r in rects) origin.toRaw(r)]);
        });
      });
      saveDocument(doc, work, keepSecurity: false, subsetFonts: false);
      return max(0, pdf.FPDFDoc_GetAttachmentCount(doc));
    });
    final file = PlainPdf.parse(File(work).readAsBytesSync()), pages = file.pageNumbers;
    Map<String, Object> pageOf(int number) => file.dictOf(PdfRef(pages[number - 1]))!;

    // Then the pages themselves. Letters lying on top of others hide those from PDFium, so look again until all is gone.
    // A letter half under a box goes whole, so the painted boxes grow to match.
    final boxes = {
      for (final MapEntry(:key, :value) in areas.entries) key: [...value],
    };
    final failed = <int>{}, replaced = <int>{}, left = areas.keys.toSet();
    for (var pass = 0; left.isNotEmpty; pass++) {
      if (pass > 6) {
        failed.addAll(left);
        break;
      }
      withFile(work, (doc) {
        for (final n in left.toList()) {
          final cut = withPage(
            doc,
            n,
            (page) => cutPage(file, pageOf(n), page, areas[n]!, boxes[n]!, first: pass == 0, replaced: replaced),
          );
          if (cut == null) failed.add(n);
          if (cut == null || cut == 0) left.remove(n);
        }
      });
      File(work).writeAsBytesSync(file.write(), flush: true);
    }

    withFile(from, password: password, (original) {
      withFile(work, (doc) {
        for (final n in areas.keys) {
          if (!failed.contains(n) && !_looksTheSame(doc, original, n, boxes[n]!)) failed.add(n);
        }
      });
      for (final n in areas.keys) {
        if (failed.contains(n)) {
          final used = file.dictOf(file.dictOf(file.inherited(pageOf(n), '/Resources'))?['/XObject']);
          replaced.addAll(used?.values.whereType<PdfRef>().map((r) => r.number) ?? const []);
          _picture(file, pageOf(n), original, n, boxes[n]!);
        }
        coverPage(file, pageOf(n), boxes[n]!);
      }
    });
    dropReplaced(file, replaced);
    scrub(file, pages: areas.keys.toSet(), words: what.words);
    File(to).writeAsBytesSync(file.write(), flush: true);
    return RedactionReport(pictured: failed.toList()..sort(), elsewhere: _prove(to, what), attachments: attachments);
  } catch (_) {
    if (File(to).existsSync()) File(to).deleteSync();
    rethrow;
  } finally {
    if (File(work).existsSync()) File(work).deleteSync();
  }
}

/// Marks, links and form fields that touch a box go completely, with whatever they say.
void _removeMarks(FPDF_PAGE page, List<PdfRect> areas) => using((a) {
  final r = a<FS_RECTF>();
  for (var i = pdf.FPDFPage_GetAnnotCount(page) - 1; i >= 0; i--) {
    final annot = pdf.FPDFPage_GetAnnot(page, i);
    if (annot == nullptr) continue;
    var gone = false;
    try {
      if (pdf.FPDFAnnot_GetRect(annot, r) != 0) {
        final box = PdfRect(
          min(r.ref.left, r.ref.right),
          max(r.ref.top, r.ref.bottom),
          max(r.ref.left, r.ref.right),
          min(r.ref.top, r.ref.bottom),
        );
        gone = areas.any((area) => touch(area, box));
      }
      if (gone && pdf.FPDFAnnot_GetSubtype(annot) == FPDF_ANNOT_WIDGET) {
        // The form keeps its own list of fields, which would keep the answer and the drawing of it.
        for (final mode in const [
          FPDF_ANNOT_APPEARANCEMODE_NORMAL,
          FPDF_ANNOT_APPEARANCEMODE_ROLLOVER,
          FPDF_ANNOT_APPEARANCEMODE_DOWN,
        ]) {
          pdf.FPDFAnnot_SetAP(annot, mode, nullptr);
        }
        for (final key in const ['V', 'DV', 'RV']) {
          if (pdf.FPDFAnnot_HasKey(annot, a.bytes(key)) != 0) {
            pdf.FPDFAnnot_SetStringValue(annot, a.bytes(key), a.wide(''));
          }
        }
      }
    } finally {
      pdf.FPDFPage_CloseAnnot(annot);
    }
    if (gone && pdf.FPDFPage_RemoveAnnot(page, i) == 0) {
      throw const EngineException('A mark under a box could not be removed, so nothing was changed.');
    }
  }
});

// Checking and falling back -------------------------------------------------------------------------------------------

/// Reads the finished file back. Throws if anything is left under a box.
Map<String, List<int>> _prove(String path, Redaction what) => withFile(path, (doc) {
  final elsewhere = <String, List<int>>{};
  final words = {for (final w in what.words) w: _squash(w)}..removeWhere((_, squashed) => squashed.length < 3);
  for (var number = 1; number <= pdf.FPDF_GetPageCount(doc); number++) {
    withPage(doc, number, (page) {
      final origin = PageOrigin.of(page);
      final areas = [for (final r in what.areas[number] ?? const <PdfRect>[]) origin.toRaw(r)];
      withTextPage(page, (text) {
        final letters = lettersOf(text);
        if (letters.any((l) => l.isUnder(areas))) {
          throw EngineException('Something on page $number could not be removed, so nothing was changed.');
        }
        final all = _squash(String.fromCharCodes([for (final l in letters) l.code]));
        words.forEach((word, squashed) {
          if (all.contains(squashed)) (elsewhere[word] ??= []).add(number);
        });
      });
    });
  }
  return elsewhere;
});

String _squash(String s) => s.toLowerCase().replaceAll(RegExp(r'\s+'), '');

/// Draws a page without its marks or its rotation. [scale] is pixels per point.
img.Image _draw(FPDF_DOCUMENT doc, int number, double scale) => withPage(doc, number, (page) {
  final box = PageOrigin.of(page), turns = pdf.FPDFPage_GetRotation(page);
  final w = max(1, (box.width * scale).round()), h = max(1, (box.height * scale).round());
  final bitmap = pdf.FPDFBitmap_Create(w, h, 0);
  if (bitmap == nullptr) throw const EngineException('There is not enough memory to draw this page.');
  try {
    pdf.FPDFBitmap_FillRect(bitmap, 0, 0, w, h, 0xFFFFFFFF);
    // Turn the page back while drawing, so pictures of it are always in raw page directions.
    pdf.FPDF_RenderPageBitmap(bitmap, page, 0, 0, w, h, (4 - turns) & 3, 0);
    return readBitmap(bitmap)!;
  } finally {
    pdf.FPDFBitmap_Destroy(bitmap);
  }
});

/// Whether page [number] still looks as it did, apart from [areas].
bool _looksTheSame(FPDF_DOCUMENT doc, FPDF_DOCUMENT original, int number, List<PdfRect> areas) {
  const scale = 1.5;
  final before = _draw(original, number, scale), after = _draw(doc, number, scale);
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

/// Replaces everything on the page with one picture of it, boxes painted in.
void _picture(PlainPdf file, Map<String, Object> page, FPDF_DOCUMENT original, int number, List<PdfRect> areas) {
  final origin = withPage(original, number, PageOrigin.of);
  // Sharp enough to print, without letting a poster eat all the memory.
  final scale = min(200 / 72, 3600 / max(origin.width, origin.height));
  final picture = _draw(original, number, scale);
  blacken(picture, Matrix(origin.width, 0, 0, origin.height, origin.x, origin.y), areas);
  final name = file.add(PdfData(jpegDict(picture.width, picture.height), img.encodeJpg(picture, quality: 88)));
  page
    ..['/Resources'] = {
      '/XObject': <String, Object>{'/Page': name},
    }
    ..['/Contents'] = file.add(
      PdfData.pack(ascii.encode('q ${origin.width} 0 0 ${origin.height} ${origin.x} ${origin.y} cm /Page Do Q')),
    );
}
