/// Reading and changing a page's own instructions.
///
/// PDFium can change page objects too, but then writes the whole page anew, and loses gradients, patterns, soft edges and
/// letter spacing on the way. So PDFium only tells us where things are, and the instructions are changed here. Both list
/// text, pictures and nested drawings in the same order, which is how one is matched to the other.
library;

import 'dart:convert';
import 'dart:ffi';
import 'dart:math';
import 'dart:typed_data';

import 'package:collection/collection.dart';
import 'package:pdfrx_engine/pdfrx_engine.dart' show PdfRect;

import 'native.dart';
import 'plain_pdf.dart';

/// The page is put together in a way that can't be followed exactly, so nothing may be changed.
class CannotFollow extends EngineException {
  const CannotFollow() : super('This page cannot be edited. No changes were made.');
}

bool touch(PdfRect a, PdfRect b) => a.left < b.right && b.left < a.right && a.bottom < b.top && b.bottom < a.top;

/// How much of [r] the boxes cover, from 0 to 1. Boxes that overlap count twice, which only errs towards removing.
double covered(PdfRect r, List<PdfRect> areas) {
  // Lines have no area of their own, so give them a little.
  final box = r.inflate(0.1, 0.1);
  var sum = 0.0;
  for (var a in areas) {
    if (min(a.width, a.height) < 0.5) a = a.inflate(0.1, 0.1);
    if (!touch(a, box)) continue;
    sum += (min(a.right, box.right) - max(a.left, box.left)) * (min(a.top, box.top) - max(a.bottom, box.bottom));
  }
  return sum / (box.width * box.height);
}

/// Goes around what a page draws, so that anything drawn afterwards has a clean start. Pages may leave things turned or
/// scaled at their end.
({String before, String after}) bracketsFor(PlainPdf file, Map<String, Object> page) {
  var depth = 0, lowest = 0;
  try {
    for (final op in readOps(codeOf(file, page))) {
      if (op.name == 'q') depth++;
      if (op.name == 'Q') lowest = min(lowest, --depth);
    }
  } on Exception {
    // Unreadable to us is fine here. Nothing of the page's own is changed.
  }
  return (before: 'q ' * (1 - lowest), after: '\n${'Q ' * (depth - lowest + 1)}\n');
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

  /// Unicode has many kinds of space.
  late final bool isBlank = String.fromCharCode(code).trim().isEmpty;
  bool isUnder(List<PdfRect> areas) => object != 0 && !isBlank && covered(box, areas) > 0.2;

  /// Whether nothing of it can be seen when [areas] are what lies outside the page.
  bool isBeyond(List<PdfRect> areas) => object != 0 && !isBlank && covered(box, areas) > 0.95;
}

/// Whether the text object at address [object] is there to be found but not to be seen, as behind a scan.
bool isUnseenText(int object) => pdf.FPDFTextObj_GetTextRenderMode(Pointer.fromAddress(object)).value == 3;

List<Letter> lettersOf(FPDF_TEXTPAGE text) => using((a) {
  final l = a<Double>(), r = a<Double>(), b = a<Double>(), t = a<Double>();
  return [
    for (var i = 0; i < pdf.FPDFText_CountChars(text); i++)
      () {
        pdf.FPDFText_GetCharBox(text, i, l, r, b, t);
        final box = PdfRect(l.value, max(t.value, b.value), r.value, min(t.value, b.value));
        pdf.FPDFText_GetCharOrigin(text, i, l, t);
        // PDFium has a code of its own for a hyphen that ends a line, and makes up spaces where words are far apart.
        final code = pdf.FPDFText_IsHyphen(text, i) == 1 ? 0x2D : pdf.FPDFText_GetUnicode(text, i);
        return Letter(
          code,
          pdf.FPDFText_IsGenerated(text, i) == 1 ? 0 : pdf.FPDFText_GetTextObject(text, i).address,
          box,
          l.value,
          t.value,
          code >= 0x20 && code != 0xFFFE && code != 0xFFFF && pdf.FPDFText_HasUnicodeMapError(text, i) != 1,
        );
      }(),
  ];
});

/// PDFium lists letters that read from right to left in that order. The page draws them from left to right, [way].
List<Letter> _asDrawn(List<Letter> letters, PagePoint way) {
  double along(Letter l) => l.x * way.$1 + l.y * way.$2;
  // Letters drawn as one share a place, so those have to be turned around by hand.
  final out = letters.any((l) => needsShaping(l.code)) ? letters.reversed.toList() : [...letters];
  mergeSort(out, compare: (a, b) => along(a).compareTo(along(b)));
  return out;
}

