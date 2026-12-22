/// Making scans searchable: drawing pages for a text reader, and putting what it saw behind the picture as unseen text.
library;

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:collection/collection.dart';
import 'package:pdfrx_engine/pdfrx_engine.dart' show PdfRect;

import 'fonts.dart' show Turn;
import 'native.dart';
import 'page_code.dart';
import 'page_look.dart';
import 'plain_pdf.dart';

/// A page as a gray picture, one byte a pixel, turned as the reader sees it and then [turns] quarters more.
class ScanPicture {
  const ScanPicture(this.page, this.pixels, this.width, this.height, this.turns);
  final int page, width, height, turns;
  final Uint8List pixels;
}

/// One word in a picture. [corners] are x and y in pixels, clockwise from where the word's top starts.
class SeenWord {
  const SeenWord(this.text, this.line, this.corners);
  final String text;

  /// Words with the same number stand on one line.
  final int line;
  final List<double> corners;
}

/// What was read in a [ScanPicture].
class PageReading {
  PageReading(ScanPicture picture, this.words)
    : page = picture.page,
      width = picture.width,
      height = picture.height,
      turns = picture.turns;
  final int page, width, height, turns;
  final List<SeenWord> words;
}

/// Whether [page] shows words that aren't there as text: a picture of a page, or letters drawn as shapes.
bool looksScanned(FPDF_PAGE page) {
  final objects = objectsOn(page);
  if (objects.isEmpty) return false;
  final letters = withTextPage(page, lettersOf).where((l) => !l.isBlank && l.object != 0).length;
  if (letters == 0) return true;
  // A scan may have a page number or a stamp added as real text.
  if (letters > 100) return false;
  final origin = PageOrigin.of(page), all = origin.width * origin.height;
  final whole = PdfRect(origin.x, origin.y + origin.height, origin.x + origin.width, origin.y);
  return using((a) {
    final l = a<Float>(), b = a<Float>(), r = a<Float>(), t = a<Float>();
    return objects.any((o) {
      if (!const {FPDF_PAGEOBJ_IMAGE, FPDF_PAGEOBJ_FORM}.contains(pdf.FPDFPageObj_GetType(o))) return false;
      if (pdf.FPDFPageObj_GetBounds(o, l, b, r, t) == 0) return false;
      final box = PdfRect(l.value, t.value, r.value, b.value);
      if (!touch(box, whole)) return false;
      final w = min(box.right, whole.right) - max(box.left, whole.left);
      return w * (min(box.top, whole.top) - max(box.bottom, whole.bottom)) > all * 0.4;
    });
  });
}

/// Draws page [number] at 300 dots per inch, or as sharp as a reader needs.
ScanPicture drawForReading(FPDF_DOCUMENT doc, int number, {int turns = 0}) => withPage(doc, number, (page) {
  final all = pdf.FPDFPage_GetRotation(page) + turns, origin = PageOrigin.of(page);
  final upright = Turn(PdfRect(0, origin.height, origin.width, 0), all);
  final scale = min(300 / 72, 3600 / max(origin.width, origin.height));
  // Android's reader wants even sizes, and Windows' at least 40 pixels.
  final w = max(25, (upright.width * scale / 2).round()) * 2, h = max(25, (upright.height * scale / 2).round()) * 2;
  final bitmap = pdf.FPDFBitmap_Create(w, h, 0);
  if (bitmap == nullptr) throw const EngineException('There is not enough memory to read this page.');
  try {
    pdf.FPDFBitmap_FillRect(bitmap, 0, 0, w, h, 0xFFFFFFFF);
    pdf.FPDF_RenderPageBitmap(bitmap, page, 0, 0, w, h, turns & 3, 0);
    final stride = pdf.FPDFBitmap_GetStride(bitmap), gray = Uint8List(w * h);
    final colors = pdf.FPDFBitmap_GetBuffer(bitmap).cast<Uint8>().asTypedList(stride * h);
    for (var y = 0, to = 0; y < h; y++) {
      for (var x = 0, i = y * stride; x < w; x++, i += 4) {
        gray[to++] = (colors[i] * 29 + colors[i + 1] * 150 + colors[i + 2] * 77) >> 8;
      }
    }
    return ScanPicture(number, gray, w, h, all & 3);
  } finally {
    pdf.FPDFBitmap_Destroy(bitmap);
  }
});

