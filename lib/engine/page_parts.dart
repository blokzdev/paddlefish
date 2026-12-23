/// What on a page can be edited: blocks of text, and pictures.
///
/// A PDF only knows letters and where they go. This works out which of them make a line, and which lines make a paragraph.
library;

import 'dart:ffi';
import 'dart:math';

import 'package:collection/collection.dart';

import 'fonts.dart';
import 'markup.dart';
import 'native.dart';
import 'page_code.dart';
import 'page_look.dart';
import 'scan_ink.dart';

/// How text looks.
class TextLook {
  const TextLook({
    this.type = Typeface.sans,
    this.bold = false,
    this.italic = false,
    this.size = 12,
    this.color = 0x000000,
  });

  final Typeface type;
  final bool bold, italic;

  /// In points on the page.
  final double size;
  final int color;

  TextLook copyWith({Typeface? type, bool? bold, bool? italic, double? size, int? color}) => TextLook(
    type: type ?? this.type,
    bold: bold ?? this.bold,
    italic: italic ?? this.italic,
    size: size ?? this.size,
    color: color ?? this.color,
  );

  bool sameLetters(TextLook o) => type == o.type && bold == o.bold && italic == o.italic;

  @override
  bool operator ==(Object other) =>
      other is TextLook && sameLetters(other) && size == other.size && color == other.color;
  @override
  int get hashCode => Object.hash(type, bold, italic, size, color);
}

/// A line or paragraph on a page, in page space.
class TextBlock {
  const TextBlock({
    required this.index,
    required this.text,
    required this.rect,
    required this.lines,
    required this.starts,
    required this.look,
    required this.start,
    required this.angle,
    required this.pitch,
    required this.align,
    required this.canType,
    required this.length,
    this.isJustified = false,
    this.roomBefore = 0,
    this.roomAfter = 0,
    this.scan,
  });

  final int index;
  final String text;
  final PdfRect rect;
  final List<PdfRect> lines;

  /// Where in [text] each line starts.
  final List<int> starts;

  /// The look most of it has.
  final TextLook look;

  /// Where the first line starts, on its baseline, and the direction it runs: 0 is to the right, a quarter turn is up.
  final PdfPoint start;
  final double angle;

  /// From one baseline to the next.
  final double pitch;
  final MarkupAlign align;

  /// Whether we know every letter in it, and can write such letters. If not, it can still be moved and deleted.
  final bool canType;

  /// How far lines may still grow past either end of [rect]. Nothing for a paragraph, which keeps its width.
  final double roomBefore, roomAfter;

  /// Whether its spaces are stretched so that lines end at the same place, and how long all of its words would be on one
  /// line without that.
  final bool isJustified;
  final double length;

  /// Set when it is part of a picture, and only known from hidden text.
  final ScanText? scan;
}

/// A word in a picture. It runs from [start] to [end] on [line]. [box] is where the hidden text has it.
typedef ScanWord = ({String text, int line, double start, double end, PdfRect box});

/// The words of a block that is part of the picture with number [picture]. Its lines run along ([ux], [uy]), and all
/// places are in the page's own directions.
class ScanText {
  const ScanText(this.picture, this.words, this.baselines, this.ux, this.uy);
  final int picture;
  final List<ScanWord> words;
  final List<double> baselines;
  final double ux, uy;
}

/// A picture on a page. [rect] is the part that shows, in page space.
class PagePicture {
  const PagePicture({required this.index, required this.rect});
  final int index;
  final PdfRect rect;
}

class PageParts {
  const PageParts(this.texts, this.pictures);
  final List<TextBlock> texts;
  final List<PagePicture> pictures;
}

PageParts readParts(FPDF_DOCUMENT doc, int number, FontPaths fonts) => withPage(doc, number, (page) {
  final origin = PageOrigin.of(page), objects = objectsOn(page), letters = withTextPage(page, lettersOf);
  final blocks = readBlocks(page, objects, letters);
  return PageParts(
    [
      for (final (i, b) in [...blocks, ...readScan(page, objects, letters, fonts)].indexed)
        if (b.isLegible) b.describe(i, origin),
    ],
    [
      for (final (i, box) in picturesOn(objects).indexed)
        if (box != null) PagePicture(index: i, rect: origin.toPage(box)),
    ],
  );
});

/// The part of each picture that shows. Null for those with nothing to take hold of.
List<PdfRect?> picturesOn(List<FPDF_PAGEOBJECT> objects) => [
  for (final o in objects)
    if (pdf.FPDFPageObj_GetType(o) == FPDF_PAGEOBJ_IMAGE)
      () {
        var box = Matrix.of(o).box(const PdfRect(0, 1, 1, 0));
        for (final edge in _clipsOf(o)) {
          if (!touch(box, edge)) return null;
          box = overlap(box, edge);
        }
        return box.width < 3 || box.height < 3 ? null : box;
      }(),
];