/// [letters] with every line that reads from right to left the way it is drawn.
List<Letter> asDrawn(List<Letter> letters) => [
  for (final line in letters.splitBetween((a, b) => (a.y - b.y).abs() > 0.5))
    ...line.any((l) => needsShaping(l.code)) ? _asDrawn(line, (1, 0)) : line,
];

/// Scripts whose letters change with their neighbors or run right to left. We place letters one by one, which would get
/// these wrong.
bool needsShaping(int rune) =>
    rune >= 0x0590 && rune <= 0x0DFF ||
    rune >= 0x0F00 && rune <= 0x109F ||
    rune >= 0x1780 && rune <= 0x18AF ||
    rune >= 0xFB1D && rune <= 0xFDFF ||
    rune >= 0xFE70 && rune <= 0xFEFC;

/// Everything PDFium sees on [page], in drawing order.
List<FPDF_PAGEOBJECT> objectsOn(FPDF_PAGE page) => [
  for (var i = 0; i < pdf.FPDFPage_CountObjects(page); i++) pdf.FPDFPage_GetObject(page, i),
];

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
  double get size => a * d - b * c;

  /// The way back. Throws for directions that squash everything flat.
  Matrix get inverse {
    final s = size;
    if (s.abs() < 1e-9) throw const CannotFollow();
    return Matrix(d / s, -b / s, -c / s, a / s, (c * f - d * e) / s, (b * e - a * f) / s);
  }

  /// As an instruction, without its name.
  @override
  String toString() => '${[a, b, c, d].map(_fine).join(' ')} ${_fine(e)} ${_fine(f)}';
  static String _fine(double v) => v.toStringAsFixed(9).replaceFirst(RegExp(r'\.?0+$'), '');
  PdfRect box(PdfRect r) =>
      around([(r.left, r.bottom), (r.right, r.bottom), (r.right, r.top), (r.left, r.top)].map((p) => this(p.$1, p.$2)));
}

PdfRect around(Iterable<(double, double)> points) => PdfRect(
  points.map((p) => p.$1).reduce(min),
  points.map((p) => p.$2).reduce(max),
  points.map((p) => p.$1).reduce(max),
  points.map((p) => p.$2).reduce(min),
);

/// All the instructions of a page, joined up.
Uint8List codeOf(PlainPdf file, Map<String, Object> page) {
  final contents = file.resolve(page['/Contents']), code = BytesBuilder();
  for (final part in contents is List<Object> ? contents : [?contents]) {
    final data = file.resolve(part);
    if (data is! PdfData) continue;
    final plain = file.unpack(data);
    if (plain == null) throw const CannotFollow();
    code
      ..add(plain)
      ..addByte(10);
  }
  return code.takeBytes();
}

typedef PagePoint = (double, double);

/// An outline that limits what is drawn after it.
class Clip {
  Clip(this.ctm, this.code, this.box, this.isBox, this.level);
  final Matrix ctm;
  final String code;
  final PdfRect box;

  /// Whether it is a plain upright box, so [box] says it all.
  final bool isBox;
  final Level level;
}

/// The stretch of instructions between a `q` and its `Q`.
class Level {
  Level(this.ctm, this.start);

  /// Where its instructions start.
  final int start;

  /// In force again once this ends.
  final Matrix ctm;

  /// Where the instructions after it start. Null if it runs to the end of the page.
  int? end;
}

/// What the instructions have set up so far.
class Pen {
  Pen(this.ctm);
  Matrix ctm;
  Matrix text = const Matrix(1, 0, 0, 1, 0, 0);
  Object? font;

  /// What the page calls [font]. Null when it was chosen in another way.
  String? fontName;
  double size = 0, stretch = 1;

  /// Extra room after each letter, and after each space.
  double spacing = 0, wordSpacing = 0;

  /// How text is painted: 0 filled, 1 outlined, 2 both, 3 not at all, and 4 up as an edge for something else.
  int mode = 0;

  /// The instructions that chose the colors.
  String fillSpace = '', fill = '0 g', strokeSpace = '', stroke = '0 G';