/// Writes a copy of [from] to [to] with the words of [readings] behind what the pages show. Pages that had
/// to be turned to be read stay turned. Returns how many words went in. The copy has no password.
int addReadings({required String from, String? password, required List<PageReading> readings, required String to}) =>
    withFile(from, password: password, (before) {
      saveDocument(before, to, keepSecurity: false, subsetFonts: false);
      final file = PlainPdf.parse(File(to).readAsBytesSync());
      final letters = <int, int>{}, numbers = file.pageNumbers;
      final font = file.add(<String, Object>{});
      var added = 0;
      for (final reading in readings) {
        withPage(before, reading.page, (seen) {
          final page = file.dictOf(PdfRef(numbers[reading.page - 1]))!, code = PageCode.of(file, page);
          final words = _write(reading, seen, code, font, letters);
          if (words == 0) return;
          added += words;
          final contents = code.finish();
          page
            ..['/Rotate'] = PdfAtom('${reading.turns * 90}')
            ..['/Resources'] = code.resources
            ..['/Contents'] = file.add(PdfData.pack(contents));
        });
      }
      file.dictOf(font)!.addAll(_unseenFont(file, letters.keys.toList()));
      file.dropUnused();
      File(to).writeAsBytesSync(file.write(), flush: true);
      withFile(to, (after) {
        for (final r in readings) {
          if (!looksTheSame(after, before, r.page, const [])) {
            throw EngineException("Page ${r.page} is built in a way Paddlefish can't add to. Nothing was changed.");
          }
        }
      });
      return added;
    });

/// Writes the words over their pictures, each stretched to the width it has there. [letters] gathers the code of each
/// character.
int _write(PageReading reading, FPDF_PAGE seen, PageCode code, PdfRef font, Map<int, int> letters) {
  final origin = PageOrigin.of(seen);
  final place = Turn(PdfRect(origin.x, origin.y + origin.height, origin.x + origin.width, origin.y), reading.turns);
  PagePoint point(SeenWord w, int corner) => place.map(
    w.corners[corner * 2] * place.width / reading.width,
    (reading.height - w.corners[corner * 2 + 1]) * place.height / reading.height,
  );
  // Real text on the page stays the only copy of what it says.
  final there = [
    for (final l in withTextPage(seen, lettersOf))
      if (!l.isBlank) ((l.box.left + l.box.right) / 2, (l.box.top + l.box.bottom) / 2),
  ];
  bool isThere(SeenWord w) {
    final box = around([for (var c = 0; c < 4; c++) point(w, c)]);
    return there.any((p) => p.$1 > box.left && p.$1 < box.right && p.$2 > box.bottom && p.$2 < box.top);
  }

  final fresh = reading.words.where((w) => w.text.trim().isNotEmpty && !isThere(w));
  final out = StringBuffer();
  var count = 0;
  for (final words in fresh.splitBetween((a, b) => a.line != b.line)) {
    // Readers box each word by itself, so "on" comes out lower than "off". One line has one height and one direction.
    var x = 0.0, y = 0.0;
    for (final w in words) {
      final start = point(w, 3), end = point(w, 2);
      x += end.$1 - start.$1;
      y += end.$2 - start.$2;
    }
    final length = sqrt(x * x + y * y);
    if (length < 0.5) continue;
    (x, y) = (x / length, y / length);
    final spans = [
      for (final w in words)
        around([
          for (var c = 0; c < 4; c++)
            (point(w, c).$1 * x + point(w, c).$2 * y, point(w, c).$2 * x - point(w, c).$1 * y),
        ]),
    ];
    final low = spans.map((s) => s.bottom).reduce(min), high = spans.map((s) => s.top).reduce(max) - low;
    if (high < 0.5) continue;
    String show(String text, double width) {
      final hex = StringBuffer();
      var natural = 0;
      for (final r in text.runes) {
        natural += _widths[_shapeOf(r)];
        hex.write((letters[r] ??= letters.length + 1).toRadixString(16).padLeft(4, '0'));
      }
      return '${(max(width, 0.1) / (natural / 1000 * high) * 100).toStringAsFixed(2)} Tz <$hex> Tj ';
    }

    out.writeln('${code.nameOf(font)} ${high.toStringAsFixed(2)} Tf');
    for (final (i, w) in words.indexed) {
      final span = spans[i], text = w.text.trim();
      count++;
      out
        ..write('${Matrix(x, y, -y, x, span.left * x - low * y, span.left * y + low * x)} Tm ')
        // Letters are placed from left to right, whichever way they are read.
        ..write(
          show(_toTheLeft.hasMatch(text) ? String.fromCharCodes(text.runes.toList().reversed) : text, span.width),
        );
      // The space fills the gap to the next word.
      if (i + 1 < words.length && spans[i + 1].left > span.right) out.write(show(' ', spans[i + 1].left - span.right));
      out.writeln();
    }
  }
  if (count > 0) code.append('q BT 3 Tr 0 Tc 0 Tw 0 Ts\n${out}ET Q');
  return count;
}

final _toTheLeft = RegExp('[\u0590-\u08FF\uFB1D-\uFDFF\uFE70-\uFEFC]');

/// Readers only say where whole words are. Typical widths put the letters within them about where they are drawn.
const _widths = [280, 560, 720, 900];
int _shapeOf(int rune) {
  final c = String.fromCharCode(rune);
  if (rune >= 0x1100 && !needsShaping(rune) || 'mwMW@%—…'.contains(c)) return 3;
  if (" .,:;'!|()[]{}/\\-ijlftrIJ".contains(c)) return 0;
  return c.toLowerCase() == c ? 1 : 2;
}