PdfRect overlap(PdfRect a, PdfRect b) =>
    PdfRect(max(a.left, b.left), min(a.top, b.top), min(a.right, b.right), max(a.bottom, b.bottom));

List<PdfRect> _clipsOf(FPDF_PAGEOBJECT object) => using((a) {
  final clip = pdf.FPDFPageObj_GetClipPath(object), x = a<Float>(), y = a<Float>();
  if (clip == nullptr) return const [];
  return [
    for (var i = 0; i < pdf.FPDFClipPath_CountPaths(clip); i++)
      if (pdf.FPDFClipPath_CountPathSegments(clip, i) > 0)
        around([
          for (var k = 0; k < pdf.FPDFClipPath_CountPathSegments(clip, i); k++)
            () {
              pdf.FPDFPathSegment_GetPoint(pdf.FPDFClipPath_GetPathSegment(clip, i, k), x, y);
              return (x.value, y.value);
            }(),
        ]),
  ];
});

/// Noted in the page with text we write, so it stays one block however short its lines are.
class OwnText {
  const OwnText(this.id, this.part, this.align);
  final int id;

  /// How many line ends the writer typed before it.
  final int part;
  final MarkupAlign align;

  String get code => '/PfText <</PfId $id/PfPart $part/PfAlign ${align.index}>> BDC';

  static OwnText? of(FPDF_PAGEOBJECT o) => using((a) {
    final value = a<Int>();
    int? read(FPDF_PAGEOBJECTMARK mark, String key) =>
        pdf.FPDFPageObjMark_GetParamIntValue(mark, key.toNativeUtf8(allocator: a).cast(), value) == 1
        ? value.value
        : null;
    for (var i = 0; i < pdf.FPDFPageObj_CountMarks(o); i++) {
      final mark = pdf.FPDFPageObj_GetMark(o, i), id = read(mark, 'PfId');
      if (id == null) continue;
      final align = read(mark, 'PfAlign') ?? 0;
      return OwnText(id, read(mark, 'PfPart') ?? 0, MarkupAlign.values.elementAtOrNull(align) ?? MarkupAlign.left);
    }
    return null;
  });
}

/// How one text object is set.
class ObjectStyle {
  ObjectStyle(this.font, this.name, this.look, this.ux, this.uy, this.mirrored, this.own);
  final FPDF_FONT font;
  final String name;
  final TextLook look;

  /// The direction it runs.
  final double ux, uy;
  final bool mirrored;

  /// Null for text that came with the document.
  final OwnText? own;

  /// Null for text that isn't there to be seen, or, with [isHidden], for text that is.
  static ObjectStyle? of(FPDF_PAGEOBJECT o, {bool isHidden = false}) => using((a) {
    final mode = pdf.FPDFTextObj_GetTextRenderMode(o).value;
    // Hidden text belongs to a scan, and text used as an edge can't be drawn anew.
    if (isHidden ? mode != 3 : mode < 0 || mode > 2) return null;
    final m = Matrix.of(o), along = sqrt(m.a * m.a + m.b * m.b);
    if (along == 0 || m.size.abs() < 1e-9) return null;
    final v = a<Float>();
    pdf.FPDFTextObj_GetFontSize(o, v);
    final font = pdf.FPDFTextObj_GetFont(o);
    final size = v.value.abs() * m.size.abs() / along;
    final r = a<UnsignedInt>(), g = a<UnsignedInt>(), b = a<UnsignedInt>(), alpha = a<UnsignedInt>();
    (mode == 1 ? pdf.FPDFPageObj_GetStrokeColor : pdf.FPDFPageObj_GetFillColor)(o, r, g, b, alpha);

    String read(int Function(FPDF_FONT, Pointer<Char>, int) get) {
      final length = get(font, nullptr, 0);
      if (length <= 1) return '';
      final text = a<Char>(length);
      get(font, text, length);
      return text.cast<Utf8>().toDartString(length: length - 1);
    }

    var name = '';
    try {
      name = read(pdf.FPDFFont_GetBaseFontName);
    } on FormatException {
      // Not a name we can read. The font's own flags will do.
    }
    final flags = pdf.FPDFFont_GetFlags(font), plain = name.toLowerCase();
    final slant = a<Int>();
    final slanted = pdf.FPDFFont_GetItalicAngle(font, slant) != 0 && slant.value != 0;
    bool like(String pattern) => RegExp(pattern).hasMatch(plain);
    // The name of the font means more than its flags, which many apps get wrong.
    final type = like('courier|mono|consol|cousine|typewriter|cmtt')
        ? Typeface.mono
        : like('arimo|sans|arial|helvet|calibri|verdana|tahoma|segoe|roboto|gothic|carlito|aptos|inter')
        ? Typeface.sans
        : like('tinos|serif|times|roman|georgia|garamond|cambria|palatino|bookman|minion|century|caladea|cmr|lmr')
        ? Typeface.serif
        : flags > 0 && flags & 1 != 0
        ? Typeface.mono
        : flags > 0 && flags & 2 != 0
        ? Typeface.serif
        : Typeface.sans;
    return ObjectStyle(
      font,
      name,
      TextLook(
        type: type,
        bold: like(r'bold|black|heavy|semibold|demi(?!light)|cmbx') || flags > 0 && flags & (1 << 18) != 0,
        italic: like('italic|oblique|slanted|cmti') || slanted,
        size: (size * 100).round() / 100,
        color: (r.value & 255) << 16 | (g.value & 255) << 8 | b.value & 255,
      ),
      m.a / along,
      m.b / along,
      m.size < 0,
      OwnText.of(o),
    );
  });
}

