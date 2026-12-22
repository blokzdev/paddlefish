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

import 'package:collection/collection.dart';
import 'package:image/image.dart' as img;
import 'package:pdfrx_engine/pdfrx_engine.dart' show PdfRect;

import 'cutter.dart';
import 'image_objects.dart';
import 'native.dart';
import 'page_code.dart';
import 'page_look.dart';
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
          _removeMarks(page, areas[number] = _wholeScannedWords(page, [for (final r in rects) origin.toRaw(r)]));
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
          if (!failed.contains(n) && !looksTheSame(doc, original, n, boxes[n]!)) failed.add(n);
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

/// [areas], with every word they touch on a scan added whole. Behind a scan is unseen text, whose letters are only roughly
/// where the picture shows them, so a box around some of them could leave the edge of one in sight.
List<PdfRect> _wholeScannedWords(FPDF_PAGE page, List<PdfRect> areas) => withTextPage(page, (text) {
  final modes = <int, int>{};
  bool isUnseen(Letter l) =>
      l.object != 0 &&
      !l.isBlank &&
      (modes[l.object] ??= pdf.FPDFTextObj_GetTextRenderMode(Pointer.fromAddress(l.object)).value) == 3;
  bool isApart(Letter a, Letter b) => (a.x - b.x).abs() + (a.y - b.y).abs() > b.box.height * 3;
  final words = lettersOf(text).splitBetween((a, b) => !isUnseen(a) || !isUnseen(b) || isApart(a, b));
  final out = [...areas];
  for (final area in areas) {
    PdfRect? last;
    for (final w in words) {
      if (!isUnseen(w.first) || !w.any((l) => l.isUnder([area]))) continue;
      final box = w.map((l) => l.box).reduce((a, b) => a.merge(b)), more = min(box.width, box.height) * 0.12;
      final grown = box.inflate(more, more);
      // Words side by side under one box stay under one box.
      final isNext = last != null && (box.center.y - last.center.y).abs() < more && box.left - last.right < box.height;
      isNext ? out.last = last = last.merge(grown) : out.add(last = grown);
    }
  }
  return out;
});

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

/// Replaces everything on the page with one picture of it, boxes painted in.
void _picture(PlainPdf file, Map<String, Object> page, FPDF_DOCUMENT original, int number, List<PdfRect> areas) {
  final origin = withPage(original, number, PageOrigin.of);
  // Sharp enough to print, without letting a poster eat all the memory.
  final scale = min(200 / 72, 3600 / max(origin.width, origin.height));
  final picture = drawPage(original, number, scale);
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