/// A font for text that is never shown, in which the code 1 stands for the first of [letters], and so on.
Map<String, Object> _unseenFont(PlainPdf file, List<int> letters) {
  String hex(int v) => v.toRadixString(16).padLeft(4, '0');
  final meaning = StringBuffer(
    '/CIDInit /ProcSet findresource begin 12 dict begin begincmap /CMapName /Unseen def /CMapType 2 def\n'
    '1 begincodespacerange <0000> <ffff> endcodespacerange\n',
  );
  for (var i = 0; i < letters.length; i += 100) {
    final part = letters.sublist(i, min(i + 100, letters.length));
    meaning.writeln('${part.length} beginbfchar');
    for (final (n, r) in part.indexed) {
      meaning.writeln('<${hex(i + n + 1)}> <${String.fromCharCode(r).codeUnits.map(hex).join()}>');
    }
    meaning.writeln('endbfchar');
  }
  meaning.write('endcmap end end');
  final data = base64.decode(_blank);
  final about = file.add(<String, Object>{
    '/Type': const PdfAtom('/FontDescriptor'),
    '/FontName': const PdfAtom('/Unseen'),
    '/Flags': const PdfAtom('4'),
    '/FontBBox': [const PdfAtom('0'), const PdfAtom('0'), const PdfAtom('900'), const PdfAtom('1000')],
    '/ItalicAngle': const PdfAtom('0'),
    '/Ascent': const PdfAtom('1000'),
    '/Descent': const PdfAtom('0'),
    '/CapHeight': const PdfAtom('1000'),
    '/StemV': const PdfAtom('80'),
    '/FontFile2': file.add(PdfData.pack(data, {'/Length1': PdfAtom('${data.length}')})),
  });
  return {
    '/Type': const PdfAtom('/Font'),
    '/Subtype': const PdfAtom('/Type0'),
    '/BaseFont': const PdfAtom('/Unseen'),
    '/Encoding': const PdfAtom('/Identity-H'),
    '/ToUnicode': file.add(PdfData.pack(ascii.encode('$meaning'))),
    '/DescendantFonts': [
      file.add(<String, Object>{
        '/Type': const PdfAtom('/Font'),
        '/Subtype': const PdfAtom('/CIDFontType2'),
        '/BaseFont': const PdfAtom('/Unseen'),
        '/CIDSystemInfo': <String, Object>{
          '/Registry': PdfText(ascii.encode('Adobe')),
          '/Ordering': PdfText(ascii.encode('Identity')),
          '/Supplement': const PdfAtom('0'),
        },
        '/FontDescriptor': about,
        '/W': [
          const PdfAtom('1'),
          [for (final r in letters) PdfAtom('${_widths[_shapeOf(r)]}')],
        ],
        '/CIDToGIDMap': file.add(
          PdfData.pack(
            Uint8List.fromList([
              0,
              0,
              for (final r in letters) ...[0, _shapeOf(r)],
            ]),
          ),
        ),
      }),
    ],
  };
}

/// Made by tool/make_blank_font.py.
const _blank =
    'AAEAAAAKAIAAAwAgT1MvMkTeRZMAAAEoAAAAYGNtYXAADABGAAABmAAAACxnbHlmo4zH6AAAAdAAAABgaGVhZGKaRMgAAACsAAAANmhoZWEHbQOJ'
    'AAAA5AAAACRobXR4CZwAAAAAAYgAAAAQbG9jYQBIADAAAAHEAAAACm1heHAABgAGAAABCAAAACBuYW1l9ssctwAAAjAAAAB1cG9zdAADAAAAAAKo'
    'AAAAIAABAAAAAQAA/yu1zF8PPPUAAwPoAAAAAAAAAAAAAAAAAAAAAAAAAAADhAPoAAAAAwACAAAAAAAAAAEAAAPoAAAAAAOEAAAAAAOEAAEAAAAA'
    'AAAAAAAAAAAAAAAEAAEAAAAEAAQAAQAAAAAAAgAAAAAAAAAAAAAAAAAAAAAAAwJnAZAABQAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'
    'AAAAAAAAAAAAAAAAAAAAAAAAPz8/PwAAAAAAAAPoAAAAAAPoAAAAAAAAAAAAAAAAAAAAAAAgAAABGAAAAjAAAALQAAADhAAAAAAAAgAAAAMAAAAU'
    'AAMAAQAAABQABAAYAAAAAgACAAAAAP//AAD//wABAAAAAAAMABgAJAAwAAAAAQAAAAABGAPoAAMAADERIREBGAPo/BgAAQAAAAACMAPoAAMAADER'
    'IRECMAPo/BgAAQAAAAAC0APoAAMAADERIREC0APo/BgAAQAAAAADhAPoAAMAADERIREDhAPo/BgAAAAGAE4AAQAAAAAAAQAGAAAAAQAAAAAAAgAH'
    'AAYAAQAAAAAABgAGAAAAAwABBAkAAQAMAA0AAwABBAkAAgAOABkAAwABBAkABgAMAA1VbnNlZW5SZWd1bGFyAFUAbgBzAGUAZQBuAFIAZQBnAHUA'
    'bABhAHIAAAAAAwAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA==';