/// One or more letters drawn as one, a word in a scan, or an empty stretch between two words.
class Sign {
  Sign(this.letter, this.text, this.u, this.v, this.end);

  /// Null for an empty stretch, which has nothing drawn in it.
  final Letter? letter;
  String text;

  /// Where it starts and ends along the line, and how high it sits.
  final double u, v, end;

  bool get isBlank => text.trim().isEmpty;
}

class _ScanSign extends Sign {
  _ScanSign(Letter? letter, String text, double u, double end, this.box, {this.isLoose = false})
    : super(letter, text, u, 0, end);

  /// Whether the file has no space before it, only a gap. Some scanners write the last letter of a word by itself, too far
  /// from the others.
  final bool isLoose;

  /// Where the hidden text has the word.
  final PdfRect box;
}

class _Line {
  _Line(this.style, this.v);

  /// How most of it looks. A line may start with a small raised number or a blank of another size.
  ObjectStyle style;
  final signs = <Sign>[];

  /// Its baseline.
  double v;
  double left = double.infinity, right = double.negativeInfinity;

  void add(Sign s) {
    signs.add(s);
    if (s.isBlank) return;
    left = min(left, s.u);
    right = max(right, s.end);
  }

  String get text => signs.map((s) => s.text).join();

  /// How wide its first word is.
  double get firstWord {
    final space = signs.indexWhere((s) => s.isBlank);
    return (space <= 0 ? right : signs[space - 1].end) - left;
  }

  /// How far its words are apart.
  List<double> get gaps {
    final gaps = <double>[];
    double? end;
    var isNew = false;
    for (final s in signs) {
      if (s.isBlank) {
        isNew = true;
        continue;
      }
      if (isNew && end != null) gaps.add(s.u - end);
      isNew = false;
      end = s.end;
    }
    return gaps;
  }

  /// The names of the fonts in it.
  final fonts = <String>{};

  void settle(Map<int, ObjectStyle> styles) {
    final widths = <TextLook, (ObjectStyle, double)>{};
    for (final s in signs) {
      if (s.isBlank || s.letter == null) continue;
      final own = styles[s.letter!.object]!;
      widths.update(own.look, (w) => (w.$1, w.$2 + s.end - s.u), ifAbsent: () => (own, s.end - s.u));
    }
    if (widths.isNotEmpty) style = widths.values.reduce((a, b) => b.$2 > a.$2 ? b : a).$1;
  }
}

/// Lines that belong together, in directions of their own: u runs along the lines, v up from them.
class Block {
  Block(this._lines, this._styles);
  final List<_Line> _lines;
  final Map<int, ObjectStyle> _styles;

  ObjectStyle get _main => _lines.first.style;
  double get ux => _main.ux;
  double get uy => _main.uy;
  int get length => _lines.length;
  List<Sign> signsOf(int line) => _lines[line].signs;
  double baseline(int line) => _lines[line].v;
  double left(int line) => _lines[line].left;
  double get right => _lines.map((l) => l.right).reduce(max);

  /// Where the line that starts furthest back does.
  double get lowest => _lines.map((l) => l.left).reduce(min);

  /// The look of the object that draws [s].
  ObjectStyle styleOf(Sign s) => _styles[s.letter!.object]!;

  /// The look most of it has.
  late final TextLook look = () {
    final counts = <TextLook, int>{};
    for (final s in _lines.expand((l) => l.signs)) {
      if (s.letter != null && !s.isBlank) counts.update(styleOf(s).look, (n) => n + 1, ifAbsent: () => 1);
    }
    return counts.entries.reduce((a, b) => b.value > a.value ? b : a).key;
  }();

