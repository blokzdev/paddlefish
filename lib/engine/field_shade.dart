/// The painted ground of form fields.
///
/// PDFium draws fields above everything else, and so do the browsers built on it. Whatever is put on a painted field, such
/// as a signature, can't be seen there. So the paint goes, and the field stays.
library;

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:pdfrx_engine/pdfrx_engine.dart' show PdfRect;

import 'native.dart';
import 'plain_pdf.dart';

/// Fields by page, as the boxes the file gives them.
typedef FieldBoxes = Map<int, List<PdfRect>>;

/// The painted fields of page [number] that [marks] would lie on.
List<PdfRect> paintedUnder(FPDF_DOCUMENT doc, int number, List<PdfRect> marks) {
  if (pdf.FPDF_GetFormType(doc) == 0) return const [];
  return withPage(doc, number, (page) {
    final origin = PageOrigin.of(page), found = <PdfRect>[];
    using((a) {
      final r = a<FS_RECTF>();
      for (var i = 0; i < pdf.FPDFPage_GetAnnotCount(page); i++) {
        final annot = pdf.FPDFPage_GetAnnot(page, i);
        if (annot == nullptr) continue;
        try {
          if (pdf.FPDFAnnot_GetSubtype(annot) != FPDF_ANNOT_WIDGET || pdf.FPDFAnnot_GetRect(annot, r) == 0) continue;
          final box = PdfRect(r.ref.left, r.ref.top, r.ref.right, r.ref.bottom);
          if (!marks.any((m) => _liesOn(origin.toRaw(m), box))) continue;
          final look = readWide((b, n) => pdf.FPDFAnnot_GetAP(annot, FPDF_ANNOT_APPEARANCEMODE_NORMAL, b, n));
          if (_ground(latin1.encode(look.replaceAll(RegExp(r'[^\x00-\xFF]'), '?')), box).isNotEmpty) found.add(box);
        } finally {
          pdf.FPDFPage_CloseAnnot(annot);
        }
      }
    });
    return found;
  });
}

/// Touching isn't lying on.
bool _liesOn(PdfRect mark, PdfRect field) =>
    min(mark.right, field.right) - max(mark.left, field.left) > 2 &&
    min(mark.top, field.top) - max(mark.bottom, field.bottom) > 2;

/// Writes a copy of [from] to [to] in which the fields [boxes] have no paint.
void clearPaint({required String from, String? password, required FieldBoxes boxes, required String to}) {
  withFile(from, password: password, (doc) => saveDocument(doc, to, keepSecurity: false, subsetFonts: false));
  final file = PlainPdf.parse(File(to).readAsBytesSync()), pages = file.pageNumbers;
  for (final MapEntry(key: number, value: wanted) in boxes.entries) {
    final fields = file.resolve(file.dictOf(PdfRef(pages[number - 1]))?['/Annots']);
    for (final f in fields is List<Object> ? fields : const <Object>[]) {
      final field = file.dictOf(f), rect = file.resolve(field?['/Rect']);
      if (field == null || '${file.resolve(field['/Subtype'])}' != '/Widget' || rect is! List<Object>) continue;
      final box = _box([for (final v in rect) asNumber(file.resolve(v))]);
      if (box == null || !wanted.any((w) => _isSame(w, box))) continue;
      // Or it would be painted again with the next answer.
      file.dictOf(field['/MK'])?.remove('/BG');
      final looks = file.resolve(file.dictOf(field['/AP'])?['/N']);
      // A checkbox has one look when ticked and another when not.
      for (final look in looks is Map<String, Object> ? looks.values.map(file.resolve) : [looks]) {
        if (look is PdfData) _clear(file, look, box);
      }
    }
  }
  File(to).writeAsBytesSync(file.write(), flush: true);
}

void _clear(PlainPdf file, PdfData look, PdfRect box) {
  final code = file.unpack(look);
  if (code == null) return;
  final clear = Uint8List.fromList(code);
  for (final op in _ground(code, box)) {
    // Filling becomes nothing, and filling with an outline just the outline.
    final instead = switch (op.name[0]) {
      'B' => 'S',
      'b' => 's',
      _ => 'n',
    };
    clear.fillRange(op.end - op.name.length, op.end, 0x20);
    clear[op.end - 1] = instead.codeUnitAt(0);
  }
  final packed = PdfData.pack(clear, look.dict);
  look
    ..dict.addAll(packed.dict)
    ..bytes = packed.bytes;
}

PdfRect? _box(List<double> r) =>
    r.length != 4 ? null : PdfRect(min(r[0], r[2]), max(r[1], r[3]), max(r[0], r[2]), min(r[1], r[3]));

bool _isSame(PdfRect a, PdfRect b) =>
    [a.left - b.left, a.top - b.top, a.right - b.right, a.bottom - b.bottom].every((d) => d.abs() < 0.1);

/// What paints most of [field] before anything else is drawn.
List<PdfOp> _ground(Uint8List code, PdfRect field) {
  final found = <PdfOp>[];
  final List<PdfOp> ops;
  try {
    ops = readOps(code);
  } on EngineException {
    return const [];
  }
  final area = (field.right - field.left) * (field.top - field.bottom);
  var boxes = <double>[];
  for (final op in ops) {
    switch (op.name) {
      case 're':
        boxes.add((op.number(2) * op.number(3)).abs());
      case 'f' || 'F' || 'f*' || 'B' || 'B*' || 'b' || 'b*' when boxes.length == 1 && boxes.single > area * 0.7:
        found.add(op);
        boxes = [];
      case 'n':
        boxes = [];
      case 'f' || 'F' || 'f*' || 'B' || 'B*' || 'b' || 'b*' || 's' || 'S' || 'BT' || 'Do' || 'sh' || 'm':
        return found;
    }
  }
  return found;
}
