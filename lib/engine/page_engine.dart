/// Works on whole pages: their order, their edges, and how much room their pictures take.
library;

import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as img;
import 'package:pdfrx_engine/pdfrx_engine.dart' show PdfRect;

import 'chapters.dart';
import 'form_engine.dart' show fieldBoxes, flattenPages;
import 'image_objects.dart';
import 'native.dart';
import 'page_look.dart';
import 'plain_pdf.dart';
import 'tidy.dart';

/// One place in a new running order.
class PageSlot {
  /// Page [page] of [file], or of the open document when that is null. [turns] are extra clockwise quarter turns.
  const PageSlot(int this.page, {this.file, this.turns = 0}) : width = 0, height = 0;

  /// An empty page, in points.
  const PageSlot.blank(this.width, this.height) : page = null, file = null, turns = 0;

  final int? page;
  final String? file;
  final int turns;
  final double width, height;

  PageSlot turned(int by) => page == null
      ? (by.isOdd ? PageSlot.blank(height, width) : this)
      : PageSlot(page!, file: file, turns: (turns + by) & 3);
}

const _a4 = (595.28, 841.89);

void _import(FPDF_DOCUMENT into, FPDF_DOCUMENT from, List<int> pages, int at) => using((a) {
  final indices = a<Int>(pages.length);
  for (final (i, p) in pages.indexed) {
    indices[i] = p - 1;
  }
  if (pdf.FPDF_ImportPagesByIndex(into, from, indices, pages.length, at) == 0) {
    throw const EngineException('Those pages could not be copied.');
  }
});

/// Writes a document to [to] with the pages of [plan], built on the one at [from]. Pages of [from] that are left out are
/// gone for good. This also joins files (borrow every page) and extracts pages (plan only those).
///
/// It works from file to file because PDFium's copied pages lean on the document they came from until they are saved.
void arrangePages({required String from, String? password, required List<PageSlot> plan, required String to}) {
  if (plan.isEmpty) throw const EngineException('A document needs at least one page.');
  withFile(from, password: password, (doc) {
    final count = pdf.FPDF_GetPageCount(doc);
    // Pages stay the same objects wherever possible, so links and the outline keep pointing at them. Only repeats and
    // pages from elsewhere are copied in, after the last page, then everything is put in order.
    final order = List<int>.filled(plan.length, -1), used = <int>{};
    final copies = <String, List<int>>{};
    var end = count;
    final chapters = readChapters(doc);
    for (final (i, slot) in plan.indexed) {
      if (slot.page == null) {
        final page = pdf.FPDFPage_New(doc, end, slot.width, slot.height);
        if (page == nullptr) throw const EngineException('An empty page could not be added.');
        pdf.FPDF_ClosePage(page);
        order[i] = end++;
      } else if (slot.file == null && used.add(slot.page! - 1)) {
        order[i] = slot.page! - 1;
      } else {
        copies.putIfAbsent(slot.file ?? from, () => []).add(i);
      }
    }

    void finish() {
      final gone = [
        for (var i = 0; i < count; i++)
          if (!used.contains(i)) i,
      ];
      for (final i in gone.reversed) {
        pdf.FPDFPage_Delete(doc, i);
      }
      using((a) {
        final indices = a<Int>(order.length);
        for (final (i, at) in order.indexed) {
          indices[i] = at - gone.where((g) => g < at).length;
        }
        if (pdf.FPDF_MovePages(doc, indices, order.length, 0) == 0) {
          throw const EngineException('The pages could not be put in that order.');
        }
      });
      for (final (i, slot) in plan.indexed) {
        if (slot.turns == 0) continue;
        withPage(doc, i + 1, (page) {
          pdf.FPDFPage_SetRotation(page, (pdf.FPDFPage_GetRotation(page) + slot.turns) & 3);
        });
      }
      final hasMoved = plan.length != count || order.indexed.any((o) => o.$1 != o.$2);
      final isNamed = hasMoved && pdf.FPDF_GetPageLabel(doc, 0, nullptr, 0) != 0;
      saveDocument(doc, to, subsetFonts: false);
      if (gone.isEmpty && !isNamed) return;
      // The document speaks of its pages in more places than PDFium looks after.
      final file = PlainPdf.parse(File(to).readAsBytesSync());
      if (hasMoved) file.root.remove('/PageLabels');
      if (gone.isNotEmpty) {
        final now = <int, int>{};
        for (final (i, slot) in plan.indexed) {
          if (slot.file == null && slot.page != null) now.putIfAbsent(slot.page!, () => i + 1);
        }
        mendChapters(file, chapters, count, now);
        tidyFields(file, keepsHidden: true);
        tidyTags(file);
      }
      file.dropUnused();
      File(to).writeAsBytesSync(file.write(), flush: true);
    }

    // Each source stays open until everything is saved.
    void borrow(List<MapEntry<String, List<int>>> left) {
      if (left.isEmpty) return finish();
      final MapEntry(key: file, value: places) = left.first;
      withFile(file, password: file == from ? password : null, (source) {
        final pages = [for (final i in places) plan[i].page!];
        // A copied form field would belong to no form, so its answer becomes part of the page instead.
        flattenPages(source, {
          for (final n in pages)
            if (withPage(source, n, (page) => _widgets(page).isNotEmpty)) n,
        });
        _import(doc, source, pages, end);
        for (final i in places) {
          order[i] = end++;
        }
        borrow(left.sublist(1));
      });
    }

    borrow(copies.entries.toList());
  });
}