  /// Settings for see-through and the like, each with the directions it was made in.
  List<(Matrix, String)> looks = const [];
  List<Clip> clips = const [];

  Pen copy() => Pen(ctm)
    ..text = text
    ..font = font
    ..fontName = fontName
    ..size = size
    ..stretch = stretch
    ..spacing = spacing
    ..wordSpacing = wordSpacing
    ..mode = mode
    ..fillSpace = fillSpace
    ..fill = fill
    ..strokeSpace = strokeSpace
    ..stroke = stroke
    ..looks = looks
    ..clips = clips;
}

/// An instruction that writes text.
class Show {
  Show(this.op, this.parts, this.pen, this.follows, this.labels);
  final PdfOp op;

  /// Strings, and the numbers that adjust the space between them.
  final List<Object> parts;
  final Pen pen;

  /// Whether it starts where the one before it stopped.
  final bool follows;

  /// The notes for screen readers it stands in.
  final List<PdfOp> labels;

  /// Where the instructions after its block of text start.
  int blockEnd = 0;
  late final FPDF_PAGEOBJECT object;

  /// How far a text adjustment of 1 moves the pen, on the page.
  late final PagePoint step = () {
    final m = pen.text.then(pen.ctm), k = -pen.size * pen.stretch / 1000;
    return (m.a * k, m.b * k);
  }();
}

/// An instruction that draws a picture or a nested drawing. [data] is null for a picture kept in the page itself.
class Drawn {
  const Drawn(this.op, this.pen, this.data);
  final PdfOp op;
  final Pen pen;
  final PdfData? data;
}

class Shape {
  Shape(this.start);
  final int start;
  int end = 0, steps = 0;
  final points = <PagePoint>[];
}

/// Shapes painted together by [op].
class Painted {
  const Painted(this.op, this.shapes, this.clips);
  final PdfOp op;
  final List<Shape> shapes;

  /// Whether they limit what comes after them, too.
  final bool clips;
}

/// The instructions of a page or of a drawing nested in it, with changes collected on the side until [finish].
class PageCode {
  PageCode(this.file, this.code, this.resources, this.base) {
    _read();
  }

  /// The instructions of [page].
  factory PageCode.of(PlainPdf file, Map<String, Object> page) => PageCode(
    file,
    codeOf(file, page),
    file.dictOf(file.inherited(page, '/Resources')) ?? const {},
    const Matrix(1, 0, 0, 1, 0, 0),
  );

  final PlainPdf file;
  final Uint8List code;
  Map<String, Object> resources;
  final Matrix base;

  final shows = <Show>[], pictures = <Drawn>[], forms = <Drawn>[], paintings = <Painted>[], labels = <PdfOp>[];

  /// PDFium's own objects for [pictures] and [forms]. Empty when they don't add up.
  List<FPDF_PAGEOBJECT> photos = const [], drawings = const [];

  /// True once every one of [shows] has its object.
  bool hasText = false;

  /// How many levels are left open at the end, and how many are closed without having been opened.
  int open = 0, unopened = 0;

  final _edits = <(int, int, List<int>)>[];

  Map<String, Object>? group(String kind) => file.dictOf(resources[kind]);