  late final double pitch = length < 2 ? look.size * 1.2 : (_lines.first.v - _lines.last.v) / (length - 1 + emptyLines);

  /// Lines with nothing on them, between those with letters.
  int get emptyLines => [for (var i = 0; i < length; i++) max(0, breaksAfter(i) - 1)].sum;

  MarkupAlign align = MarkupAlign.left;

  /// How far its lines may run, from where to where.
  late (double, double) room = (lowest, right);

  /// The picture it is part of, if it is only known from hidden text.
  int? picture;

  /// Whether its lines only end where someone ended them, so that they say nothing about its width.
  late final bool isLoose = length == 1 || [for (var i = 0; i + 1 < length; i++) breaksAfter(i)].every((n) => n > 0);

  /// Whether spaces are stretched so that lines end at the same place.
  late final bool isJustified = () {
    if (length < 3 || align != MarkupAlign.left) return false;
    return _lines.take(length - 1).every((l) => right - l.right < look.size * 0.15);
  }();

  /// How long all of its words would be on one line, with none of the spaces stretched.
  double get _length {
    // The last line of a stretched paragraph is the one that shows how wide its spaces really are.
    final gaps = _lines.last.gaps..sort();
    final space = gaps.isEmpty ? look.size * 0.26 : gaps[gaps.length ~/ 2];
    var length = 0.0;
    for (final (i, line) in _lines.indexed) {
      length += line.right - line.left;
      if (joinAfter(i) == ' ') length += space;
      if (isJustified) length += line.gaps.map((gap) => space - gap).sum;
    }
    return length;
  }

  /// Whether a hyphen at the end of [line] holds two parts of a word together.
  bool isSplit(int line) =>
      RegExp(r'\p{L}[-\u00AD\u2010]\s*$', unicode: true).hasMatch(_lines[line].text) &&
      line + 1 < length &&
      RegExp(r'^\p{Ll}', unicode: true).hasMatch(_lines[line + 1].text);

  /// How many line ends were typed after [line].
  int breaksAfter(int line) =>
      line + 1 < length ? (_lines[line + 1].style.own?.part ?? 0) - (_lines[line].style.own?.part ?? 0) : 0;

  /// What joins [line] to the next.
  String joinAfter(int line) => line + 1 == length
      ? ''
      : breaksAfter(line) > 0
      ? '\n' * breaksAfter(line)
      : isSplit(line)
      ? ''
      : ' ';

  String get text => [for (var i = 0; i < length; i++) _lines[i].text + joinAfter(i)].join();

  bool get canType =>
      !_main.mirrored &&
      _lines.expand((l) => l.signs).every((s) => (s.letter?.readable ?? true) && !s.text.runes.any(needsShaping));

  /// Some fonts hold patterns or shapes to draw with, not letters.
  bool get isLegible =>
      _lines.expand((l) => l.signs).any((s) => s.letter != null && !s.isBlank && s.letter!.code >= 0x20);

  (double, double) place(double u, double v) => (u * ux - v * uy, u * uy + v * ux);

  PdfRect box(double left, double right, double bottom, double top) =>
      around([place(left, bottom), place(right, bottom), place(right, top), place(left, top)]);

  /// The box of one line, tall enough for any letter.
  PdfRect boxOf(int i) {
    final l = _lines[i], size = l.style.look.size;
    return box(l.left, l.right, l.v - size * 0.22, l.v + size * 0.78);
  }

  PdfRect get area => [for (var i = 0; i < length; i++) boxOf(i)].reduce((a, b) => a.merge(b));

  TextBlock describe(int index, PageOrigin origin) {
    final (x, y) = place(_lines.first.left, _lines.first.v);
    final starts = [0];
    for (var i = 0; i + 1 < length; i++) {
      starts.add(starts.last + _lines[i].text.length + joinAfter(i).length);
    }
    return TextBlock(
      index: index,
      text: text,
      rect: origin.toPage(area),
      lines: [for (var i = 0; i < length; i++) origin.toPage(boxOf(i))],
      starts: starts,
      look: look,
      start: PdfPoint(x - origin.x, y - origin.y),
      angle: atan2(uy, ux),
      pitch: pitch,
      align: align,
      canType: canType,
      length: _length,
      isJustified: isJustified,
      roomBefore: lowest - room.$1,
      roomAfter: room.$2 - right,
      scan: switch (picture) {
        final picture? => ScanText(
          picture,
          [
            for (final (i, l) in _lines.indexed)
              for (final s in l.signs)
                if (s case _ScanSign(:final box)) (text: s.text, line: i, start: s.u, end: s.end, box: box),
          ],
          [for (final l in _lines) l.v],
          ux,
          uy,
        ),
        null => null,
      },
    );
  }
}

