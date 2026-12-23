/// Printing words across pages: watermarks and page numbers.
///
/// PDFium could add them, but when it writes a page a second time it forgets the transparency from the first, and drops
/// whatever else it thinks nobody uses. So they go into the file directly. Each is a part of its own, which can be found
/// and taken out again.
library;

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';

import 'fonts.dart';
import 'native.dart';
import 'page_code.dart';
import 'page_engine.dart' show ShownPage;
import 'plain_pdf.dart';

/// What the words are for. A page has at most one of each.
enum PrintKind {
  numbers('Footer'),
  watermark('Watermark');

  const PrintKind(this.role);

  /// What screen readers call it, so they can skip it.
  final String role;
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

/// Our mark on a part of a page, and the number that says the same to PDFium.
const _mark = '/Paddlefish', _number = 'PfKind';

/// Writes a copy of [from] to [to], without a password, with [words] printed on its pages, keyed by page number. They are
/// drawn as shapes, so they look the same everywhere. Whatever was printed as [kind] before goes, on every page.
void printFile({
  required String from,
  String? password,
  required PrintKind kind,
  required Map<int, PrintedWords> words,
  required String to,
  required FontPaths fonts,
}) {
  final work = '$to.print', shaper = TextShaper([fonts.sans, fonts.serif], 1);
  try {
    final codes = withFile(from, password: password, (doc) {
      saveDocument(doc, work, keepSecurity: false, subsetFonts: false);
      return words.map((n, w) => MapEntry(n, withPage(doc, n, (page) => _codeFor(w, ShownPage(page), shaper))));
    });
    final file = PlainPdf.parse(File(work).readAsBytesSync());
    for (final (i, number) in file.pageNumbers.indexed) {
      _reprint(file, file.dictOf(PdfRef(number))!, kind, codes[i + 1], words[i + 1]?.opacity ?? 1);
    }
    file.dropUnused();
    File(to).writeAsBytesSync(file.write(), flush: true);
  } finally {
    if (File(work).existsSync()) File(work).deleteSync();
  }
}

/// Which kinds of words we printed on the pages of [doc] earlier. Looks at a few pages, which is where they would be.
Set<PrintKind> printedKinds(FPDF_DOCUMENT doc) => using((a) {
  final count = pdf.FPDF_GetPageCount(doc), found = <PrintKind>{}, value = a<Int>(), key = a.bytes(_number);
  for (final n in {1, 2, count}.where((n) => n <= count)) {
    withPage(doc, n, (page) {
      for (final object in objectsOn(page)) {
        for (var i = 0; i < pdf.FPDFPageObj_CountMarks(object); i++) {
          final mark = pdf.FPDFPageObj_GetMark(object, i);
          if (pdf.FPDFPageObjMark_GetParamIntValue(mark, key, value) == 0) continue;
          found.addAll(PrintKind.values.where((k) => k.index == value.value - 1));
        }
      }
    });
  }
  return found;
});

void _reprint(PlainPdf file, Map<String, Object> page, PrintKind kind, String? code, double opacity) {
  final contents = file.resolve(page['/Contents']);
  final parts = contents is List<Object> ? contents : [?page['/Contents']];
  String? markOf(Object part) => switch (file.resolve(part)) {
    PdfData(:final dict) => dict[_mark]?.toString(),
    _ => null,
  };
  final own = [
    for (final p in parts)
      if (markOf(p) == null) _without(file, p, kind),
  ];
  final others = parts.where((p) => ![null, '/Around', '/${kind.name}'].contains(markOf(p))).toList();

  PdfRef part(String code, String mark) => file.add(PdfData.pack(ascii.encode(code), {_mark: PdfAtom(mark)}));
  final prints = [
    ...others,
    if (code != null)
      part(
        '/Artifact <</Type /Pagination /Subtype /${kind.role} /$_number ${kind.index + 1}>> BDC\n'
            'q\n${opacity < 1 ? '${_fade(file, page, opacity)} gs\n' : ''}${code}Q\nEMC\n',
        '/${kind.name}',
      ),
  ];
  if (prints.isEmpty) {
    page['/Contents'] = own;
    return;
  }
  final (:before, :after) = bracketsFor(file, {'/Contents': own});
  page['/Contents'] = [part(before, '/Around'), ...own, part(after, '/Around'), ...prints];
}

/// [part] of a page without the words we printed as [kind]. Edits can melt everything on a page into one part.
Object _without(PlainPdf file, Object part, PrintKind kind) {
  final plain = switch (file.resolve(part)) {
    final PdfData data => file.unpack(data),
    _ => null,
  };
  if (plain == null) return part;
  final code = latin1.decode(plain), sign = '/$_number ${kind.index + 1}>>';
  if (!code.contains(sign)) return part;
  final left = code.replaceAll(
    RegExp('/Artifact\\s*<<[^<>]*${RegExp.escape(sign)}\\s*BDC\\s.*?\\sEMC\\b', dotAll: true),
    '',
  );
  return file.add(PdfData.pack(latin1.encode(left)));
}

/// The name under which [page] knows how to draw at [opacity].
String _fade(PlainPdf file, Map<String, Object> page, double opacity) {
  final name = '/PfFade${(opacity * 100).round()}';
  // Pages can share these lists, so this one gets its own.
  final resources = {...?file.dictOf(file.inherited(page, '/Resources'))};
  resources['/ExtGState'] = {
    ...?file.dictOf(resources['/ExtGState']),
    name: {'/Type': const PdfAtom('/ExtGState'), '/ca': PdfAtom(opacity.toStringAsFixed(2))},
  };
  page['/Resources'] = resources;
  return name;
}

/// The instructions that draw [w] as outlines.
String? _codeFor(PrintedWords w, ShownPage page, TextShaper shaper) {
  final wide = shaper.measure(w.text.runes);
  if (wide <= 0) return null;
  final (:x, :y, :size, :angle) = layWords(w, page.width, page.height, wide);
  String place((double, double) p) {
    final dx = (p.$1 - wide / 2) * size, dy = (p.$2 - capHeight / 2) * size;
    final (rx, ry) = page.raw(x + dx * cos(angle) - dy * sin(angle), y + dx * sin(angle) + dy * cos(angle));
    return '${rx.toStringAsFixed(3)} ${ry.toStringAsFixed(3)}';
  }

  final c = w.color, out = StringBuffer();
  out.writeln('${[c >> 16 & 0xFF, c >> 8 & 0xFF, c & 0xFF].map((v) => (v / 255).toStringAsFixed(3)).join(' ')} rg');
  shaper.trace(w.text.runes, (type, points, closes) {
    out
      ..write(points.map(place).join(' '))
      ..write(switch (type) {
        FPDF_SEGMENT_MOVETO => ' m\n',
        FPDF_SEGMENT_LINETO => ' l\n',
        _ => ' c\n',
      });
    if (closes) out.write('h\n');
  });
  return '${out}f\n';
}