Iterable<FPDF_ANNOTATION> _widgets(FPDF_PAGE page) sync* {
  for (var i = 0; i < pdf.FPDFPage_GetAnnotCount(page); i++) {
    final annot = pdf.FPDFPage_GetAnnot(page, i);
    if (annot == nullptr) continue;
    try {
      if (pdf.FPDFAnnot_GetSubtype(annot) == FPDF_ANNOT_WIDGET) yield annot;
    } finally {
      pdf.FPDFPage_CloseAnnot(annot);
    }
  }
}

/// Writes a document with one picture to a page. Pages are A4 on their long side, and otherwise the picture's shape.
void picturesToPdf(List<({Uint8List bytes, int width, int height})> pictures, String path) => withNewDocument((out) {
  for (final (i, picture) in pictures.indexed) {
    final scale = min(_a4.$2 / max(picture.width, picture.height), _a4.$1 / min(picture.width, picture.height));
    final w = picture.width * scale, h = picture.height * scale;
    final page = pdf.FPDFPage_New(out, i, w, h);
    try {
      final object = newImageObject(out, page, picture.bytes);
      pdf.FPDFImageObj_SetMatrix(object, w, 0, 0, h, 0, 0);
      pdf.FPDFPage_InsertObject(page, object);
      _generate(page);
    } finally {
      pdf.FPDF_ClosePage(page);
    }
  }
  saveDocument(out, path);
});

void _generate(FPDF_PAGE page) {
  if (pdf.FPDFPage_GenerateContent(page) == 0) throw const EngineException('This page could not be changed.');
}

/// A page as the reader sees it, turned upright, and the way back to raw PDF coordinates and from them.
class ShownPage {
  ShownPage(FPDF_PAGE page) : box = PageOrigin.of(page), turns = pdf.FPDFPage_GetRotation(page) & 3;
  final PageOrigin box;
  final int turns;

  double get width => turns.isOdd ? box.height : box.width;
  double get height => turns.isOdd ? box.width : box.height;

  /// ([x], [y]) in points from the bottom left of the shown page.
  (double, double) raw(double x, double y) => switch (turns) {
    1 => (box.x + box.width - y, box.y + x),
    2 => (box.x + box.width - x, box.y + box.height - y),
    3 => (box.x + y, box.y + box.height - x),
    _ => (box.x + x, box.y + y),
  };

  /// Where the raw point ([x], [y]) shows, in points from the bottom left.
  (double, double) shown(double x, double y) => switch (turns) {
    1 => (y - box.y, box.x + box.width - x),
    2 => (box.x + box.width - x, box.y + box.height - y),
    3 => (box.y + box.height - y, x - box.x),
    _ => (x - box.x, y - box.y),
  };
}