/// Finds the blocks among [letters]. The same page always gives the same blocks in the same order.
List<Block> readBlocks(FPDF_PAGE page, List<FPDF_PAGEOBJECT> objects, List<Letter> letters) {
  final styles = <int, ObjectStyle>{};
  for (final o in objects) {
    if (pdf.FPDFPageObj_GetType(o) == FPDF_PAGEOBJ_TEXT) {
      final style = ObjectStyle.of(o);
      if (style != null) styles[o.address] = style;
    }
  }
  return _group(_mend(_readLines(asDrawn(letters), styles), styles), styles, PageOrigin.of(page));
}

/// Finds the text in the pictures of a page. Hidden text says what it reads and about where it is, and the picture itself
/// how it looks.
List<Block> readScan(FPDF_PAGE page, List<FPDF_PAGEOBJECT> objects, List<Letter> letters, FontPaths fonts) {
  final hidden = <int, ObjectStyle>{}, pictures = picturesOn(objects);
  for (final o in objects) {
    if (pdf.FPDFPageObj_GetType(o) != FPDF_PAGEOBJ_TEXT) continue;
    if (ObjectStyle.of(o, isHidden: true) case final style?) hidden[o.address] = style;
  }
  if (hidden.isEmpty || pictures.nonNulls.isEmpty) return const [];

  // Where the words are, and which picture shows them. Some scans come in layers, which can't be changed one by one.
  final lines = <({ObjectStyle style, List<_ScanSign> words, double low, double high, int picture})>[];
  for (final l in _mend(_readLines(asDrawn(letters), hidden), hidden)) {
    final style = l.style, words = <_ScanSign>[];
    var isSpaced = true;
    for (final signs in l.signs.splitBefore((s) => s.isBlank)) {
      if (signs.first.isBlank && (signs.first.letter?.object ?? 0) != 0) isSpaced = true;
      final own = [
        for (final s in signs)
          if (!s.isBlank) s,
      ];
      if (own.isEmpty) continue;
      final box = own.map((s) => s.letter!.box).reduce((a, b) => a.merge(b));
      final odd = own.where((s) => !s.letter!.readable).firstOrNull ?? own.first;
      final text = own.map((s) => s.text).join(), end = own.map((s) => s.end).max;
      words.add(_ScanSign(odd.letter, text, own.first.u, end, box, isLoose: !isSpaced));
      isSpaced = false;
    }
    if (words.isEmpty) continue;
    final box = words.map((w) => w.box).reduce((a, b) => a.merge(b));
    final under = [
      for (final (i, p) in pictures.indexed)
        // Hidden text can be wider than what is seen, and run on past the edge of the paper.
        if (p != null && covered(box, [p]) > 0.6) i,
    ];
    if (under.length != 1) continue;
    final (low, high) = _reachOf([
      for (final s in l.signs)
        if (s.letter case final letter?) letter.box,
    ], style);
    lines.add((style: style, words: words, low: low, high: high, picture: under.single));
  }
  if (lines.isEmpty) return const [];
  // A line may come in pieces.
  lines.sortBy((l) => l.words.first.u);
  for (var i = 0; i < lines.length; i++) {
    for (var j = i + 1; j < lines.length; j++) {
      final a = lines[i], b = lines[j], tall = min(a.high - a.low, b.high - b.low);
      final gap = b.words.first.u - a.words.last.end, shared = min(a.high, b.high) - max(a.low, b.low);
      final isOne = a.picture == b.picture && (a.style.ux - b.style.ux).abs() + (a.style.uy - b.style.uy).abs() < 0.01;
      if (!isOne || shared < tall * 0.6 || gap < -tall * 0.5 || gap > tall * 0.8) continue;
      lines[i] = (
        style: a.style,
        words: [...a.words, ...b.words],
        low: min(a.low, b.low),
        high: max(a.high, b.high),
        picture: a.picture,
      );
      lines.removeAt(j);
      j = i;
    }
  }

  final origin = PageOrigin.of(page), scale = min(200 / 72, 2400 / max(origin.width, origin.height));
  final looks = lookAtInk(drawSeen(page, scale), scale, origin, [
    for (final l in lines)
      InkLine(
        [for (final w in l.words) (text: w.text, start: w.u, end: w.end)],
        l.style.ux,
        l.style.uy,
        l.low - (l.high - l.low) * 0.15,
        l.high + (l.high - l.low) * 0.15,
      ),
  ], fonts);
  final found = [
    for (final (i, l) in lines.indexed)
      if (looks[i] case final seen?) (line: l, seen: seen, length: l.words.map((w) => w.text.length).sum),
  ];
  final styles = <int, ObjectStyle>{}, byPicture = <int, List<_Line>>{};
  for (final (:line, :seen, length: _) in found) {
    // No two lines of a scan look exactly the same, though they did when they were written.
    final kin = found.where((o) => o.seen.look.sameLetters(seen.look)).where((o) {
      int part(TextLook l, int shift) => l.color >> shift & 255;
      return (o.seen.look.size / seen.look.size - 1).abs() < 0.07 &&
          [16, 8, 0].every((s) => (part(o.seen.look, s) - part(seen.look, s)).abs() < 48);
    }).toList();
    double mean(double Function(TextLook look) of) =>
        kin.map((o) => of(o.seen.look) * o.length).sum / kin.map((o) => o.length).sum;
    int color(int shift) => mean((l) => (l.color >> shift & 255).toDouble()).round() << shift;
    final look = seen.look.copyWith(
      size: (mean((l) => l.size) * 10).round() / 10,
      color: color(16) | color(8) | color(0),
    );
    final was = line.style;
    final style = ObjectStyle(was.font, look.type.name, look, seen.ux, seen.uy, was.mirrored, null);
    final out = _Line(style, seen.baseline)..fonts.add('$look'), words = <_ScanSign>[];
    for (final (i, w) in line.words.indexed) {
      final (text: _, :start, :end) = seen.words[i];
      styles[w.letter!.object] = style;
      // Without a gap in the ink either, it is one word.
      final before = words.lastOrNull;
      if (before != null && w.isLoose && (start - before.end).abs() < look.size * 0.16) {
        final letter = before.letter!.readable ? w.letter : before.letter;
        words.last = _ScanSign(letter, before.text + w.text, before.u, end, before.box.merge(w.box));
      } else {
        words.add(_ScanSign(w.letter, w.text, start, end, w.box));
      }
    }
    for (final (i, w) in words.indexed) {
      if (i > 0) out.add(Sign(null, ' ', out.right, seen.baseline, w.u));
      out.add(w);
    }
    (byPicture[line.picture] ??= []).add(out);
  }
  return [
    for (final MapEntry(key: picture, value: lines) in byPicture.entries)
      for (final b in _group(lines, styles, origin)) b..picture = picture,
  ];
}