  void _read() {
    var pen = Pen(base), follows = false, clips = false, block = shows.length;
    final saved = <(Pen, Level)>[], page = Level(base, 0), notes = <PdfOp?>[];
    var shapes = <Shape>[];
    String text(PdfOp op) => latin1.decode(Uint8List.sublistView(code, op.start, op.end));

    void draw(PdfOp op, List<PagePoint> points, {bool fresh = false}) {
      if (fresh || shapes.isEmpty) shapes.add(Shape(op.start));
      shapes.last
        ..end = op.end
        ..steps += 1
        ..points.addAll([for (final (x, y) in points) pen.ctm(x, y)]);
    }

    for (final op in readOps(code)) {
      final n = op.number;
      switch (op.name) {
        case 'q':
          saved.add((pen.copy(), Level(pen.ctm, op.start)));
        case 'Q':
          if (saved.isEmpty) {
            unopened++;
          } else {
            final (before, level) = saved.removeLast();
            pen = before;
            level.end = op.end;
          }
        case 'cm':
          pen.ctm = Matrix(n(0), n(1), n(2), n(3), n(4), n(5)).then(pen.ctm);
        case 'gs':
          final look = file.dictOf(group('/ExtGState')?['${op.args.firstOrNull}']), font = file.resolve(look?['/Font']);
          pen.looks = [...pen.looks, (pen.ctm, text(op))];
          if (font is List<Object> && font.length == 2) {
            pen
              ..font = font[0]
              ..fontName = null
              ..size = asNumber(font[1]);
          }
        case 'g' || 'rg' || 'k':
          pen.fill = text(op);
        case 'G' || 'RG' || 'K':
          pen.stroke = text(op);
        case 'cs':
          pen.fill = pen.fillSpace = text(op);
        case 'CS':
          pen.stroke = pen.strokeSpace = text(op);
        case 'sc' || 'scn':
          pen.fill = '${pen.fillSpace} ${text(op)}';
        case 'SC' || 'SCN':
          pen.stroke = '${pen.strokeSpace} ${text(op)}';
        case 'BT':
          pen.text = const Matrix(1, 0, 0, 1, 0, 0);
          follows = false;
          block = shows.length;
        case 'Tm':
          pen.text = Matrix(n(0), n(1), n(2), n(3), n(4), n(5));
          follows = false;
        case 'ET':
          for (; block < shows.length; block++) {
            shows[block].blockEnd = op.end;
          }
          follows = false;
        case 'Td' || 'TD' || 'T*':
          follows = false;
        case 'Tf':
          pen
            ..font = group('/Font')?['${op.args.firstOrNull}']
            ..fontName = '${op.args.firstOrNull}'
            ..size = n(1);
        case 'Tz':
          pen.stretch = n(0) / 100;
        case 'Tc':
          pen.spacing = n(0);
        case 'Tw':
          pen.wordSpacing = n(0);
        case 'Tr':
          pen.mode = n(0).toInt();
        case 'Tj' || 'TJ' || "'" || '"':
          final last = op.args.lastOrNull, parts = last is List<Object> ? last : [?last];
          if (op.name != 'Tj' && op.name != 'TJ') follows = false;
          if (op.name == '"') {
            pen
              ..wordSpacing = n(0)
              ..spacing = n(1);
          }
          // PDFium makes nothing of empty text.
          if (parts.any((p) => p is PdfText && p.bytes.isNotEmpty)) {
            shows.add(Show(op, parts, pen.copy(), follows, notes.nonNulls.toList()));
            follows = true;
          }
        case 'BMC':
          notes.add(null);
        case 'BDC':
          labels.add(op);
          notes.add(op);
        case 'EMC':
          if (notes.isNotEmpty) notes.removeLast();
        case 'DP':
          labels.add(op);
        case 'Do':
          final data = file.resolve(group('/XObject')?['${op.args.firstOrNull}']);
          if (data is PdfData) {
            final list = '${file.resolve(data.dict['/Subtype'])}' == '/Form' ? forms : pictures;
            list.add(Drawn(op, pen.copy(), data));
          }
        case 'BI':
          pictures.add(Drawn(op, pen.copy(), null));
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
          final points = [for (final s in shapes) ...s.points], m = pen.ctm;
          if (points.isEmpty) continue;
          final straight = m.b == 0 && m.c == 0 || m.a == 0 && m.d == 0;
          final outline = latin1.decode(Uint8List.sublistView(code, shapes.first.start, op.end));
          pen.clips = [
            ...pen.clips,
            Clip(
              m,
              '$outline n',
              around(points),
              straight && shapes.length == 1 && points.length == 4 && RegExp(r'\sre\s').hasMatch(outline),
              saved.lastOrNull?.$2 ?? page,
            ),
          ];
        case 'S' || 's' || 'f' || 'F' || 'f*' || 'B' || 'B*' || 'b' || 'b*' || 'n':
          if (shapes.isNotEmpty) paintings.add(Painted(op, shapes, clips));
          shapes = [];
          clips = false;
      }
    }
    for (; block < shows.length; block++) {
      shows[block].blockEnd = code.length;
    }
    open = saved.length;
  }

  /// Matches the instructions with the [objects] PDFium made of them.
  void match(List<FPDF_PAGEOBJECT> objects) {
    List<FPDF_PAGEOBJECT> all(int type) => objects.where((o) => pdf.FPDFPageObj_GetType(o) == type).toList();
    final texts = all(FPDF_PAGEOBJ_TEXT), images = all(FPDF_PAGEOBJ_IMAGE), nested = all(FPDF_PAGEOBJ_FORM);
    if (hasText = texts.length == shows.length) {
      for (final (i, s) in shows.indexed) {
        s.object = texts[i];
      }
    }
    if (images.length == pictures.length) photos = images;
    if (nested.length == forms.length) drawings = nested;
  }