/// Part of a page in fractions of the whole page as shown, uncropped, measured from its top left.
typedef PagePart = ({double left, double top, double right, double bottom});

/// How much of [whole] the raw box [b] takes up.
PagePart _partOf(ShownPage whole, PdfRect b) {
  final (ax, ay) = whole.shown(b.left, b.bottom);
  final (bx, by) = whole.shown(b.right, b.top);
  return (
    left: (min(ax, bx) / whole.width).clamp(0.0, 1.0),
    top: (1 - max(ay, by) / whole.height).clamp(0.0, 1.0),
    right: (max(ax, bx) / whole.width).clamp(0.0, 1.0),
    bottom: (1 - min(ay, by) / whole.height).clamp(0.0, 1.0),
  );
}

/// Shows all of page [number], whatever was cropped off it, and gives it back that way.
ShownPage _uncrop(FPDF_DOCUMENT doc, int number) {
  // PDFium keeps this within the paper, which it knows better than we do: pages can inherit their size.
  withPage(doc, number, (page) => pdf.FPDFPage_SetCropBox(page, -1e6, -1e6, 1e6, 1e6));
  return withPage(doc, number, ShownPage.new);
}

/// Shows only [part] of each page, which counts from the whole page however it was cropped before.
void cropPages(FPDF_DOCUMENT doc, List<int> pages, PagePart part) {
  final (:left, :top, :right, :bottom) = part;
  for (final n in pages) {
    final s = _uncrop(doc, n);
    final (ax, ay) = s.raw(left * s.width, (1 - bottom) * s.height);
    final (bx, by) = s.raw(right * s.width, (1 - top) * s.height);
    withPage(doc, n, (page) => pdf.FPDFPage_SetCropBox(page, min(ax, bx), min(ay, by), max(ax, bx), max(ay, by)));
  }
}

/// The part of the paper that has something on it on any of [pages], also where it was cropped off. Fields count even
/// when they are empty, as people may still want to fill them in. Null if there is nothing.
PagePart? printedPart({required String from, String? password, required List<int> pages}) =>
    withFile(from, password: password, (doc) {
      PagePart? all;
      void add(PagePart part) => all = (
        left: min(part.left, all?.left ?? 1),
        top: min(part.top, all?.top ?? 1),
        right: max(part.right, all?.right ?? 0),
        bottom: max(part.bottom, all?.bottom ?? 0),
      );
      for (final n in pages) {
        final whole = _uncrop(doc, n), scale = 500 / max(whole.width, whole.height);
        for (final field in withPage(doc, n, fieldBoxes)) {
          final part = _partOf(whole, field);
          // Unless it lies beside the paper.
          if (part.left < part.right && part.top < part.bottom) add(part);
        }
        final look = drawPage(doc, n, scale, marks: true), light = look.getBytes(order: img.ChannelOrder.rgb);
        var left = look.width, top = look.height, right = -1, bottom = -1;
        for (var y = 0, i = 0; y < look.height; y++) {
          for (var x = 0; x < look.width; x++, i += 3) {
            if (light[i] > 240 && light[i + 1] > 240 && light[i + 2] > 240) continue;
            left = min(left, x);
            right = max(right, x);
            top = min(top, y);
            bottom = max(bottom, y);
          }
        }
        if (right < 0) continue;
        final box = whole.box, across = box.width / look.width, down = box.height / look.height;
        add(
          _partOf(
            whole,
            PdfRect(
              box.x + left * across,
              box.y + box.height - top * down,
              box.x + (right + 1) * across,
              box.y + box.height - (bottom + 1) * down,
            ),
          ),
        );
      }
      return all;
    });

/// Writes a document to [to] with just page [number] of [from], uncropped. Returns the part that shows now.
PagePart wholePage({required String from, String? password, required int number, required String to}) {
  arrangePages(from: from, password: password, plan: [PageSlot(number)], to: to);
  final work = '$to.whole';
  final part = withFile(to, password: password, (doc) {
    final now = withPage(doc, 1, ShownPage.new).box, whole = _uncrop(doc, 1);
    saveDocument(doc, work, keepSecurity: false, subsetFonts: false);
    return _partOf(whole, PdfRect(now.x, now.y + now.height, now.x + now.width, now.y));
  });
  File(work).renameSync(to);
  return part;
}

