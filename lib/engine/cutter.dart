/// Cutting things out of a page while leaving everything else exactly as it was written.
///
/// PDFium can remove page objects too, but then writes the whole page anew, and loses gradients, patterns, soft edges and
/// letter spacing on the way. So PDFium only tells us where things are, and the page's own instructions are changed here.
/// Both list text, pictures and nested drawings in the same order, which is how one is matched to the other.
library;

import 'dart:convert';
import 'dart:ffi';
import 'dart:math';
import 'dart:typed_data';

import 'package:collection/collection.dart';
import 'package:image/image.dart' as img;
import 'package:pdfrx_engine/pdfrx_engine.dart' show PdfRect;

import 'image_objects.dart';
import 'native.dart';
import 'plain_pdf.dart';

bool touch(PdfRect a, PdfRect b) => a.left < b.right && b.left < a.right && a.bottom < b.top && b.bottom < a.top;

/// How much of [r] the boxes cover, from 0 to 1. Boxes that overlap count twice, which only errs towards removing.
double covered(PdfRect r, List<PdfRect> areas) {
  // Lines have no area of their own, so give them a little.
  final box = PdfRect(r.left - 0.1, r.top + 0.1, r.right + 0.1, r.bottom - 0.1);
  var sum = 0.0;
  for (final a in areas) {
    if (!touch(a, box)) continue;
    sum += (min(a.right, box.right) - max(a.left, box.left)) * (min(a.top, box.top) - max(a.bottom, box.bottom));
  }
  return sum / (box.width * box.height);
}

/// One character as PDFium reads it.
class Letter {
  Letter(this.code, this.object, this.box, this.x, this.y, this.readable);
  final int code;

  /// Address of the text object that draws it, or 0 for a space PDFium made up.
  final int object;
  final PdfRect box;

  /// Where the pen was.
  final double x, y;

  /// False when the font doesn't say which character this is, so it can't be written again.
  final bool readable;

  bool get isBlank => code == 0x20 || code == 0xA0 || code == 9 || code == 10 || code == 13;
  bool isUnder(List<PdfRect> areas) => object != 0 && !isBlank && covered(box, areas) > 0.2;
}

List<Letter> lettersOf(FPDF_TEXTPAGE text) => using((a) {
  final l = a<Double>(), r = a<Double>(), b = a<Double>(), t = a<Double>();
  return [
    for (var i = 0; i < pdf.FPDFText_CountChars(text); i++)
      () {
        pdf.FPDFText_GetCharBox(text, i, l, r, b, t);
        final box = PdfRect(l.value, max(t.value, b.value), r.value, min(t.value, b.value));
        pdf.FPDFText_GetCharOrigin(text, i, l, t);
        final code = pdf.FPDFText_GetUnicode(text, i);
        return Letter(
          code,
          pdf.FPDFText_GetTextObject(text, i).address,
          box,
          l.value,
          t.value,
          code >= 0x20 && code != 0xFFFE && code != 0xFFFF && pdf.FPDFText_HasUnicodeMapError(text, i) != 1,
        );
      }(),
  ];
});

/// Places one set of directions inside another.
class Matrix {
  const Matrix(this.a, this.b, this.c, this.d, this.e, this.f);
  factory Matrix.from(List<double> v) => Matrix(v[0], v[1], v[2], v[3], v[4], v[5]);

  static Matrix of(FPDF_PAGEOBJECT object) => using((arena) {
    final m = arena<FS_MATRIX>();
    if (pdf.FPDFPageObj_GetMatrix(object, m) == 0) return const Matrix(1, 0, 0, 1, 0, 0);
    return Matrix(m.ref.a, m.ref.b, m.ref.c, m.ref.d, m.ref.e, m.ref.f);
  });
  final double a, b, c, d, e, f;

  (double, double) call(double x, double y) => (a * x + c * y + e, b * x + d * y + f);
  Matrix then(Matrix o) => Matrix(
    a * o.a + b * o.c,
    a * o.b + b * o.d,
    c * o.a + d * o.c,
    c * o.b + d * o.d,
    e * o.a + f * o.c + o.e,
    e * o.b + f * o.d + o.f,
  );
  PdfRect box(PdfRect r) =>
      around([(r.left, r.bottom), (r.right, r.bottom), (r.right, r.top), (r.left, r.top)].map((p) => this(p.$1, p.$2)));
}

