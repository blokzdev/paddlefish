/// Reads and writes marks as standard PDF annotations.
library;

import 'dart:convert';
import 'dart:ffi';
import 'dart:math';
import 'dart:ui' show Color;

import 'fonts.dart';
import 'image_objects.dart';
import 'markup.dart';
import 'native.dart';

const _extrasKey = 'PaddlefishData';

/// All marks on page [number], bottom first. Links, form fields and pop-ups are not marks.
List<Markup> readMarkup(FPDF_DOCUMENT doc, int number) => withPage(doc, number, (page) {
  final origin = PageOrigin.of(page);
  final result = <Markup>[];
  for (var i = 0; i < pdf.FPDFPage_GetAnnotCount(page); i++) {
    final annot = pdf.FPDFPage_GetAnnot(page, i);
    if (annot == nullptr) continue;
    try {
      final subtype = pdf.FPDFAnnot_GetSubtype(annot);
      if (const [0, FPDF_ANNOT_LINK, FPDF_ANNOT_POPUP, FPDF_ANNOT_WIDGET, FPDF_ANNOT_REDACT].contains(subtype)) {
        continue;
      }
      if (pdf.FPDFAnnot_GetFlags(annot) & (FPDF_ANNOT_FLAG_HIDDEN | FPDF_ANNOT_FLAG_NOVIEW) != 0) continue;
      result.add(_read(annot, subtype, number, origin));
    } finally {
      pdf.FPDFPage_CloseAnnot(annot);
    }
  }
  return result;
});

Markup _read(FPDF_ANNOTATION annot, int subtype, int page, PageOrigin origin) => using((a) {
  String str(String key) => readWide((b, n) => pdf.FPDFAnnot_GetStringValue(annot, a.bytes(key), b, n));

  var id = str('NM');
  if (id.isEmpty) {
    id = Markup.newId();
    pdf.FPDFAnnot_SetStringValue(annot, a.bytes('NM'), a.wide(id));
  }

  final r = a<FS_RECTF>();
  pdf.FPDFAnnot_GetRect(annot, r);
  final raw = PdfRect(
    min(r.ref.left, r.ref.right),
    max(r.ref.top, r.ref.bottom),
    max(r.ref.left, r.ref.right),
    min(r.ref.top, r.ref.bottom),
  );
  var rect = origin.toPage(raw);

  Map<String, dynamic> extra = const {};
  try {
    final decoded = jsonDecode(str(_extrasKey));
    if (decoded is Map<String, dynamic>) extra = decoded;
  } on FormatException {
    // Not ours, or edited by another app: fall back to the standard keys.
  }

  final named = MarkupType.values.asNameMap()[extra['t']];
  final type =
      named ??
      switch (subtype) {
        FPDF_ANNOT_HIGHLIGHT => MarkupType.highlight,
        FPDF_ANNOT_UNDERLINE => MarkupType.underline,
        FPDF_ANNOT_STRIKEOUT => MarkupType.strikeout,
        FPDF_ANNOT_SQUIGGLY => MarkupType.squiggly,
        FPDF_ANNOT_INK => MarkupType.pen,
        FPDF_ANNOT_SQUARE => MarkupType.rectangle,
        FPDF_ANNOT_CIRCLE => MarkupType.ellipse,
        FPDF_ANNOT_TEXT => MarkupType.note,
        _ => MarkupType.other,
      };

  final quads = <PdfRect>[];
  final q = a<FS_QUADPOINTSF>();
  for (var i = 0; i < pdf.FPDFAnnot_CountAttachmentPoints(annot); i++) {
    if (pdf.FPDFAnnot_GetAttachmentPoints(annot, i, q) == 0) continue;
    final xs = [q.ref.x1, q.ref.x2, q.ref.x3, q.ref.x4], ys = [q.ref.y1, q.ref.y2, q.ref.y3, q.ref.y4];
    quads.add(origin.toPage(PdfRect(xs.reduce(min), ys.reduce(max), xs.reduce(max), ys.reduce(min))));
  }

  final strokes = <List<PdfPoint>>[];
  if (extra['k'] case final List<dynamic> k) {
    for (final s in k.cast<List<dynamic>>()) {
      final n = s.cast<num>();
      strokes.add([for (var i = 0; i + 1 < n.length; i += 2) PdfPoint(n[i].toDouble(), n[i + 1].toDouble())]);
    }
  } else {
    for (var i = 0; i < pdf.FPDFAnnot_GetInkListCount(annot); i++) {
      final n = pdf.FPDFAnnot_GetInkListPath(annot, i, nullptr, 0);
      if (n == 0) continue;
      final p = a<FS_POINTF>(n);
      pdf.FPDFAnnot_GetInkListPath(annot, i, p, n);
      strokes.add([for (var j = 0; j < n; j++) PdfPoint((p + j).ref.x - origin.x, (p + j).ref.y - origin.y)]);
    }
  }
  // An arrow's head is drawn as extra strokes for other apps; we only need its shaft.
  if (type.isLine && strokes.length > 1) strokes.removeRange(1, strokes.length);

  final (color, opacity) = _readColor(annot, type);

  final bw = a<Float>();
  if (pdf.FPDFAnnot_GetBorder(annot, a<Float>(), a<Float>(), bw) == 0) bw.value = 1;

  // Keep the exact box we wrote unless another app has moved the mark since.
  if (extra['r'] case [final num l, final num t, final num rr, final num b]) {
    final mine = PdfRect(l.toDouble(), t.toDouble(), rr.toDouble(), b.toDouble());
    final pad = _padding(type, (extra['w'] as num? ?? bw.value).toDouble());
    if ((mine.left - pad - rect.left).abs() < 2 && (mine.bottom - pad - rect.bottom).abs() < 2) rect = mine;
  }

  return Markup(
    id: id,
    type: type,
    page: page,
    rect: rect,
    color: extra['c'] as int? ?? color,
    fill: extra['f'] as int?,
    opacity: (extra['o'] as num?)?.toDouble() ?? opacity,
    width: (extra['w'] as num?)?.toDouble() ?? bw.value,
    quads: quads,
    strokes: strokes,
    text: str('Contents'),
    author: str('T'),
    modified: parsePdfDate(str('M')),
    font: MarkupFont.values.asNameMap()[extra['n']] ?? MarkupFont.sans,
    fontSize: (extra['s'] as num?)?.toDouble() ?? 14,
    align: MarkupAlign.values.asNameMap()[extra['a']] ?? MarkupAlign.left,
    turns: extra['q'] as int? ?? 0,
  );
});