  // Changing ----------------------------------------------------------------------------------------------------------

  /// Adds [text], a whole piece of text with its own font and place, right after [show], so that it's read there too.
  void putAfter(Show show, String text) {
    var open = show.labels.length;
    for (final op in readOps(Uint8List.sublistView(code, show.op.end, show.blockEnd))) {
      if (op.name == 'BDC' || op.name == 'BMC') open++;
      if (op.name == 'EMC') open--;
      // Only where what comes next doesn't build on what came before.
      if (op.name != 'Tm' || open > 0) continue;
      final at = show.op.end + op.start;
      return put(at, at, 'ET q ${show.pen.ctm.inverse} cm $text Q BT');
    }
    put(show.blockEnd, show.blockEnd, 'q ${show.pen.ctm.inverse} cm $text Q');
  }

  /// Puts [text] in place of the instructions from [start] to [end].
  void put(int start, int end, [String text = '']) => _edits.add((start, end, latin1.encode(' $text ')));

  /// Points this page, and only this page, at something new. Returns the name it goes by.
  String adopt(Object value, {String kind = '/XObject', String prefix = '/Cut'}) {
    final known = group(kind) ?? const {};
    var n = 1;
    while (known.containsKey('$prefix$n')) {
      n++;
    }
    resources = {
      ...resources,
      kind: <String, Object>{...known, '$prefix$n': value is PdfRef ? value : file.add(value)},
    };
    return '$prefix$n';
  }

  /// What the page calls [font], which may be on other pages too.
  String nameOf(PdfRef font) {
    for (final e in (group('/Font') ?? const <String, Object>{}).entries) {
      if (e.value case PdfRef(:final number) when number == font.number) return e.key;
    }
    return adopt(font, kind: '/Font', prefix: '/Unseen');
  }

  final _after = StringBuffer();

  /// Draws [text] on top of everything, from a clean start.
  void append(String text) => _after.writeln(text);

  bool get isChanged => _edits.isNotEmpty || _after.isNotEmpty;

  /// The instructions with all changes made.
  Uint8List finish() {
    // Changes at one spot stay in the order they were made.
    final edits = [..._edits.indexed]..sort((a, b) => a.$2.$1 != b.$2.$1 ? a.$2.$1 - b.$2.$1 : a.$1 - b.$1);
    final out = BytesBuilder();
    // Pages may leave things turned or scaled at their end.
    if (_after.isNotEmpty) out.add(ascii.encode('q ' * (1 + unopened)));
    var at = 0;
    for (final (_, (start, end, text)) in edits) {
      if (start < at) throw const CannotFollow();
      out
        ..add(Uint8List.sublistView(code, at, start))
        ..add(text);
      at = end;
    }
    out.add(Uint8List.sublistView(code, at));
    if (_after.isNotEmpty) out.add(latin1.encode('\n${'Q ' * (1 + open)}\n$_after'));
    return out.takeBytes();
  }

  /// Text can carry a hidden reading of itself for screen readers. That has to go when the text does.
  void silence(PdfOp op) {
    const spoken = ['/ActualText', '/Alt', '/E'];
    final about = op.args.lastOrNull;
    if (about is Map<String, Object>) {
      if (!spoken.any(about.containsKey)) return;
      spoken.forEach(about.remove);
      put(op.start, op.end, '${op.args.first} ${latin1.decode(PlainPdf.encode(about))} ${op.name}');
    } else {
      final dict = file.dictOf(group('/Properties')?['$about']);
      if (dict != null) spoken.forEach(dict.remove);
    }
  }

  /// Whether anything is drawn by the instructions from [start] to [end].
  bool drawsBetween(int start, int end) => [
    ...shows.map((s) => s.op),
    ...pictures.map((d) => d.op),
    ...forms.map((d) => d.op),
    ...paintings.map((p) => p.op).where((op) => op.name != 'n'),
  ].any((op) => op.start >= start && op.start < end);

  // Letters -----------------------------------------------------------------------------------------------------------

  /// The letters among [letters] that show [i] writes, one for each of its codes. See [_match].
  late final _own = <int, List<Letter>>{};

