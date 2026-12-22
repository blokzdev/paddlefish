/// The fonts of a finished file: which letters each can write, how wide they are, and adding new ones.
library;

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'native.dart';
import 'plain_pdf.dart';

/// A font the document already has.
class PageFont {
  PageFont(this._file, this._dict, this._handle, this.codeLength);
  final PlainPdf _file;
  final Map<String, Object> _dict;
  final FPDF_FONT _handle;

  /// Bytes per code.
  final int codeLength;

  /// Letters seen on the page with the code that wrote them. The surest source there is.
  final seen = <String, int>{};

  bool get _isWide => '${_file.resolve(_dict['/Subtype'])}' == '/Type0';
  bool get _isDrawn => '${_file.resolve(_dict['/Subtype'])}' == '/Type3';

  late final Map<String, Object>? _inner = _isWide
      ? switch (_file.resolve(_dict['/DescendantFonts'])) {
          final List<Object> l when l.isNotEmpty => _file.dictOf(l.first),
          _ => null,
        }
      : _dict;

  late final Map<String, Object>? _about = _file.dictOf(_inner?['/FontDescriptor']);
  bool get _isEmbedded => const ['/FontFile', '/FontFile2', '/FontFile3'].any((k) => _about?[k] != null);

  /// Fonts are often cut down to the letters a document uses, which their name then shows.
  bool get _isCutDown =>
      _isEmbedded && RegExp(r'^/[A-Z]{6}\+').hasMatch('${_file.resolve(_dict['/BaseFont'] ?? _inner?['/BaseFont'])}');

  /// The code that writes [letter], or null if this font can't.
  int? codeFor(String letter) {
    if (seen[letter] case final code?) return code;
    if (_isDrawn) return null;
    final code = _named[letter] ?? (_isWide || _isCutDown ? null : _plainCodes[letter]);
    if (code == null) return null;
    if (letter == ' ') return code;
    // Even a letter on the list may have been left out of the font.
    return using((a) {
      final path = pdf.FPDFFont_GetGlyphPath(_handle, letter.runes.first, 1);
      return path == nullptr || pdf.FPDFGlyphPath_CountGlyphSegments(path) <= 0 ? null : code;
    });
  }

  /// The font's own list of what its codes mean, turned around.
  late final Map<String, int> _named = () {
    final data = _file.resolve(_dict['/ToUnicode']), code = data is PdfData ? _file.unpack(data) : null;
    final all = <String, int>{};
    if (code == null) return all;
    final text = latin1.decode(code);
    int number(String hex) => int.parse(hex.replaceAll(RegExp(r'\s'), ''), radix: 16);
    String words(String hex, [int more = 0]) {
      final h = hex.replaceAll(RegExp(r'\s'), '');
      final units = [for (var i = 0; i + 4 <= h.length; i += 4) int.parse(h.substring(i, i + 4), radix: 16)];
      if (units.isNotEmpty) units.last += more;
      return String.fromCharCodes(units);
    }

    const hex = r'<([0-9a-fA-F\s]+)>\s*';
    for (final part in RegExp('beginbfchar(.*?)endbfchar', dotAll: true).allMatches(text)) {
      for (final m in RegExp('$hex$hex').allMatches(part[1]!)) {
        all.putIfAbsent(words(m[2]!), () => number(m[1]!));
      }
    }
    for (final part in RegExp('beginbfrange(.*?)endbfrange', dotAll: true).allMatches(text)) {
      for (final m in RegExp('$hex$hex(?:$hex|\\[(.*?)\\])', dotAll: true).allMatches(part[1]!)) {
        final from = number(m[1]!), to = min(number(m[2]!), from + 0xFFFF);
        if (m[3] != null) {
          for (var c = from; c <= to; c++) {
            all.putIfAbsent(words(m[3]!, c - from), () => c);
          }
        } else {
          for (final (i, w) in RegExp(hex).allMatches(m[4] ?? '').indexed) {
            all.putIfAbsent(words(w[1]!), () => from + i);
          }
        }
      }
    }
    return all;
  }();

  /// The usual codes, for fonts that don't list their own.
  late final Map<String, int> _plainCodes = () {
    final how = _file.resolve(_dict['/Encoding']), dict = how is Map<String, Object> ? how : null;
    final base = '${dict == null ? how : _file.resolve(dict['/BaseEncoding'])}';
    final all = <String, int>{
      // The straight quotes are the only plain characters whose codes differ between the usual sets.
      for (var c = 0x20; c < 0x7F; c++)
        if (base == '/WinAnsiEncoding' || c != 0x27 && c != 0x60) String.fromCharCode(c): c,
      if (base == '/WinAnsiEncoding') ...{
        for (var c = 0xA1; c < 0x100; c++) String.fromCharCode(c): c,
        for (final (i, c) in '€\u0000‚ƒ„…†‡ˆ‰Š‹Œ\u0000Ž\u0000\u0000‘’“”•–—˜™š›œ\u0000žŸ'.split('').indexed)
          if (c != '\u0000') c: 0x80 + i,
      },
    };
    // Codes given another meaning can't be used for the usual one.
    if (_file.resolve(dict?['/Differences']) case final List<Object> changes) {
      var code = 0;
      for (final c in changes.map(_file.resolve)) {
        if ('$c' case final name when name.startsWith('/')) {
          all.removeWhere((_, v) => v == code);
          if (name.length == 2) all[name.substring(1)] = code;
          code++;
        } else {
          code = asNumber(c).toInt();
        }
      }
    }
    // Symbol fonts have meanings all their own.
    final flags = asNumber(_file.resolve(_about?['/Flags'])).toInt();
    return how == null && flags & 4 != 0 ? const <String, int>{} : all;
  }();