PdfRect around(Iterable<(double, double)> points) => PdfRect(
  points.map((p) => p.$1).reduce(min),
  points.map((p) => p.$2).reduce(max),
  points.map((p) => p.$1).reduce(max),
  points.map((p) => p.$2).reduce(min),
);

/// Paints the pixels of [picture] that land under [areas] once [placed] puts its unit square on the page.
void blacken(img.Image picture, Matrix placed, List<PdfRect> areas) {
  final w = picture.width, h = picture.height;
  final det = placed.a * placed.d - placed.b * placed.c;
  if (det == 0) return;
  (double, double) back(double x, double y) {
    final dx = x - placed.e, dy = y - placed.f;
    return ((dx * placed.d - dy * placed.c) / det * w, (1 - (dy * placed.a - dx * placed.b) / det) * h);
  }

  final black = img.ColorRgb8(0, 0, 0);
  for (final r in areas) {
    final on = around([back(r.left, r.bottom), back(r.right, r.bottom), back(r.right, r.top), back(r.left, r.top)]);
    // Compressed photos smear a little into their neighbours, so take a small margin too.
    final x1 = max(0, on.left.floor() - 1), x2 = min(w - 1, on.right.ceil());
    final y1 = max(0, on.bottom.floor() - 1), y2 = min(h - 1, on.top.ceil());
    if (x1 > x2 || y1 > y2) continue;
    img.fillRect(picture, x1: x1, y1: y1, x2: x2, y2: y2, color: black);
  }
}

// Pages ---------------------------------------------------------------------------------------------------------------

/// Something under a box can't be taken out exactly.
class _CannotCut implements Exception {
  const _CannotCut();
}

/// Removes what is under [areas] from [page], which PDFium has open as [seen]. Returns how many things went, or null if it
/// can't be done exactly. Adds the whole of anything only partly covered to [boxes], and the numbers of pictures and
/// drawings it no longer uses to [replaced].
///
/// Text is all that can hide more of itself, so shapes and pictures are only cut on the [first] pass.
int? cutPage(
  PlainPdf file,
  Map<String, Object> page,
  FPDF_PAGE seen,
  List<PdfRect> areas,
  List<PdfRect> boxes, {
  required bool first,
  required Set<int> replaced,
}) {
  final cutter = _Cutter(file, withTextPage(seen, lettersOf), areas, boxes, first, replaced);
  if (!first && cutter.struck.isEmpty) return 0;
  try {
    final code = codeOf(file, page), resources = file.dictOf(file.inherited(page, '/Resources')) ?? const {};
    final objects = [for (var i = 0; i < pdf.FPDFPage_CountObjects(seen); i++) pdf.FPDFPage_GetObject(seen, i)];
    final made = cutter.work(code, resources, objects, const Matrix(1, 0, 0, 1, 0, 0), 0);
    if (!cutter.handled.containsAll(cutter.struck)) return null;
    if (made != null) {
      page
        ..['/Contents'] = file.add(PdfData.pack(made.code))
        ..['/Resources'] = made.resources;
    }
    return cutter.count;
  } on _CannotCut {
    return null;
  } on EngineException {
    return null;
  }
}

/// All the instructions of a page, joined up.
Uint8List codeOf(PlainPdf file, Map<String, Object> page) {
  final contents = file.resolve(page['/Contents']), code = BytesBuilder();
  for (final part in contents is List<Object> ? contents : [?contents]) {
    final data = file.resolve(part);
    if (data is! PdfData) continue;
    final plain = file.unpack(data);
    if (plain == null) throw const _CannotCut();
    code
      ..add(plain)
      ..addByte(10);
  }
  return code.takeBytes();
}

/// Paints black [boxes] over everything on the page.
void coverPage(PlainPdf file, Map<String, Object> page, List<PdfRect> boxes) {
  Uint8List code(String text) => ascii.encode(text);
  // Pages may leave things turned or scaled at their end. Go back to a clean start first.
  var depth = 0, lowest = 0;
  final contents = file.resolve(page['/Contents']);
  try {
    for (final op in readOps(codeOf(file, page))) {
      if (op.name == 'q') depth++;
      if (op.name == 'Q') lowest = min(lowest, --depth);
    }
  } on Exception {
    // Unreadable to us is fine here. Nothing of the page's own is changed.
  }
  final paint = StringBuffer('\n${'Q ' * (depth - lowest + 1)}q 0 g\n');
  for (final r in boxes) {
    paint.writeln(
      [r.left, r.bottom, r.width, r.height].map((v) => v.toStringAsFixed(3)).followedBy(['re f']).join(' '),
    );
  }
  page['/Contents'] = <Object>[
    file.add(PdfData.pack(code('q ' * (1 - lowest)))),
    if (contents is List<Object>) ...contents else ?page['/Contents'],
    file.add(PdfData.pack(code('${paint}Q\n'))),
  ];
}