/// How low and how high letters reach that run along [style]. [boxes] are upright, and so a little too big for a slanted line.
(double, double) _reachOf(List<PdfRect> boxes, ObjectStyle style) {
  final c = style.ux.abs(), s = style.uy.abs(), square = c * c - s * s, reach = <(double, double)>[];
  for (final b in boxes) {
    final height = square.abs() > 0.3 ? (b.height * c - b.width * s) / square : min(b.width, b.height);
    final middle = (b.top + b.bottom) / 2 * style.ux - (b.left + b.right) / 2 * style.uy;
    reach.add((middle - height / 2, middle + height / 2));
  }
  double usual(Iterable<double> all) => all.sorted((a, b) => a.compareTo(b))[boxes.length ~/ 2];
  return (usual(reach.map((r) => r.$1)), usual(reach.map((r) => r.$2)));
}

/// Puts [lines] together that belong together.
List<Block> _group(List<_Line> lines, Map<int, ObjectStyle> styles, PageOrigin sheet) {
  // From the top down, whatever order the page draws them in.
  lines.sort((a, b) => a.v != b.v ? b.v.compareTo(a.v) : a.left.compareTo(b.left));
  final groups = <List<_Line>>[];
  for (final l in lines) {
    final home = groups.reversed.where((g) => _continues(g, l)).firstOrNull;
    home == null ? groups.add([l]) : home.add(l);
  }
  final blocks = <Block>[];
  for (final g in groups) {
    // Two lines alone say little about how wide the column is, so they need to be long to count as one paragraph.
    final isPair =
        g.length == 2 &&
        g.first.style.own == null &&
        g.map((l) => l.right - l.left).reduce(max) < 22 * g.first.style.look.size;
    blocks.addAll([
      for (final lines in isPair || _isList(g, lines) ? g.map((l) => [l]) : [g]) Block(lines, styles),
    ]);
  }
  for (final b in blocks) {
    final paper = sheet.along(b.ux, b.uy);
    b.align = _alignOf(b, lines, paper);
    if (b.isLoose) b.room = _roomFor(b, blocks, paper);
  }
  return blocks;
}

