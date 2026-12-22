/// Turns text into vector outlines, so words look identical in every PDF app and need no font on the reader's device.
library;

import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'markup.dart';
import 'native.dart';

/// Which characters a TrueType or OpenType file can draw, read from its `cmap` table.
class FontCoverage {
  FontCoverage._(this._ranges);

  factory FontCoverage.parse(Uint8List bytes) {
    final d = ByteData.sublistView(bytes);
    var base = 0;
    if (d.getUint32(0) == 0x74746366) base = d.getUint32(12); // Collection: use its first font.
    final tables = d.getUint16(base + 4);
    var cmap = -1;
    for (var i = 0; i < tables; i++) {
      final at = base + 12 + i * 16;
      if (d.getUint32(at) == 0x636d6170) cmap = d.getUint32(at + 8);
    }
    if (cmap < 0) return FontCoverage._(const []);
    final ranges = <(int, int)>[];
    for (var i = 0; i < d.getUint16(cmap + 2); i++) {
      final sub = cmap + d.getUint32(cmap + 4 + i * 8 + 4);
      switch (d.getUint16(sub)) {
        case 4:
          final segments = d.getUint16(sub + 6) ~/ 2;
          for (var s = 0; s < segments; s++) {
            final end = d.getUint16(sub + 14 + s * 2), start = d.getUint16(sub + 16 + segments * 2 + s * 2);
            if (start != 0xFFFF) ranges.add((start, end));
          }
        case 12:
          for (var g = 0; g < d.getUint32(sub + 12); g++) {
            ranges.add((d.getUint32(sub + 16 + g * 12), d.getUint32(sub + 20 + g * 12)));
          }
      }
    }
    return FontCoverage._(ranges);
  }

  final List<(int, int)> _ranges;
  bool has(int rune) => _ranges.any((r) => rune >= r.$1 && rune <= r.$2);
}

class LoadedFont {
  LoadedFont(this.path, this.handle, this.coverage, this.data);
  final String path;
  final FPDF_FONT handle;
  final FontCoverage coverage;
  final Pointer<Uint8> data;
  final _outlines = <int, List<(int, double, double, bool)>>{};
  final _advances = <int, double>{};

  /// Advance at size 1.
  double advance(int rune) => _advances[rune] ??= using((a) {
    final w = a<Float>();
    pdf.FPDFFont_GetGlyphWidth(handle, rune, 1000, w);
    return w.value / 1000;
  });

  /// Path segments at size 1: (type, x, y, closes).
  List<(int, double, double, bool)> outline(int rune) => _outlines[rune] ??= using((a) {
    final path = pdf.FPDFFont_GetGlyphPath(handle, rune, 1);
    if (path == nullptr) return const [];
    final x = a<Float>(), y = a<Float>();
    return [
      for (var i = 0; i < pdf.FPDFGlyphPath_CountGlyphSegments(path); i++)
        () {
          final s = pdf.FPDFGlyphPath_GetGlyphPathSegment(path, i);
          pdf.FPDFPathSegment_GetPoint(s, x, y);
          return (pdf.FPDFPathSegment_GetType(s), x.value, y.value, pdf.FPDFPathSegment_GetClose(s) != 0);
        }(),
    ];
  });
}

/// Fonts loaded on the engine isolate. They live in a scratch document, so nothing leaks into the user's file.
class FontShelf {
  FontShelf._();
  static final instance = FontShelf._();

  FPDF_DOCUMENT? _scratch;
  final _fonts = <String, LoadedFont?>{};

  LoadedFont? load(String path) => _fonts.putIfAbsent(path, () {
    final file = File(path);
    if (!file.existsSync()) return null;
    final bytes = file.readAsBytesSync();
    final FontCoverage coverage;
    try {
      coverage = FontCoverage.parse(bytes);
    } on RangeError {
      return null;
    }
    final data = malloc<Uint8>(bytes.length)..asTypedList(bytes.length).setAll(0, bytes);
    final doc = _scratch ??= pdf.FPDF_CreateNewDocument();
    final handle = pdf.FPDFText_LoadFont(doc, data, bytes.length, FPDF_FONT_TRUETYPE, 1);
    if (handle == nullptr) {
      malloc.free(data);
      return null;
    }
    return LoadedFont(path, handle, coverage, data);
  });