/// Drops pictures and drawings in [replaced] that nothing draws any more. Pages often share one list of them, so without
/// this another page could still hold on to the uncut original.
void dropReplaced(PlainPdf file, Set<int> replaced) {
  if (replaced.isEmpty) return;
  final drawn = <int>{};

  /// Notes which of [replaced] are drawn by [code], which finds them by name in [resources].
  void look(Uint8List? Function() code, Object? resources) {
    final names = <String, int>{
      for (final e in (file.dictOf(file.dictOf(resources)?['/XObject']) ?? const <String, Object>{}).entries)
        if (e.value case PdfRef(:final number) when replaced.contains(number)) e.key: number,
    };
    if (names.isEmpty) return;
    try {
      for (final op in readOps(code()!)) {
        if (op.name == 'Do') drawn.addAll([?names['${op.args.firstOrNull}']]);
      }
    } on Object {
      // Can't tell, so assume the worst: all of them.
      drawn.addAll(names.values);
    }
  }

  for (final n in file.pageNumbers) {
    final page = file.dictOf(PdfRef(n))!;
    look(() => codeOf(file, page), file.inherited(page, '/Resources'));
  }
  file.objects.forEach((number, value) {
    // A replaced drawing doesn't count: it is going itself.
    if (value is! PdfData || replaced.contains(number) || value.dict['/Resources'] == null) return;
    look(() => file.unpack(value), value.dict['/Resources']);
  });
  final gone = replaced.difference(drawn);
  void clear(Object value) {
    switch (value) {
      case final Map<String, Object> m:
        m
          ..removeWhere((_, v) => v is PdfRef && gone.contains(v.number))
          ..values.forEach(clear);
      case final List<Object> l:
        l.forEach(clear);
      case PdfData(:final dict):
        clear(dict);
    }
  }

  file.objects.values.forEach(clear);
}

typedef _Code = ({Uint8List code, Map<String, Object> resources});
typedef _Point = (double, double);

/// What the instructions have set up so far.
class _Pen {
  _Pen(this.ctm);
  Matrix ctm;
  Matrix text = const Matrix(1, 0, 0, 1, 0, 0);
  Object? font;
  double size = 0, stretch = 1;

  _Pen copy() => _Pen(ctm)
    ..text = text
    ..font = font
    ..size = size
    ..stretch = stretch;

  /// How far a text adjustment of 1 moves the pen, on the page.
  _Point get step {
    final m = text.then(ctm), k = -size * stretch / 1000;
    return (m.a * k, m.b * k);
  }
}

/// An instruction that writes text.
class _Show {
  _Show(this.op, this.parts, this.step, this.font, this.follows);
  final PdfOp op;

  /// Strings, and the numbers that adjust the space between them.
  final List<Object> parts;
  final _Point step;
  final Object? font;

  /// Whether it starts where the one before it stopped.
  final bool follows;
  late final FPDF_PAGEOBJECT object;
}

class _Shape {
  _Shape(this.start);
  final int start;
  int end = 0, steps = 0;
  final points = <_Point>[];
}

class _Cutter {
  _Cutter(this.file, this.letters, this.areas, this.boxes, this.first, this.replaced)
    : struck = {
        for (final l in letters)
          if (l.isUnder(areas)) l.object,
      };

  final PlainPdf file;
  final List<Letter> letters;
  final List<PdfRect> areas, boxes;
  final bool first;
  final Set<int> replaced;

  /// Text objects with a letter under a box, and those that were dealt with.
  final Set<int> struck, handled = {};
  int count = 0;