/// Whether [lines] each say something of their own, such as the dates of a calendar. All of them start like a sentence,
/// although the first word of each would have fit on the line above.
bool _isList(List<_Line> lines, List<_Line> all) {
  if (lines.length < 2 || lines.first.style.own != null) return false;
  if (!lines.every((l) => RegExp(r'^[\p{Lu}\p{N}\p{S}\p{Po}\p{Pd}(]', unicode: true).hasMatch(l.text))) return false;
  final size = lines.first.style.look.size, left = lines.last.left;
  // How far other lines of the same kind run that start at the same place.
  final edge = all
      .where((l) => !lines.contains(l) && l.style.ux == lines.first.style.ux && (l.left - left).abs() < size * 0.12)
      .where((l) => (l.style.look.size - size).abs() < size * 0.03)
      .map((l) => l.right)
      .fold(0.0, max);
  for (var i = 0; i + 1 < lines.length; i++) {
    if (lines[i].right + size * 0.2 + lines[i + 1].firstWord > edge - size * 0.2) return false;
  }
  return true;
}

/// How far the lines of a block with no width of its own may run: as far as the paragraph it lines up with, or else to a
/// little margin at the edge of the paper. Not into what stands beside it either.
(double, double) _roomFor(Block b, List<Block> all, (double, double) paper) {
  var low = paper.$1 + 24, high = paper.$2 - 24;
  final size = b.look.size, middle = (b.lowest + b.right) / 2;
  final near = all
      .where((o) => o != b && !o.isLoose && o.ux == b.ux && o.uy == b.uy)
      .where(
        (o) => switch (b.align) {
          MarkupAlign.left => (o.left(1) - b.lowest).abs() < size * 0.12,
          MarkupAlign.center => ((o.lowest + o.right) / 2 - middle).abs() < size * 0.12,
          MarkupAlign.right => (o.right - b.right).abs() < size * 0.12,
        },
      )
      .sortedBy((o) => (o.baseline(0) - b.baseline(0)).abs())
      .firstOrNull;
  if (near != null) (low, high) = (near.lowest, near.right);
  for (final o in all) {
    if (o == b || o.ux != b.ux || o.uy != b.uy) continue;
    if (o.baseline(0) < b.baseline(b.length - 1) - size * 0.5) continue;
    if (o.baseline(o.length - 1) > b.baseline(0) + size * 0.5) continue;
    if (o.lowest > b.right) high = min(high, o.lowest - size * 0.7);
    if (o.right < b.lowest) low = max(low, o.right + size * 0.7);
  }
  (low, high) = (min(low, b.lowest), max(high, b.right));
  if (b.align == MarkupAlign.left) return (b.lowest, high);
  if (b.align == MarkupAlign.right) return (low, b.right);
  final reach = min(middle - low, high - middle);
  return (middle - reach, middle + reach);
}

List<_Line> _readLines(List<Letter> letters, Map<int, ObjectStyle> styles) {
  final lines = <_Line>[];
  _Line? line;
  Letter? last;
  var lastEnd = 0.0, lastV = 0.0, gap = false;
  for (final l in letters) {
    if (l.code == 10 || l.code == 13) continue;
    if (l.object == 0) {
      gap = true;
      continue;
    }
    final style = styles[l.object];
    if (style == null) {
      line = null;
      continue;
    }
    // Letters drawn as one, such as "ffi", share a place.
    if (line != null && last!.object == l.object && (last.x - l.x).abs() + (last.y - l.y).abs() < 0.001) {
      line.signs.last.text += String.fromCharCode(l.code);
      continue;
    }
    final size = style.look.size, u = l.x * style.ux + l.y * style.uy, v = l.y * style.ux - l.x * style.uy;
    final corners = [
      (l.box.left, l.box.bottom),
      (l.box.right, l.box.top),
      (l.box.left, l.box.top),
      (l.box.right, l.box.bottom),
    ];
    final end = l.isBlank ? u : corners.map((p) => p.$1 * style.ux + p.$2 * style.uy).reduce(max);
    final sign = Sign(l, l.isBlank ? ' ' : String.fromCharCode(l.code), u, v, end);
    final joins =
        line != null &&
        line.style.own?.id == style.own?.id &&
        (line.style.ux - style.ux).abs() + (line.style.uy - style.uy).abs() < 0.01 &&
        (v - lastV).abs() < 0.5 * max(size, line.style.look.size) &&
        u - lastEnd > -0.5 * size &&
        u - lastEnd < 1.2 * size;
    if (!joins) {
      if (l.isBlank) continue;
      lines.add(line = _Line(style, v));
    } else if (gap && !l.isBlank && !line.signs.last.isBlank) {
      line.add(Sign(null, ' ', lastEnd, v, u));
    }
    line
      ..add(sign)
      ..fonts.add(style.name);
    gap = false;
    last = l;
    if (!l.isBlank) lastEnd = end;
    lastV = v;
  }
  for (final l in lines) {
    while (l.signs.last.isBlank) {
      l.signs.removeLast();
    }
    // A small raised number may come first. The baseline is that of the largest letters.
    final tallest = l.signs
        .where((s) => s.letter != null)
        .reduce((a, b) => styles[b.letter!.object]!.look.size > styles[a.letter!.object]!.look.size * 1.05 ? b : a);
    l.v = tallest.v;
    l.settle(styles);
  }
  return lines;
}