  /// How far the pen moves after [code], at size 1. [letter] helps when the file doesn't say.
  double width(int code, String letter) {
    if (_isWide) {
      final map = '${_file.resolve(_dict['/Encoding'])}';
      if (map == '/Identity-H') {
        return (_wide[code] ?? asNumber(_file.resolve(_inner?['/DW']) ?? const PdfAtom('1000'))) / 1000;
      }
    } else if (_file.resolve(_dict['/Widths']) case final List<Object> widths) {
      final i = code - asNumber(_file.resolve(_dict['/FirstChar'])).toInt();
      if (i >= 0 && i < widths.length) {
        final w = asNumber(_file.resolve(widths[i]));
        if (!_isDrawn) return w / 1000;
        final m = _file.resolve(_dict['/FontMatrix']);
        return w * (m is List<Object> && m.isNotEmpty ? asNumber(_file.resolve(m.first)) : 0.001);
      }
    }
    return using((a) {
      final w = a<Float>();
      return pdf.FPDFFont_GetGlyphWidth(_handle, letter.runes.first, 1000, w) == 0 ? 0.5 : w.value / 1000;
    });
  }

  late final Map<int, double> _wide = () {
    final all = <int, double>{}, list = _file.resolve(_inner?['/W']);
    if (list is! List<Object>) return all;
    final items = [for (final v in list) _file.resolve(v)];
    for (var i = 0; i + 1 < items.length;) {
      final from = asNumber(items[i]).toInt(), next = items[i + 1];
      if (next is List<Object>) {
        for (final (k, w) in next.indexed) {
          all[from + k] = asNumber(_file.resolve(w));
        }
        i += 2;
      } else if (i + 2 < items.length) {
        final w = asNumber(items[i + 2]);
        for (var c = from; c <= min(asNumber(next).toInt(), from + 0xFFFF); c++) {
          all[c] = w;
        }
        i += 3;
      } else {
        break;
      }
    }
    return all;
  }();
}

/// Adds the font at [path] to [file], cut down to [runes]. Returns the font and the code of each letter.
///
/// PDFium does the cutting and describes the font: it sets the letters in an empty document, and the font is lifted out.
(PdfRef, Map<int, String>) packFont(PlainPdf file, String path, List<int> runes, String work) {
  final source = File(path).readAsBytesSync();
  withNewDocument(
    (doc) => using((a) {
      final data = a<Uint8>(source.length)..asTypedList(source.length).setAll(0, source);
      final page = pdf.FPDFPage_New(doc, 0, 100, 100);
      final font = pdf.FPDFText_LoadFont(doc, data, source.length, FPDF_FONT_TRUETYPE, 1);
      try {
        if (font == nullptr) throw const EngineException('A font could not be added.');
        final text = pdf.FPDFPageObj_CreateTextObj(doc, font, 10);
        pdf.FPDFText_SetText(text, a.wide(String.fromCharCodes(runes)));
        pdf.FPDFPage_InsertObject(page, text);
        pdf.FPDFPage_GenerateContent(page);
      } finally {
        if (font != nullptr) pdf.FPDFFont_Close(font);
        pdf.FPDF_ClosePage(page);
      }
      saveDocument(doc, work);
    }),
  );
  final PlainPdf made;
  try {
    made = PlainPdf.parse(File(work).readAsBytesSync());
  } finally {
    File(work).deleteSync();
  }
  final page = made.dictOf(PdfRef(made.pageNumbers.single))!;
  final fonts = made.dictOf(made.dictOf(made.inherited(page, '/Resources'))?['/Font']);
  final contents = made.resolve(page['/Contents']);
  final code = BytesBuilder(), codes = <int, String>{};
  for (final part in contents is List<Object> ? contents : [?contents]) {
    if (made.resolve(part) case final PdfData data) code.add(made.unpack(data) ?? Uint8List(0));
  }
  Object? font;
  final written = StringBuffer();
  for (final op in readOps(code.takeBytes())) {
    if (op.name == 'Tf') font = fonts?['${op.args.first}'];
    if (op.name != 'Tj' && op.name != 'TJ') continue;
    for (final p in op.args.single is List<Object> ? op.args.single as List<Object> : op.args) {
      if (p is PdfText) written.write(p.bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join());
    }
  }
  final all = '$written';
  if (font == null || all.length != runes.length * 4) throw const EngineException('A font could not be added.');
  for (final (i, r) in runes.indexed) {
    codes[r] = all.substring(i * 4, i * 4 + 4);
  }
  return (file.graft(made, font) as PdfRef, codes);
}