  /// Cuts one set of instructions: a page, or a drawing nested in it. Null if nothing in it had to change.
  _Code? work(Uint8List code, Map<String, Object> resources, List<FPDF_PAGEOBJECT> objects, Matrix base, int depth) {
    if (depth > 12) throw const _CannotCut();
    final edits = <(int, int, List<int>)>[];
    void put(int start, int end, [String text = '']) => edits.add((start, end, ascii.encode(' $text ')));
    var own = resources;
    Map<String, Object>? group(String kind) => file.dictOf(own[kind]);

    /// Points this page, and only this page, at something new.
    String adopt(Object value) {
      final known = group('/XObject') ?? const {};
      var n = 1;
      while (known.containsKey('/Cut$n')) {
        n++;
      }
      own = {
        ...own,
        '/XObject': <String, Object>{...known, '/Cut$n': file.add(value)},
      };
      return '/Cut$n';
    }

    void retire(PdfOp op) {
      if (group('/XObject')?['${op.args.firstOrNull}'] case PdfRef(:final number)) replaced.add(number);
    }

    final shows = <_Show>[], pictures = <(PdfOp, Matrix, PdfData?)>[], forms = <(PdfOp, Matrix, PdfData)>[];
    var pen = _Pen(base), follows = false;
    final saved = <_Pen>[];
    final shapes = <_Shape>[];
    var clips = false;

    void draw(PdfOp op, List<_Point> points, {bool fresh = false}) {
      if (fresh || shapes.isEmpty) shapes.add(_Shape(op.start));
      shapes.last
        ..end = op.end
        ..steps += 1
        ..points.addAll([for (final (x, y) in points) pen.ctm(x, y)]);
    }

    for (final op in readOps(code)) {
      final n = op.number;
      switch (op.name) {
        case 'q':
          saved.add(pen.copy());
        case 'Q':
          if (saved.isNotEmpty) pen = saved.removeLast();
        case 'cm':
          pen.ctm = Matrix(n(0), n(1), n(2), n(3), n(4), n(5)).then(pen.ctm);
        case 'gs':
          final font = file.resolve(file.dictOf(group('/ExtGState')?['${op.args.firstOrNull}'])?['/Font']);
          if (font is List<Object> && font.length == 2) {
            pen
              ..font = font[0]
              ..size = asNumber(font[1]);
          }
        case 'BT':
          pen.text = const Matrix(1, 0, 0, 1, 0, 0);
          follows = false;
        case 'Tm':
          pen.text = Matrix(n(0), n(1), n(2), n(3), n(4), n(5));
          follows = false;
        case 'Td' || 'TD' || 'T*' || 'ET':
          follows = false;
        case 'Tf':
          pen
            ..font = group('/Font')?['${op.args.firstOrNull}']
            ..size = n(1);
        case 'Tz':
          pen.stretch = n(0) / 100;
        case 'Tj' || 'TJ' || "'" || '"':
          final last = op.args.lastOrNull, parts = last is List<Object> ? last : [?last];
          if (op.name != 'Tj' && op.name != 'TJ') follows = false;
          // PDFium makes nothing of empty text.
          if (parts.any((p) => p is PdfText && p.bytes.isNotEmpty)) {
            shows.add(_Show(op, parts, pen.step, pen.font, follows));
            follows = true;
          }
        case 'BDC' || 'DP' when first:
          _silence(op, group('/Properties'), put);
        case 'Do':
          final data = file.resolve(group('/XObject')?['${op.args.firstOrNull}']);
          if (data is PdfData && '${file.resolve(data.dict['/Subtype'])}' == '/Form') {
            forms.add((op, pen.ctm, data));
          } else if (data is PdfData) {
            pictures.add((op, pen.ctm, data));
          }
        case 'BI':
          pictures.add((op, pen.ctm, null));
        case 'm':
          draw(op, [(n(0), n(1))], fresh: true);
        case 'l':
          draw(op, [(n(0), n(1))]);
        case 'c':
          draw(op, [(n(0), n(1)), (n(2), n(3)), (n(4), n(5))]);
        case 'v' || 'y':
          draw(op, [(n(0), n(1)), (n(2), n(3))]);
        case 'h':
          draw(op, const []);
        case 're':
          final (x, y, w, h) = (n(0), n(1), n(2), n(3));
          draw(op, [(x, y), (x + w, y), (x + w, y + h), (x, y + h)], fresh: true);
        case 'W' || 'W*':
          clips = true;
        case 'S' || 's' || 'f' || 'F' || 'f*' || 'B' || 'B*' || 'b' || 'b*' || 'n':
          if (first) _cutPath(op, shapes, clips, put);
          shapes.clear();
          clips = false;
      }
    }

    final texts = <FPDF_PAGEOBJECT>[], photos = <FPDF_PAGEOBJECT>[], drawings = <FPDF_PAGEOBJECT>[];
    for (final o in objects) {
      switch (pdf.FPDFPageObj_GetType(o)) {
        case FPDF_PAGEOBJ_TEXT:
          texts.add(o);
        case FPDF_PAGEOBJ_IMAGE:
          photos.add(o);
        case FPDF_PAGEOBJ_FORM:
          drawings.add(o);
      }
    }
    if (texts.length == shows.length) {
      for (final (i, s) in shows.indexed) {
        s.object = texts[i];
      }
      _cutText(shows, base, put);
    }

    if (first) {
      for (final (i, (op, placed, data)) in pictures.indexed) {
        final box = placed.box(const PdfRect(0, 1, 1, 0));
        if (!areas.any((a) => touch(a, box))) continue;
        count++;
        if (covered(box, areas) > 0.999) {
          put(op.start, op.end);
          retire(op);
          continue;
        }
        if (data == null || photos.length != pictures.length) throw const _CannotCut();
        final hides = const ['/SMask', '/Mask', '/ImageMask'].map((k) => file.resolve(data.dict[k]));
        if (hides.any((v) => v != null && '$v' != 'false')) throw const _CannotCut();
        final picture = pixelsOf(photos[i]);
        if (picture == null) throw const _CannotCut();
        blacken(picture, placed, areas);
        final jpeg = img.encodeJpg(picture, quality: 92);
        retire(op);
        put(op.start, op.end, '${adopt(PdfData(jpegDict(picture.width, picture.height), jpeg))} Do');
      }
    }

    for (final (i, (op, placed, data)) in forms.indexed) {
      final m = file.resolve(data.dict['/Matrix']);
      final inner = m is List<Object> && m.length == 6
          ? Matrix.from([for (final v in m) asNumber(file.resolve(v))]).then(placed)
          : placed;
      final edges = file.resolve(data.dict['/BBox']);
      if (edges is List<Object> && edges.length == 4) {
        final e = [for (final v in edges) asNumber(file.resolve(v))];
        final box = inner.box(PdfRect(min(e[0], e[2]), max(e[1], e[3]), max(e[0], e[2]), min(e[1], e[3])));
        if (!areas.any((a) => touch(a, box))) continue;
      }
      if (drawings.length != forms.length) throw const _CannotCut();
      final nested = file.unpack(data), object = drawings[i];
      if (nested == null) throw const _CannotCut();
      final made = work(
        nested,
        file.dictOf(data.dict['/Resources']) ?? own,
        [for (var k = 0; k < pdf.FPDFFormObj_CountObjects(object); k++) pdf.FPDFFormObj_GetObject(object, k)],
        inner,
        depth + 1,
      );
      if (made == null) continue;
      retire(op);
      put(op.start, op.end, '${adopt(PdfData.pack(made.code, {...data.dict, '/Resources': made.resources}))} Do');
    }

    if (edits.isEmpty) return null;
    edits.sort((a, b) => a.$1 - b.$1);
    final out = BytesBuilder();
    var at = 0;
    for (final (start, end, text) in edits) {
      if (start < at) throw const _CannotCut();
      out
        ..add(Uint8List.sublistView(code, at, start))
        ..add(text);
      at = end;
    }
    out.add(Uint8List.sublistView(code, at));
    return (code: out.takeBytes(), resources: own);
  }