/// Joins pieces of one line that the page draws at different times.
List<_Line> _mend(List<_Line> lines, Map<int, ObjectStyle> styles) {
  final out = <_Line>[];
  for (final l in lines) {
    final size = l.style.look.size;
    _Line? home;
    for (final o in out.reversed.take(40)) {
      if ((o.style.ux - l.style.ux).abs() + (o.style.uy - l.style.uy).abs() > 0.01) continue;
      if ((o.v - l.v).abs() > 0.05 * size || o.style.own?.id != l.style.own?.id) continue;
      final gap = l.left - o.right;
      if (gap > -0.1 * size && gap < 0.8 * size) {
        home = o;
        break;
      }
    }
    if (home == null) {
      out.add(l);
      continue;
    }
    if (l.left - home.right > 0.15 * size) home.add(Sign(null, ' ', home.right, l.v, l.left));
    l.signs.forEach(home.add);
    home.fonts.addAll(l.fonts);
    home.settle(styles);
  }
  return out;
}

/// Whether [next] carries on the paragraph in [lines].
bool _continues(List<_Line> lines, _Line next) {
  final last = lines.last, size = last.style.look.size, main = last.style;
  if (main.own != null || next.style.own != null) return main.own?.id == next.style.own?.id;
  if ((main.ux - next.style.ux).abs() + (main.uy - next.style.uy).abs() > 0.01) return false;
  if ((next.style.look.size - size).abs() > size * 0.03 || next.style.look.color != main.look.color) return false;
  if (!next.fonts.any(last.fonts.contains)) return false;
  final pitch = last.v - next.v;
  if (pitch < size * 0.8 || pitch > size * 2) return false;
  // Lines of a scan aren't measured as well as those of a page that says where they are.
  final give = next.signs.first is _ScanSign ? 2 : 1;
  final usual = lines.length > 1 ? (lines.first.v - last.v) / (lines.length - 1) : pitch;
  if ((usual - pitch).abs() > size * 0.12 * give) return false;

  // Short lines are more likely a list, a table or an address.
  final right = [...lines, next].map((l) => l.right).reduce(max),
      left = [...lines, next].map((l) => l.left).reduce(min);
  if (right - left < size * 14) return false;

  // A paragraph goes on to the next line when the next word doesn't fit, so there can't have been room for it.
  final edge = lines.length == 1 ? max(last.right, next.right) : lines.map((l) => l.right).reduce(max);
  if (last.right + size * 0.2 + next.firstWord < edge - size * 0.2) return false;
  if (next.right > edge + size * 0.6) return false;

  final body = lines.length > 1 ? lines[1].left : null, center = (last.left + last.right) / 2;
  if (body != null && (next.left - body).abs() < size * 0.15 * give) return true;
  if (((next.left + next.right) / 2 - center).abs() < size * 0.3 && (next.left - last.left).abs() > size * 0.3) {
    return true;
  }
  // The first line may be indented, or stick out for a bullet or number.
  if (body == null) return (next.left - last.left).abs() < size * 3;
  return false;
}

/// Which edge to hold on to when a line grows: the one it shares with most others.
MarkupAlign _alignOf(Block b, List<_Line> lines, (double, double) paper) {
  final first = b._lines.first, size = first.style.look.size, near = size * 0.12;
  if (first.style.own case final own?) return own.align;
  double center(_Line l) => (l.left + l.right) / 2;
  final own = b._lines.toSet();
  final others = own.length > 1
      ? [...own.skip(1)]
      : lines.where((l) => !own.contains(l) && l.style.ux == b.ux && l.style.uy == b.uy).toList();
  int shared(double Function(_Line) edge) => others.where((l) => (edge(l) - edge(first)).abs() < near).length;
  final left = shared((l) => l.left), right = shared((l) => l.right), middle = shared(center);
  if (own.length > 1) return middle == others.length && left == 0 ? MarkupAlign.center : MarkupAlign.left;
  // Prices with as many digits as each other start at the same place too, but more of them end there.
  if (right > left && right >= middle) return MarkupAlign.right;
  if (middle > left) return MarkupAlign.center;
  if (left > 0) return MarkupAlign.left;
  // On its own, it may stand in the middle of the page, or in the corner at its right.
  final half = (paper.$1 + paper.$2) / 2;
  if ((center(first) - half).abs() < near) return MarkupAlign.center;
  final isLast = others.every((l) => l.right <= first.right + near);
  return first.left > half && isLast ? MarkupAlign.right : MarkupAlign.left;
}