(int, double) _readColor(FPDF_ANNOTATION annot, MarkupType type) => using((a) {
  final r = a<UnsignedInt>(), g = a<UnsignedInt>(), b = a<UnsignedInt>(), alpha = a<UnsignedInt>();
  const kind = FPDFANNOT_COLORTYPE.FPDFANNOT_COLORTYPE_Color;
  if (pdf.FPDFAnnot_GetColor(annot, kind, r, g, b, alpha) != 0) {
    return (r.value << 16 | g.value << 8 | b.value, alpha.value / 255);
  }
  // PDFium won't report a colour once a mark has a drawn appearance, so read it from the drawing.
  final drawn = readWide((buf, n) => pdf.FPDFAnnot_GetAP(annot, FPDF_ANNOT_APPEARANCEMODE_NORMAL, buf, n));
  int? first;
  for (final m in RegExp(r'([\d.]+) +([\d.]+) +([\d.]+) +(?:rg|RG)\b').allMatches(drawn)) {
    int part(int i) => ((double.tryParse(m[i]!) ?? 0).clamp(0, 1) * 255).round();
    final color = part(1) << 16 | part(2) << 8 | part(3);
    first ??= color;
    // White is what icons put behind their real color.
    if (color != 0xFFFFFF) return (color, 1);
  }
  if (first != null) return (first, 1);
  return (type == MarkupType.highlight ? 0xFFE066 : 0x1B1F23, 1);
});

/// How far a mark's ink reaches past the box the user sees.
double _padding(MarkupType type, double width) => switch (type) {
  MarkupType.arrow => 4 + width * 2,
  _ when type.hasStroke || type == MarkupType.signature => width / 2 + 1,
  _ => 0,
};

FPDF_ANNOTATION _find(FPDF_PAGE page, String id) => using((a) {
  for (var i = 0; i < pdf.FPDFPage_GetAnnotCount(page); i++) {
    final annot = pdf.FPDFPage_GetAnnot(page, i);
    if (annot == nullptr) continue;
    if (readWide((b, n) => pdf.FPDFAnnot_GetStringValue(annot, a.bytes('NM'), b, n)) == id) return annot;
    pdf.FPDFPage_CloseAnnot(annot);
  }
  return nullptr;
});