  /// Text can carry a hidden reading of itself for screen readers. A covered word may still be spelled out there.
  void _silence(PdfOp op, Map<String, Object>? named, void Function(int, int, [String]) put) {
    const spoken = ['/ActualText', '/Alt', '/E'];
    final about = op.args.lastOrNull;
    if (about is Map<String, Object>) {
      if (!spoken.any(about.containsKey)) return;
      spoken.forEach(about.remove);
      put(op.start, op.end, '${op.args.first} ${latin1.decode(PlainPdf.encode(about))} ${op.name}');
    } else {
      final dict = file.dictOf(named?['$about']);
      if (dict != null) spoken.forEach(dict.remove);
    }
  }

  /// Drawings can spell words too, as outlines. Each closed shape goes if a box covers most of it. Larger ones, such as a
  /// panel behind the text, stay and are simply covered.
  void _cutPath(PdfOp paint, List<_Shape> shapes, bool clips, void Function(int, int, [String]) put) {
    final gone = <_Shape>[];
    for (final s in shapes) {
      if (s.points.isEmpty) continue;
      final box = around(s.points);
      if (!areas.any((a) => touch(a, box.inflate(0.1, 0.1))) || covered(box, areas) < 0.5) continue;
      gone.add(s);
      if (!clips) boxes.add(box);
    }
    if (gone.isEmpty) return;
    if (clips) {
      // Cutting an outline that something else is seen through would change that. A plain box says nothing.
      if (gone.any((s) => s.steps > 6)) throw const _CannotCut();
      return;
    }
    count += gone.length;
    if (gone.length == shapes.length) return put(shapes.first.start, paint.end);
    for (final s in gone) {
      put(s.start, s.end);
    }
  }