  /// The first font in [paths], then on the system, that can draw [rune].
  LoadedFont? covering(int rune, List<String> paths) {
    for (final p in [...paths, ...systemFontPaths]) {
      final f = load(p);
      if (f != null && f.coverage.has(rune)) return f;
    }
    return null;
  }
}

/// System fonts worth trying for scripts the bundled fonts lack.
final systemFontPaths = <String>[
  if (Platform.isAndroid)
    for (final n in [
      'NotoSansDevanagari-VF.ttf',
      'NotoSansDevanagari-Regular.otf',
      'NotoNaskhArabic-Regular.ttf',
      'NotoSansHebrew-Regular.ttf',
      'NotoSansThai-Regular.ttf',
      'NotoSansCJK-Regular.ttc',
      'NotoSansSymbols-Regular-Subsetted.ttf',
      'DroidSansFallback.ttf',
    ])
      '/system/fonts/$n',
  if (Platform.isWindows)
    for (final n in [
      'segoeui.ttf',
      'seguisym.ttf',
      'Nirmala.ttf',
      'leelawui.ttf',
      'msyh.ttc',
      'malgun.ttf',
      'msgothic.ttc',
    ])
      '${Platform.environment['WINDIR'] ?? r'C:\Windows'}\\Fonts\\$n',
];

/// The kinds of letters documents are set in. The bundled fonts match the letter widths of Arial, Times New Roman and
/// Courier New, so changed text takes the room the old text did.
enum Typeface {
  sans('Arimo'),
  serif('Tinos'),
  mono('Cousine');

  const Typeface(this.family);
  final String family;
}

/// The folder the bundled document fonts were unpacked to. Set once at start-up and sent along with each request.
class FontPaths {
  const FontPaths(this.folder);
  final String folder;

  static const sansFile = 'NotoSans-Regular.ttf', serifFile = 'NotoSerif-Regular.ttf', handFile = 'Caveat-Medium.ttf';
  static final files = [
    sansFile,
    serifFile,
    handFile,
    'NotoSans-Bold.ttf',
    for (final t in Typeface.values)
      for (final style in const ['Regular', 'Bold', 'Italic', 'BoldItalic']) '${t.family}-$style.ttf',
  ];

  String get sans => '$folder/$sansFile';
  String get serif => '$folder/$serifFile';
  String get hand => '$folder/$handFile';

  List<String> of(MarkupFont font) => switch (font) {
    MarkupFont.sans => [sans, serif],
    MarkupFont.serif => [serif, sans],
    MarkupFont.hand => [hand, sans],
  };

  /// Where to look for letters of this style, best first.
  List<String> face(Typeface type, {required bool bold, required bool italic}) => [
    '$folder/${type.family}-${switch ((bold, italic)) {
      (true, true) => 'BoldItalic',
      (true, false) => 'Bold',
      (false, true) => 'Italic',
      _ => 'Regular',
    }}.ttf',
    if (bold) '$folder/NotoSans-Bold.ttf',
    type == Typeface.serif ? serif : sans,
    sans,
  ];
}

class TextLine {
  TextLine(this.runes, this.width);
  final List<int> runes;
  final double width;
}

/// Breaks text into lines no wider than [maxWidth] and draws it as filled outlines.
class TextShaper {
  TextShaper(this.fonts, this.size);
  final List<String> fonts;
  final double size;

  static const lineHeight = 1.3;

  LoadedFont? _font(int rune) => FontShelf.instance.covering(rune, fonts);
  double _advance(int rune) => (_font(rune)?.advance(rune) ?? 0.5) * size;
  double measure(Iterable<int> runes) => runes.fold(0, (w, r) => w + _advance(r));