/// Writes a copy of [from] to [to] with its photos stored more tightly. Leaves alone anything that would lose its
/// transparency, and line art. Returns how many changed.
///
/// PDFium could swap the photos too, but then writes the whole page anew and loses gradients and letter spacing on the
/// way. So it only reads them here, and they are swapped in the finished file.
int shrinkFile(String from, String to, {required int dpi, required int quality}) {
  final smaller = withFile(from, (doc) {
    final smaller = _smallerPhotos(doc, dpi: dpi, quality: quality);
    saveDocument(doc, to, keepSecurity: false, subsetFonts: false);
    return smaller;
  });
  if (smaller.isEmpty) return 0;
  final file = PlainPdf.parse(File(to).readAsBytesSync());
  var changed = 0;
  for (final data in file.objects.values) {
    if (data is! PdfData || '${data.dict['/Subtype']}' != '/Image') continue;
    if (const ['/SMask', '/Mask', '/ImageMask'].any((k) => file.resolve(data.dict[k]) != null)) continue;
    final photo = smaller[md5.convert(data.bytes).toString()];
    if (photo == null) continue;
    data
      ..dict.addAll(jpegDict(photo.width, photo.height))
      ..dict.remove('/DecodeParms')
      ..dict.remove('/Decode')
      ..bytes = photo.jpeg;
    changed++;
  }
  File(to).writeAsBytesSync(file.write(), flush: true);
  return changed;
}

/// Tighter versions of the photos on every page, by the fingerprint of how they are stored now.
Map<String, ({Uint8List jpeg, int width, int height})> _smallerPhotos(
  FPDF_DOCUMENT doc, {
  required int dpi,
  required int quality,
}) => using((a) {
  final about = a<FPDF_IMAGEOBJ_METADATA>();
  void eachPhoto(void Function(FPDF_PAGEOBJECT object, String print, double sharpness, int size) body) {
    for (var n = 1; n <= pdf.FPDF_GetPageCount(doc); n++) {
      withPage(doc, n, (page) {
        for (var i = 0; i < pdf.FPDFPage_CountObjects(page); i++) {
          final object = pdf.FPDFPage_GetObject(page, i);
          if (pdf.FPDFPageObj_GetType(object) != FPDF_PAGEOBJ_IMAGE) continue;
          if (pdf.FPDFPageObj_HasTransparency(object) != 0) continue;
          if (pdf.FPDFImageObj_GetImageMetadata(object, page, about) == 0 || about.ref.bits_per_pixel < 8) continue;
          final size = pdf.FPDFImageObj_GetImageDataRaw(object, nullptr, 0);
          if (size <= 30000) continue;
          final print = using((a) {
            final data = a<Uint8>(size);
            pdf.FPDFImageObj_GetImageDataRaw(object, data.cast(), size);
            return md5.convert(data.asTypedList(size)).toString();
          });
          body(object, print, max(about.ref.horizontal_dpi, about.ref.vertical_dpi), size);
        }
      });
    }
  }

  // A photo used in several places must stay sharp enough for the largest.
  final sharpness = <String, double>{};
  eachPhoto((_, print, sharp, _) => sharpness[print] = min(sharp, sharpness[print] ?? sharp));
  final smaller = <String, ({Uint8List jpeg, int width, int height})>{}, seen = <String>{};
  eachPhoto((object, print, _, size) {
    if (!seen.add(print)) return;
    final photo = pixelsOf(object);
    if (photo == null) return;
    final sharpest = sharpness[print]!;
    final small = sharpest > dpi * 1.15
        ? img.copyResize(
            photo,
            width: max(1, (photo.width * dpi / sharpest).round()),
            interpolation: img.Interpolation.average,
          )
        : photo;
    final jpeg = img.encodeJpg(small, quality: quality, chroma: img.JpegChroma.yuv420);
    if (jpeg.length <= size * 0.9) smaller[print] = (jpeg: jpeg, width: small.width, height: small.height);
  });
  return smaller;
});