  void _cutText(List<_Show> shows, Matrix base, void Function(int, int, [String]) put) {
    for (final (i, s) in shows.indexed) {
      final address = s.object.address;
      if (!struck.contains(address) || handled.contains(address)) continue;
      final own = [
        for (final l in letters)
          if (l.object == address) l,
      ];
      final codes = _codes(s);
      final found = codes == null ? null : _match(codes, own);
      if (found == null) throw const _CannotCut();

      final gone = [for (final l in found) l != null && l.isUnder(areas)];
      for (final l in found.nonNulls) {
        if (l.isUnder(areas) && covered(l.box, areas) < 0.99) boxes.add(l.box);
      }
      // Spaces go with the letters on both sides, as do those PDFium passed over.
      for (var k = 1; k < gone.length; k++) {
        if (gone[k] || !gone[k - 1]) continue;
        var end = k;
        while (end < gone.length && !gone[end] && (found[end]?.isBlank ?? true)) {
          end++;
        }
        final between = end < gone.length && gone[end];
        while (k < end && (between || found[k] == null)) {
          gone[k++] = true;
        }
      }

      final home = Matrix.of(s.object).then(base);
      for (final (k, copy) in shows.indexed) {
        final there = Matrix.of(copy.object).then(base);
        if (k != i && !_isTwin(s, copy, home, there)) continue;
        final (dx, dy) = (there.e - home.e, there.f - home.f);
        _Point? end;
        if (k + 1 < shows.length && shows[k + 1].follows) {
          // What comes next starts where this stops, so the pen must still get there.
          final next = shows[k + 1], start = Matrix.of(next.object).then(base);
          final lead = next.parts.takeWhile((p) => p is! PdfText).fold(0.0, (sum, p) => sum + asNumber(p));
          end = (start.e - lead * next.step.$1 - dx, start.f - lead * next.step.$2 - dy);
        }
        final before = switch (copy.op) {
          PdfOp(name: "'") => 'T* ',
          PdfOp(name: '"', :final args) => '${args[0]} Tw ${args[1]} Tc T* ',
          _ => '',
        };
        put(copy.op.start, copy.op.end, before + _without(copy, codes!, gone, found, end));
        handled.add(copy.object.address);
      }
      count += gone.where((g) => g).length;
    }
  }

  /// The same words printed again a hair to the side, to look bold. PDFium only reports the letters of one.
  bool _isTwin(_Show s, _Show other, Matrix home, Matrix there) {
    final (font, same) = (s.font, other.font);
    if (handled.contains(other.object.address)) return false;
    if (font is PdfRef && same is PdfRef ? font.number != same.number : !identical(font, same)) return false;
    final reach = sqrt(s.step.$1 * s.step.$1 + s.step.$2 * s.step.$2) * 150;
    if ((there.e - home.e).abs() + (there.f - home.f).abs() > reach) return false;
    if ((s.step.$1 - other.step.$1).abs() + (s.step.$2 - other.step.$2).abs() > reach / 1e6) return false;
    List<int> all(_Show s) => [
      for (final p in s.parts)
        if (p is PdfText) ...p.bytes,
    ];
    return const ListEquality<int>().equals(all(s), all(other));
  }

  /// The character codes of [s], or null if the font mixes codes of different lengths.
  List<int>? _codes(_Show s) {
    final width = _codeLength(file.dictOf(s.font));
    if (width == null) return null;
    final codes = <int>[];
    for (final p in s.parts.whereType<PdfText>()) {
      if (p.bytes.length % width != 0) return null;
      for (var i = 0; i < p.bytes.length; i += width) {
        codes.add(width == 1 ? p.bytes[i] : p.bytes[i] << 8 | p.bytes[i + 1]);
      }
    }
    return codes;
  }