/// Removes the mark called [id]. Returns false if it isn't there.
bool deleteMarkup(FPDF_PAGE page, String id) {
  for (var i = pdf.FPDFPage_GetAnnotCount(page) - 1; i >= 0; i--) {
    final annot = pdf.FPDFPage_GetAnnot(page, i);
    if (annot == nullptr) continue;
    final match = using((a) => readWide((b, n) => pdf.FPDFAnnot_GetStringValue(annot, a.bytes('NM'), b, n)) == id);
    pdf.FPDFPage_CloseAnnot(annot);
    if (match) return pdf.FPDFPage_RemoveAnnot(page, i) != 0;
  }
  return false;
}

/// Moves or resizes a mark whose contents we can't rebuild. PDF scales its appearance to the new box for us.
void placeMarkup(FPDF_PAGE page, String id, PdfRect rect) {
  final annot = _find(page, id);
  if (annot == nullptr) throw const EngineException('That mark is no longer on the page.');
  try {
    _setRect(annot, PageOrigin.of(page).toRaw(rect));
  } finally {
    pdf.FPDFPage_CloseAnnot(annot);
  }
}

/// Changes only the comment on a mark.
void commentMarkup(FPDF_PAGE page, Markup m) => using((a) {
  final annot = _find(page, m.id);
  if (annot == nullptr) throw const EngineException('That mark is no longer on the page.');
  try {
    void put(String key, String value) => pdf.FPDFAnnot_SetStringValue(annot, a.bytes(key), a.wide(value));
    put('Contents', m.text);
    put('M', _formatDate(m.modified ?? DateTime.now()));
    // Some apps keep a second, styled copy of the words and show that one.
    if (pdf.FPDFAnnot_HasKey(annot, a.bytes('RC')) != 0) {
      final lines = const HtmlEscape(HtmlEscapeMode.element).convert(m.text).split('\n').map((l) => '<p>$l</p>');
      put('RC', '<?xml version="1.0"?><body xmlns="http://www.w3.org/1999/xhtml">${lines.join()}</body>');
    }
  } finally {
    pdf.FPDFPage_CloseAnnot(annot);
  }
});