  List<TextLine> lay(String text, double maxWidth) {
    final lines = <TextLine>[];
    for (final paragraph in text.replaceAll('\r\n', '\n').split('\n')) {
      var line = <int>[], width = 0.0;
      // Words keep their trailing spaces so spacing survives.
      for (final word in RegExp(r'\S*\s*').allMatches(paragraph).map((m) => m[0]!).where((w) => w.isNotEmpty)) {
        final runes = word.runes.toList();
        final solid = measure(word.trimRight().runes);
        if (line.isNotEmpty && width + solid > maxWidth + 0.01) {
          lines.add(TextLine(line, measure(_trimmed(line))));
          (line, width) = (<int>[], 0.0);
        }
        for (final r in runes) {
          final w = _advance(r);
          if (line.isNotEmpty && width + w > maxWidth + 0.01 && r != 0x20) {
            lines.add(TextLine(line, measure(_trimmed(line))));
            (line, width) = (<int>[], 0.0);
          }
          line.add(r);
          width += w;
        }
      }
      lines.add(TextLine(line, measure(_trimmed(line))));
    }
    return lines;
  }

  static List<int> _trimmed(List<int> runes) {
    var n = runes.length;
    while (n > 0 && runes[n - 1] == 0x20) {
      n--;
    }
    return runes.sublist(0, n);
  }

  /// PDF path operators for one line whose baseline starts at ([x], [y]), after turning by [m].
  void draw(StringBuffer out, List<int> runes, double x, double y, Turn m) {
    var glyphs = 0;
    trace(runes, (type, points, closes) {
      final at = points.map((p) => m.point(x + p.$1, y + p.$2)).join(' ');
      out.write(switch (type) {
        FPDF_SEGMENT_MOVETO => '$at m ',
        FPDF_SEGMENT_LINETO => '$at l ',
        _ => '$at c ',
      });
      if (closes) out.write('h ');
      glyphs++;
    });
    if (glyphs > 0) out.write('f\n');
  }

  /// Walks the outlines of [runes] from the origin: moves and lines have one point, curves three.
  void trace(Iterable<int> runes, void Function(int type, List<(double, double)> points, bool closes) visit) {
    var x = 0.0;
    for (final r in runes) {
      final font = _font(r);
      if (font == null) {
        x += size * 0.5;
        continue;
      }
      var curve = <(double, double)>[];
      for (final (type, px, py, closes) in font.outline(r)) {
        final at = (x + px * size, py * size);
        if (type != FPDF_SEGMENT_BEZIERTO) {
          visit(type, [at], closes);
        } else {
          curve.add(at);
          if (curve.length < 3) continue;
          visit(type, curve, closes);
          curve = [];
        }
      }
      x += font.advance(r) * size;
    }
  }
}

/// Maps a box laid out upright into a box on a page that is shown turned.
class Turn {
  const Turn(this.box, this.quarterTurns);
  final PdfRect box;
  final int quarterTurns;

  /// Size of the upright box.
  double get width => quarterTurns.isOdd ? box.height : box.width;
  double get height => quarterTurns.isOdd ? box.width : box.height;

  /// ([x], [y]) is relative to the upright box's bottom left.
  (double, double) map(double x, double y) => switch (quarterTurns & 3) {
    // A page shown turned clockwise needs its content turned counter-clockwise to read upright.
    1 => (box.right - y, box.bottom + x),
    2 => (box.right - x, box.top - y),
    3 => (box.left + y, box.top - x),
    _ => (box.left + x, box.bottom + y),
  };

  String point(double x, double y) {
    final (a, b) = map(x, y);
    return '${num2(a)} ${num2(b)}';
  }
}

String num2(double v) {
  final s = v.toStringAsFixed(2);
  return s.endsWith('.00') ? s.substring(0, s.length - 3) : s;
}

/// Height a text box needs, for growing it as the user types.
double textBoxHeight(int lines, double size) => max(1, lines) * size * TextShaper.lineHeight + textBoxPadding * 2;
const textBoxPadding = 4.0;