  /// Whether some of the page may read from right to left. Then even a quote and a space can be listed in that order.
  bool _isMixed = false;
  List<Letter?>? lettersIn(int i, List<Letter> letters) {
    if (_own.isEmpty) {
      for (final l in letters) {
        (_own[l.object] ??= []).add(l);
      }
      _isMixed = letters.any((l) => needsShaping(l.code));
    }
    final codes = codesIn(shows[i]);
    var own = _own[shows[i].object.address] ?? const <Letter>[];
    if (_isMixed && own.length > 1) {
      // Some apps jump back over each letter to write the other way. Then there is no telling them apart.
      if (shows[i].parts.any((p) => p is! PdfText && asNumber(p) > 900)) return null;
      final (x, y) = shows[i].step;
      own = _asDrawn(own, (-x, -y));
    }
    return codes == null ? null : _match(codes, own);
  }

  /// Spaces go with the letters on both sides, as do those PDFium passed over.
  static void widen(List<bool> gone, List<Letter?> found) {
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
  }

  /// Takes the codes marked [gone] out of show [i], and out of any copy of it printed on top. Everything around them stays
  /// in place. Returns the shows it changed, and how far each is from the first.
  Map<int, PagePoint> strike(int i, List<bool> gone, List<Letter?> found, {Set<int> skip = const {}}) {
    final s = shows[i], codes = codesIn(s)!, home = Matrix.of(s.object).then(base), changed = <int, PagePoint>{};
    for (final (k, copy) in shows.indexed) {
      final there = Matrix.of(copy.object).then(base);
      if (k != i && (skip.contains(k) || !_isTwin(s, copy, home, there))) continue;
      final (dx, dy) = (there.e - home.e, there.f - home.f);
      PagePoint? end;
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
      put(copy.op.start, copy.op.end, before + _without(copy, codes, gone, found, end));
      changed[k] = (dx, dy);
    }
    return changed;
  }

  /// The same words printed again a hair to the side, to look bold. PDFium only reports the letters of one.
  bool _isTwin(Show s, Show other, Matrix home, Matrix there) {
    final (font, same) = (s.pen.font, other.pen.font);
    if (font is PdfRef && same is PdfRef ? font.number != same.number : !identical(font, same)) return false;
    final reach = sqrt(s.step.$1 * s.step.$1 + s.step.$2 * s.step.$2) * 150;
    if ((there.e - home.e).abs() + (there.f - home.f).abs() > reach) return false;
    if ((s.step.$1 - other.step.$1).abs() + (s.step.$2 - other.step.$2).abs() > reach / 1e6) return false;
    List<int> all(Show s) => [
      for (final p in s.parts)
        if (p is PdfText) ...p.bytes,
    ];
    return const ListEquality<int>().equals(all(s), all(other));
  }

  /// The character codes of [s], or null if the font mixes codes of different lengths.
  List<int>? codesIn(Show s) {
    final width = codeLength(file.dictOf(s.pen.font));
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

  /// Bytes per code.
  int? codeLength(Map<String, Object>? font) {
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
      for (final spaces in [
        for (final c in codes.toSet()) {c},
        {0x20, 0xA0},
      ]) {
        bool isSpace(int i) => i >= 0 && i < codes.length && spaces.contains(codes[i]);
        final firstWord = codes.indexWhere((c) => !spaces.contains(c));
        final lastWord = codes.lastIndexWhere((c) => !spaces.contains(c));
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
  String _without(Show s, List<int> codes, List<bool> gone, List<Letter?> at, PagePoint? end) {
    final width = codeLength(file.dictOf(s.pen.font))! * 2, out = StringBuffer('['), kept = StringBuffer();
    void flush() {
      if (kept.isNotEmpty) out.write('<$kept>');
      kept.clear();
    }

    /// The adjustment that takes the pen from one place to another along the line.
    String jump(PagePoint from, PagePoint to) {
      final (sx, sy) = s.step;
      final x = to.$1 - from.$1, y = to.$2 - from.$2, length = sx * sx + sy * sy;
      if (length == 0) throw const CannotFollow();
      final n = (x * sx + y * sy) / length;
      // Text that runs down the page needs another kind of step.
      if ((x - n * sx).abs() + (y - n * sy).abs() > 0.5) throw const CannotFollow();
      return ' ${n.toStringAsFixed(3)} ';
    }

    PagePoint? hole;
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