/// Writes [m] to the page, replacing any mark with the same id.
void writeMarkup(FPDF_DOCUMENT doc, FPDF_PAGE page, Markup m, FontPaths fonts) => using((a) {
  deleteMarkup(page, m.id);
  final origin = PageOrigin.of(page);
  final subtype = switch (m.type) {
    MarkupType.highlight => FPDF_ANNOT_HIGHLIGHT,
    MarkupType.underline => FPDF_ANNOT_UNDERLINE,
    MarkupType.strikeout => FPDF_ANNOT_STRIKEOUT,
    MarkupType.squiggly => FPDF_ANNOT_SQUIGGLY,
    MarkupType.pen || MarkupType.marker || MarkupType.line || MarkupType.arrow => FPDF_ANNOT_INK,
    MarkupType.rectangle => FPDF_ANNOT_SQUARE,
    MarkupType.ellipse => FPDF_ANNOT_CIRCLE,
    MarkupType.text => FPDF_ANNOT_FREETEXT,
    MarkupType.note => FPDF_ANNOT_TEXT,
    MarkupType.image || MarkupType.stamp || MarkupType.signature => FPDF_ANNOT_STAMP,
    MarkupType.other => throw StateError('Cannot rebuild a foreign mark.'),
  };
  final annot = pdf.FPDFPage_CreateAnnot(page, subtype);
  if (annot == nullptr) throw const EngineException('That mark could not be added to this page.');
  try {
    void put(String key, String value) => pdf.FPDFAnnot_SetStringValue(annot, a.bytes(key), a.wide(value));
    put('NM', m.id);
    put('Contents', m.text);
    if (m.author.isNotEmpty) put('T', m.author);
    put('M', _formatDate(m.modified ?? DateTime.now()));
    put(_extrasKey, m.extras);
    pdf.FPDFAnnot_SetFlags(annot, FPDF_ANNOT_FLAG_PRINT);

    final pad = _padding(m.type, m.width);
    _setRect(annot, origin.toRaw(m.rect.inflate(pad, pad)));
    pdf.FPDFAnnot_SetColor(
      annot,
      FPDFANNOT_COLORTYPE.FPDFANNOT_COLORTYPE_Color,
      m.color >> 16 & 0xFF,
      m.color >> 8 & 0xFF,
      m.color & 0xFF,
      (m.opacity * 255).round(),
    );
    if (m.type.hasStroke) pdf.FPDFAnnot_SetBorder(annot, 0, 0, m.width);

    if (m.type.isTextMark) {
      for (final quad in m.quads) {
        final r = origin.toRaw(quad);
        final q = a<FS_QUADPOINTSF>();
        q.ref
          ..x1 = r.left
          ..y1 = r.top
          ..x2 = r.right
          ..y2 = r.top
          ..x3 = r.left
          ..y3 = r.bottom
          ..x4 = r.right
          ..y4 = r.bottom;
        pdf.FPDFAnnot_AppendAttachmentPoints(annot, q);
      }
      // PDFium draws these itself, with the blending readers expect.
      return;
    }

    if (subtype == FPDF_ANNOT_INK) {
      final strokes = [...m.strokes];
      if (m.type == MarkupType.arrow && strokes.isNotEmpty) {
        final head = arrowHead(strokes.first.first, strokes.first.last, m.width).head;
        strokes.add([head[1], head[0], head[2]]);
      }
      for (final stroke in strokes) {
        final points = a<FS_POINTF>(stroke.length);
        for (var i = 0; i < stroke.length; i++) {
          (points + i).ref
            ..x = stroke[i].x + origin.x
            ..y = stroke[i].y + origin.y;
        }
        pdf.FPDFAnnot_AddInkStroke(annot, points, stroke.length);
      }
    }

    if (m.type.isPicture && m.strokes.isEmpty) {
      _appendPicture(doc, page, annot, m, origin);
      return;
    }

    if (m.type == MarkupType.text) {
      put('DA', '${_rgb(m.color)} rg /Helv ${num2(m.fontSize)} Tf');
    }
    final content = _appearance(m, origin, fonts);
    if (pdf.FPDFAnnot_SetAP(annot, FPDF_ANNOT_APPEARANCEMODE_NORMAL, a.wide(content)) == 0) {
      throw const EngineException('That mark could not be drawn on this page.');
    }
  } finally {
    pdf.FPDFPage_CloseAnnot(annot);
  }
});

/// Lets signatures show on form fields. Many viewers draw fields over all else, so a field with a color of its own
/// would hide the signature put in it. An empty one goes without its color, but not its lines, while it is signed.
void uncoverSignatures(FPDF_DOCUMENT doc, FPDF_PAGE page, int number) => using((a) {
  final origin = PageOrigin.of(page), r = a<FS_RECTF>();
  final signatures = [
    for (final m in readMarkup(doc, number))
      if (m.type == MarkupType.signature) origin.toRaw(m.rect),
  ];
  for (var i = 0; i < pdf.FPDFPage_GetAnnotCount(page); i++) {
    final annot = pdf.FPDFPage_GetAnnot(page, i);
    if (annot == nullptr) continue;
    try {
      if (pdf.FPDFAnnot_GetSubtype(annot) != FPDF_ANNOT_WIDGET || pdf.FPDFAnnot_GetRect(annot, r) == 0) continue;
      final box = PdfRect(r.ref.left, r.ref.top, r.ref.right, r.ref.bottom), signed = signatures.any(box.overlaps);
      final look = readWide((b, n) => pdf.FPDFAnnot_GetAP(annot, FPDF_ANNOT_APPEARANCEMODE_NORMAL, b, n));
      final isOpen = look.contains('%was ');
      // Leave alone what holds words or a picture.
      if (signed == isOpen || signed && look.contains(RegExp(r'\b(Tj|TJ|Do)\b'))) continue;
      // What painted an area no longer does, with a note of what it was.
      final next = signed
          ? look.replaceAllMapped(
              RegExp(r'(?<=^|\s)[fFbB]\*?(?=\s|$)'),
              (m) => '${const {'b': 's', 'B': 'S'}[m[0]![0]] ?? 'n'} %was ${m[0]}\n',
            )
          : look.replaceAllMapped(RegExp(r'[nsS] %was (\S+)\n'), (m) => m[1]!);
      if (next == look) continue;
      // Fields draw from their own corner, but what we write draws from the page's.
      final move = '1 0 0 1 ${num2(box.left)} ${num2(box.bottom)} cm\n';
      pdf.FPDFAnnot_SetAP(annot, FPDF_ANNOT_APPEARANCEMODE_NORMAL, a.wide(look.startsWith(move) ? next : '$move$next'));
    } finally {
      pdf.FPDFPage_CloseAnnot(annot);
    }
  }
});

