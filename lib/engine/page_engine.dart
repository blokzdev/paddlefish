/// Works on whole pages: their order, their edges, what is printed across them, and how much room their pictures take.
library;

import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as img;

import 'fonts.dart';
import 'image_objects.dart';
import 'native.dart';
import 'plain_pdf.dart';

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
        withPage(doc, i + 1, _emptyFields);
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
      saveDocument(doc, to, subsetFonts: false);
    }

    // Each source stays open until everything is saved.
    void borrow(List<MapEntry<String, List<int>>> left) {
      if (left.isEmpty) return finish();
      final MapEntry(key: file, value: places) = left.first;
      withFile(file, password: file == from ? password : null, (source) {
        final pages = [for (final i in places) plan[i].page!];
        // A copied form field would belong to no form, so its answer becomes part of the page instead.
        pages.toSet().forEach((n) => withPage(source, n, _settleFields));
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

void _settleFields(FPDF_PAGE page) {
  if (_widgets(page).isEmpty) return;
  settleAppearances(page);
  if (pdf.FPDFPage_Flatten(page, 0) == 0) throw const EngineException('Those pages could not be copied.');
}

/// Clears what was typed on a page about to be deleted. The form keeps its own list of fields, which would keep it.
void _emptyFields(FPDF_PAGE page) => using((a) {
  for (final annot in _widgets(page)) {
    pdf
      ..FPDFAnnot_SetStringValue(annot, a.bytes('V').cast(), a.wide(''))
      ..FPDFAnnot_SetAP(annot, FPDF_ANNOT_APPEARANCEMODE_NORMAL, nullptr);
  }
});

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

/// A page as the reader sees it, turned upright, and the way back to raw PDF coordinates.
class _Shown {
  _Shown(FPDF_PAGE page) : box = PageOrigin.of(page), turns = pdf.FPDFPage_GetRotation(page) & 3;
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
}

/// Trims pages. The edges are fractions of the page as shown, measured from its top left.
void cropPages(
  FPDF_DOCUMENT doc,
  List<int> pages, {
  required double left,
  required double top,
  required double right,
  required double bottom,
}) {
  for (final n in pages) {
    withPage(doc, n, (page) {
      final s = _Shown(page);
      final (ax, ay) = s.raw(left * s.width, (1 - bottom) * s.height);
      final (bx, by) = s.raw(right * s.width, (1 - top) * s.height);
      pdf.FPDFPage_SetCropBox(page, min(ax, bx), min(ay, by), max(ax, bx), max(ay, by));
    });
  }
}

/// Where on the page printed words go.
enum PrintPlace {
  topLeft(0, 1),
  top(0.5, 1),
  topRight(1, 1),
  middle(0.5, 0.5),
  bottomLeft(0, 0),
  bottom(0.5, 0),
  bottomRight(1, 0);

  const PrintPlace(this.x, this.y);

  /// Fractions across and up the page.
  final double x, y;
}

/// Words to print on pages, such as a watermark or a page number.
class PrintedWords {
  const PrintedWords(
    this.text, {
    this.place = PrintPlace.middle,
    this.size = 11,
    this.span,
    this.angle = 0,
    this.color = 0x1B2A30,
    this.opacity = 1,
  });
  final String text;
  final PrintPlace place;

  /// In points. Ignored when [span] is set.
  final double size;

  /// Makes the words this fraction of the page's width, or of its diagonal when they are at an [angle].
  final double? span;

  /// Degrees anticlockwise. Null follows the page's own diagonal.
  final double? angle;
  final int color;
  final double opacity;
}

/// Where words land on a page of [width] by [height]: their middle, measured from the bottom left, and their size.
/// [unitWidth] is how wide they are at size 1.
({double x, double y, double size, double angle}) layWords(
  PrintedWords w,
  double width,
  double height,
  double unitWidth,
) {
  final angle = w.angle == null ? atan2(height, width) : w.angle! * pi / 180;
  final reach = w.angle == null ? sqrt(width * width + height * height) : width;
  final size = w.span == null ? w.size : min(w.span! * reach / unitWidth, height * 0.25);
  const margin = 28.0;
  double within(double at, double length, double half) =>
      at == 0.5 ? length / 2 : margin + half + at * (length - 2 * (margin + half));
  return (
    x: within(w.place.x, width, unitWidth * size / 2),
    y: within(w.place.y, height, size * capHeight / 2),
    size: size,
    angle: angle,
  );
}

/// Capitals stand about this much of the font size tall.
const capHeight = 0.7;

/// Prints words on pages, keyed by page number. They are drawn as shapes, so they look the same everywhere.
void printWords(FPDF_DOCUMENT doc, Map<int, PrintedWords> words, FontPaths fonts) {
  final unit = TextShaper([fonts.sans, fonts.serif], 1);
  words.forEach((number, w) {
    withPage(doc, number, (page) {
      final shown = _Shown(page), wide = unit.measure(w.text.runes);
      if (wide <= 0) return;
      final (:x, :y, :size, :angle) = layWords(w, shown.width, shown.height, wide);
      final path = _wordsPath(unit, w.text, (px, py) {
        final dx = (px - wide / 2) * size, dy = (py - capHeight / 2) * size;
        return shown.raw(x + dx * cos(angle) - dy * sin(angle), y + dx * sin(angle) + dy * cos(angle));
      });
      if (path == null) return;
      final c = w.color;
      pdf
        ..FPDFPath_SetDrawMode(path, FPDF_FILLMODE_WINDING, 0)
        ..FPDFPageObj_SetFillColor(path, c >> 16 & 0xFF, c >> 8 & 0xFF, c & 0xFF, (w.opacity * 255).round())
        ..FPDFPage_InsertObject(page, path);
      _generate(page);
    });
  });
}

/// The outlines of [text] set at size 1 from the origin, each point sent through [place].
FPDF_PAGEOBJECT? _wordsPath(TextShaper shaper, String text, (double, double) Function(double x, double y) place) {
  FPDF_PAGEOBJECT? path;
  shaper.trace(text.runes, (type, points, closes) {
    final p = [for (final (x, y) in points) place(x, y)];
    if (type == FPDF_SEGMENT_MOVETO) {
      if (path == null) {
        path = pdf.FPDFPageObj_CreateNewPath(p[0].$1, p[0].$2);
      } else {
        pdf.FPDFPath_MoveTo(path!, p[0].$1, p[0].$2);
      }
    } else if (path != null && type == FPDF_SEGMENT_LINETO) {
      pdf.FPDFPath_LineTo(path!, p[0].$1, p[0].$2);
    } else if (path != null) {
      pdf.FPDFPath_BezierTo(path!, p[0].$1, p[0].$2, p[1].$1, p[1].$2, p[2].$1, p[2].$2);
    }
    if (closes && path != null) pdf.FPDFPath_Close(path!);
  });
  return path;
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
