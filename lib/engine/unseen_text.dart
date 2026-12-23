/// Text that is never shown: what a picture says, so that it can be searched and copied.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:collection/collection.dart';

import 'page_code.dart';
import 'plain_pdf.dart';

/// Where a word starts and ends along its line.
typedef UnseenWord = ({String text, double start, double end});

/// Words along ([ux], [uy]), reaching from [low] to [high].
typedef UnseenLine = ({List<UnseenWord> words, double ux, double uy, double low, double high});

/// Writes unseen text into [file].
class UnseenText {
  UnseenText(this.file) : _font = file.add(<String, Object>{});
  final PlainPdf file;
  final PdfRef _font;

  /// The code of each character.
  final _letters = <int, int>{};

  /// The instructions for writing [lines] on a page. Each runs along ([ux], [uy]) and reaches from [low] to [high], and
  /// every word is stretched to the width it has in the picture.
  String write(PageCode code, Iterable<UnseenLine> lines) {
    final out = StringBuffer();
    for (final (:words, :ux, :uy, :low, :high) in lines) {
      final size = high - low;
      if (words.isEmpty || size < 0.5) continue;
      String show(String text, double width) {
        final hex = StringBuffer();
        for (final r in text.runes) {
          hex.write((_letters[r] ??= _letters.length + 1).toRadixString(16).padLeft(4, '0'));
        }
        final natural = text.runes.map((r) => _widths[_shapeOf(r)]).sum / 1000 * size;
        return '${(max(width, 0.1) / natural * 100).toStringAsFixed(2)} Tz <$hex> Tj ';
      }

      out.writeln('${code.nameOf(_font)} ${size.toStringAsFixed(2)} Tf');
      for (final (i, (:text, :start, :end)) in words.indexed) {
        out
          ..write('${Matrix(ux, uy, -uy, ux, start * ux - low * uy, start * uy + low * ux)} Tm ')
          // Letters are placed from left to right, whichever way they are read.
          ..write(
            show(_toTheLeft.hasMatch(text) ? String.fromCharCodes(text.runes.toList().reversed) : text, end - start),
          );
        // The space fills the gap to the next word.
        if (i + 1 < words.length && words[i + 1].start > end) out.write(show(' ', words[i + 1].start - end));
        out.writeln();
      }
    }
    return out.isEmpty ? '' : 'BT 3 Tr 0 Tc 0 Tw 0 Ts\n${out}ET';
  }

  /// Has to come after everything is written, as the font has just the letters that were used.
  void finish() => file.dictOf(_font)!.addAll(_unseenFont(file, _letters.keys.toList()));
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