void _setRect(FPDF_ANNOTATION annot, PdfRect r) => using((a) {
  final rect = a<FS_RECTF>();
  rect.ref
    ..left = r.left
    ..top = r.top
    ..right = max(r.right, r.left + 0.1)
    ..bottom = min(r.bottom, r.top - 0.1);
  pdf.FPDFAnnot_SetRect(annot, rect);
});

String _rgb(int c) => [c >> 16 & 0xFF, c >> 8 & 0xFF, c & 0xFF].map((v) => num2(v / 255)).join(' ');

String _appearance(Markup m, PageOrigin origin, FontPaths fonts) {
  final out = StringBuffer();
  if (m.opacity < 1) out.write('/GS gs ');
  final r = origin.toRaw(m.rect);
  String at(PdfPoint p) => '${num2(p.x + origin.x)} ${num2(p.y + origin.y)}';
  out.write('${_rgb(m.color)} RG ${_rgb(m.color)} rg ${num2(m.width)} w 1 J 1 j ');

  void curve(List<PdfPoint> stroke) {
    if (stroke.length == 1) {
      // A round-capped stroke of no length is a dot.
      out.write('${at(stroke.first)} m ${at(stroke.first)} l S\n');
      return;
    }
    final s = smoothStroke(stroke);
    out.write('${at(s.start)} m ');
    for (final (c1, c2, p) in s.curves) {
      out.write('${at(c1)} ${at(c2)} ${at(p)} c ');
    }
    out.write('S\n');
  }

  switch (m.type) {
    case MarkupType.pen || MarkupType.marker || MarkupType.signature:
      m.strokes.where((s) => s.isNotEmpty).forEach(curve);
    case MarkupType.line:
      out.write('${at(m.strokes.first.first)} m ${at(m.strokes.first.last)} l S\n');
    case MarkupType.arrow:
      final a = m.strokes.first.first, b = m.strokes.first.last;
      final arrow = arrowHead(a, b, m.width);
      out.write('${at(a)} m ${at(arrow.neck)} l S\n');
      out.write('${arrow.head.map(at).join(' l ').replaceFirst(' l ', ' m ')} l h f\n');
    case MarkupType.rectangle:
      if (m.fill != null) out.write('${_rgb(m.fill!)} rg ');
      out.write('${num2(r.left)} ${num2(r.bottom)} ${num2(r.width)} ${num2(r.height)} re ');
      out.write(m.fill == null ? 'S\n' : 'B\n');
    case MarkupType.ellipse:
      if (m.fill != null) out.write('${_rgb(m.fill!)} rg ');
      const k = 0.5522847498;
      final cx = r.center.x, cy = r.center.y, rx = r.width / 2, ry = r.height / 2;
      String p(double x, double y) => '${num2(cx + x * rx)} ${num2(cy + y * ry)}';
      out
        ..write('${p(1, 0)} m ')
        ..write('${p(1, k)} ${p(k, 1)} ${p(0, 1)} c ')
        ..write('${p(-k, 1)} ${p(-1, k)} ${p(-1, 0)} c ')
        ..write('${p(-1, -k)} ${p(-k, -1)} ${p(0, -1)} c ')
        ..write('${p(k, -1)} ${p(1, -k)} ${p(1, 0)} c h ')
        ..write(m.fill == null ? 'S\n' : 'B\n');
    case MarkupType.text:
      _drawText(out, m, r, fonts);
    case MarkupType.note:
      _drawNote(out, m, Turn(r, m.turns));
    default:
      throw StateError('No appearance for ${m.type}');
  }
  return out.toString();
}