  int? _codeLength(Map<String, Object>? font) {
    if (font == null || '${file.resolve(font['/Subtype'])}' != '/Type0') return 1;
    final map = file.resolve(font['/Encoding']);
    if (map is PdfAtom) return RegExp(r'^/(Identity|Uni\w+-(UCS2|UTF16))-[HV]$').hasMatch(map.text) ? 2 : null;
    final code = map is PdfData ? file.unpack(map) : null;
    if (code == null) return null;
    final ranges = RegExp(r'begincodespacerange(.*?)endcodespacerange', dotAll: true).allMatches(latin1.decode(code));
    final lengths = {
      for (final r in ranges)
        for (final m in RegExp('<([0-9a-fA-F ]+)>').allMatches(r[1]!)) m[1]!.replaceAll(' ', '').length,
    };
    return switch (lengths.singleOrNull) {
      2 => 1,
      4 => 2,
      _ => null,
    };
  }

  /// Which letter each code draws. PDFium skips some spaces, and those are left out. Null if the two can't be matched up
  /// beyond doubt.
  List<Letter?>? _match(List<int> codes, List<Letter> own) {
    // One code can stand for several letters, such as "ffi". They share a place.
    final spots = <Letter>[];
    for (final l in own) {
      if (spots.isEmpty || (l.x - spots.last.x).abs() + (l.y - spots.last.y).abs() > 0.001) spots.add(l);
    }
    List<Letter?>? fit(bool Function(int i) skipped, List<Letter> found) {
      final out = <Letter?>[], means = <int, int>{};
      var next = 0;
      for (var i = 0; i < codes.length; i++) {
        if (skipped(i)) {
          out.add(null);
          continue;
        }
        if (next == found.length) return null;
        final l = found[next++];
        // The same code always draws the same letter, which would soon show a slip.
        if (means.putIfAbsent(codes[i], () => l.code) != l.code) return null;
        out.add(l);
      }
      return next == found.length ? out : null;
    }

    for (final found in [own, spots]) {
      if (fit((_) => false, found) case final all?) return all;
      for (final space in codes.toSet()) {
        bool isSpace(int i) => i >= 0 && i < codes.length && codes[i] == space;
        final firstWord = codes.indexWhere((c) => c != space), lastWord = codes.lastIndexWhere((c) => c != space);
        for (final (start, end) in const [(false, false), (true, false), (false, true), (true, true)]) {
          final all = fit(
            (i) => isSpace(i) && (isSpace(i - 1) || start && i < firstWord || end && i > lastWord),
            found,
          );
          if (all != null && all.contains(null)) return all;
        }
      }
    }
    return null;
  }

  /// Writes [s] again without the codes that are [gone], moving the pen over the holes so all others stay in place. The
  /// pen has to stop at [end], when that matters.
  String _without(_Show s, List<int> codes, List<bool> gone, List<Letter?> at, _Point? end) {
    final width = _codeLength(file.dictOf(s.font))! * 2, out = StringBuffer('['), kept = StringBuffer();
    void flush() {
      if (kept.isNotEmpty) out.write('<$kept>');
      kept.clear();
    }

    /// The adjustment that takes the pen from one place to another along the line.
    String jump(_Point from, _Point to) {
      final (sx, sy) = s.step;
      final x = to.$1 - from.$1, y = to.$2 - from.$2, length = sx * sx + sy * sy;
      if (length == 0) throw const _CannotCut();
      final n = (x * sx + y * sy) / length;
      // Text that runs down the page needs another kind of step.
      if ((x - n * sx).abs() + (y - n * sy).abs() > 0.5) throw const _CannotCut();
      return ' ${n.toStringAsFixed(3)} ';
    }

    _Point? hole;
    var i = 0;
    for (final p in s.parts) {
      if (p is! PdfText) {
        // Inside a hole the jump already covers this.
        if (hole == null) {
          flush();
          out.write(' $p ');
        }
        continue;
      }
      for (var k = 0; k < p.bytes.length; k += width ~/ 2, i++) {
        final here = at[i];
        if (gone[i]) {
          flush();
          hole ??= (here!.x, here.y);
          continue;
        }
        if (hole != null) {
          out.write(jump(hole, (here!.x, here.y)));
          hole = null;
        }
        kept.write(codes[i].toRadixString(16).padLeft(width, '0'));
      }
    }
    flush();
    if (hole != null && end != null) out.write(jump(hole, end));
    out.write('] TJ');
    return '$out';
  }
}