void _drawText(StringBuffer out, Markup m, PdfRect r, FontPaths fonts) {
  final turn = Turn(r, m.turns);
  if (m.fill != null) {
    out.write('${_rgb(m.fill!)} rg ${num2(r.left)} ${num2(r.bottom)} ${num2(r.width)} ${num2(r.height)} re f ');
    out.write('${_rgb(m.color)} rg ');
  }
  final shaper = TextShaper(fonts.of(m.font), m.fontSize);
  final room = turn.width - textBoxPadding * 2;
  var y = turn.height - textBoxPadding - m.fontSize * 1.02;
  for (final line in shaper.lay(m.text, room)) {
    final x = switch (m.align) {
      MarkupAlign.left => 0.0,
      MarkupAlign.center => (room - line.width) / 2,
      MarkupAlign.right => room - line.width,
    };
    shaper.draw(out, line.runes, textBoxPadding + x, y, turn);
    y -= m.fontSize * TextShaper.lineHeight;
  }
}

/// A speech bubble with two lines of "writing".
void _drawNote(StringBuffer out, Markup m, Turn t) {
  final s = t.width / 24;
  String p(double x, double y) => t.point(x * s, y * s);
  final ink = Color(0xFF000000 | m.color).computeLuminance() > 0.45 ? '0.1 0.14 0.16' : '1 1 1';
  out
    ..write('${p(5, 21)} m ${p(19, 21)} l ${p(20.7, 21)} ${p(22, 19.7)} ${p(22, 18)} c ')
    ..write('${p(22, 9)} l ${p(22, 7.3)} ${p(20.7, 6)} ${p(19, 6)} c ${p(11, 6)} l ${p(6, 2)} l ${p(6, 6)} l ')
    ..write(
      '${p(5, 6)} l ${p(3.3, 6)} ${p(2, 7.3)} ${p(2, 9)} c ${p(2, 18)} l ${p(2, 19.7)} ${p(3.3, 21)} ${p(5, 21)} c h f\n',
    )
    ..write('$ink RG ${num2(1.7 * s)} w ${p(7, 15.5)} m ${p(17, 15.5)} l S ${p(7, 11.2)} m ${p(13, 11.2)} l S\n');
}

void _appendPicture(FPDF_DOCUMENT doc, FPDF_PAGE page, FPDF_ANNOTATION annot, Markup m, PageOrigin origin) {
  final object = newImageObject(doc, page, m.image!);
  final r = origin.toRaw(m.rect);
  using((a) {
    final x = a<FS_MATRIX>();
    // Images fill the unit square; stand it upright for how the page is shown.
    final (ma, mb, mc, md, me, mf) = switch (m.turns & 3) {
      1 => (0.0, r.height, -r.width, 0.0, r.right, r.bottom),
      2 => (-r.width, 0.0, 0.0, -r.height, r.right, r.top),
      3 => (0.0, -r.height, r.width, 0.0, r.left, r.top),
      _ => (r.width, 0.0, 0.0, r.height, r.left, r.bottom),
    };
    x.ref
      ..a = ma
      ..b = mb
      ..c = mc
      ..d = md
      ..e = me
      ..f = mf;
    pdf.FPDFPageObj_SetMatrix(object, x);
  });
  if (m.opacity < 1) {
    pdf.FPDFPageObj_SetFillColor(object, 0, 0, 0, (m.opacity * 255).round());
  }
  if (pdf.FPDFAnnot_AppendObject(annot, object) == 0) {
    pdf.FPDFPageObj_Destroy(object);
    throw const EngineException('That image could not be added to this page.');
  }
}

String _formatDate(DateTime d) {
  final u = d.toUtc();
  String p(int v, [int n = 2]) => v.toString().padLeft(n, '0');
  return "D:${p(u.year, 4)}${p(u.month)}${p(u.day)}${p(u.hour)}${p(u.minute)}${p(u.second)}Z";
}

DateTime? parsePdfDate(String s) {
  final m = RegExp(r"^D:(\d{4})(\d{2})?(\d{2})?(\d{2})?(\d{2})?(\d{2})?(Z|[+-]\d{2})?'?(\d{2})?").firstMatch(s);
  if (m == null) return null;
  int g(int i, int or) => int.tryParse(m[i] ?? '') ?? or;
  final utc = DateTime.utc(g(1, 2000), g(2, 1), g(3, 1), g(4, 0), g(5, 0), g(6, 0));
  final zone = m[7];
  if (zone == null || zone == 'Z') return utc.toLocal();
  final sign = zone.startsWith('-') ? -1 : 1;
  return utc.subtract(Duration(hours: int.parse(zone), minutes: sign * g(8, 0))).toLocal();
}
