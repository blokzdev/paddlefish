/// Changing the text and pictures of a page.
///
/// Whatever changes is taken out of the page's instructions and written anew right after, in the same font whenever that
/// font has the letters. Everything else on the page stays exactly as it was, and is compared with how it looked before.
library;

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'fonts.dart';
import 'image_objects.dart';
import 'markup.dart';
import 'native.dart';
import 'page_code.dart';
import 'page_fonts.dart';
import 'page_look.dart';
import 'page_parts.dart';
import 'pictures.dart';
import 'plain_pdf.dart';

/// One change to a page. Places are in page space.
sealed class PageEdit {
  const PageEdit(this.page);
  final int page;
}

/// Changes what [block] says, how it looks, where it is or how wide it may run. Whatever is null stays as it is.
class ChangeText extends PageEdit {
  const ChangeText(super.page, this.block, {this.text, this.look, this.dx = 0, this.dy = 0, this.width});
  final TextBlock block;
  final String? text;
  final TextLook? look;
  final double dx, dy;
  final double? width;
}

class RemoveText extends PageEdit {
  const RemoveText(super.page, this.block);
  final TextBlock block;
}

/// Writes [text] with its first baseline starting [at], in lines of up to [width].
class AddText extends PageEdit {
  const AddText(super.page, this.text, this.look, this.at, {required this.width, this.turns = 0});
  final String text;
  final TextLook look;
  final PdfPoint at;
  final double width;

  /// Quarter turns it needs to read upright on the page as shown.
  final int turns;
}

/// Moves and resizes [picture] to [to], or turns it a quarter clockwise.
class ChangePicture extends PageEdit {
  const ChangePicture(super.page, this.picture, {this.to, this.turn = false});
  final PagePicture picture;
  final PdfRect? to;
  final bool turn;
}

/// Puts another picture where [picture] is, as large as fits.
class SwapPicture extends PageEdit {
  const SwapPicture(super.page, this.picture, this.by, {this.turns = 0});
  final PagePicture picture;
  final Picture by;
  final int turns;
}

class RemovePicture extends PageEdit {
  const RemovePicture(super.page, this.picture);
  final PagePicture picture;
}

class AddPicture extends PageEdit {
  const AddPicture(super.page, this.picture, this.to, {this.turns = 0});
  final Picture picture;
  final PdfRect to;
  final int turns;
}

class EditReport {
  const EditReport(this.area, {this.otherFont = false});

  /// Where the result is, in page space. Null after removing something.
  final PdfRect? area;

  /// Whether the document's own font lacked letters, so a similar one was used.
  final bool otherFont;
}

const _tooOdd = EngineException(
  "This part of the page is built in a way Paddlefish can't change yet. Nothing was changed.",
);
const _still = Matrix(1, 0, 0, 1, 0, 0);

/// Writes a copy of [from] to [to] with one [edit] made. The copy has no password.
EditReport editPage({
  required String from,
  String? password,
  required PageEdit edit,
  required String to,
  required FontPaths fonts,
}) {
  final work = '$to.edit';
  try {
    return withFile(from, password: password, (before) {
      saveDocument(before, work, keepSecurity: false, subsetFonts: false);
      final file = PlainPdf.parse(File(work).readAsBytesSync());
      final page = file.dictOf(PdfRef(file.pageNumbers[edit.page - 1]))!;
      final (report, areas) = withPage(before, edit.page, (seen) {
        final objects = objectsOn(seen), code = PageCode.of(file, page)..match(objects);
        final editor = _Editor(file, code, seen, objects, fonts, '$to.font');
        final (area, touched) = editor.make(edit);
        final contents = code.finish();
        page
          ..['/Resources'] = editor.tidy(contents)
          ..['/Contents'] = file.add(PdfData.pack(contents));
        return (EditReport(area == null ? null : editor.origin.toPage(area), otherFont: editor.otherFont), touched);
      });
      file.dropUnused();
      File(to).writeAsBytesSync(file.write(), flush: true);
      withFile(to, (after) {
        if (!looksTheSame(after, before, edit.page, areas)) throw _tooOdd;
      });
      return report;
    });
  } catch (e) {
    if (File(to).existsSync()) File(to).deleteSync();
    if (e is CannotFollow) throw _tooOdd;
    rethrow;
  } finally {
    if (File(work).existsSync()) File(work).deleteSync();
  }
}

/// How letters are drawn.
class _Ink {
  const _Ink(this.look, {this.font, this.name, this.pen, this.lines = _still, this.fill = '0 g', this.stroke = ''});
  final TextLook look;

  /// The document's own font and what the page calls it. Null to use one of ours.
  final PageFont? font;
  final String? name;

  /// How the text was set up where it stood.
  final Pen? pen;

  /// Turns and scales letters to the page.
  final Matrix lines;
  final String fill, stroke;

  /// How large a letter of size 1 comes out along the line.
  double get reach => pen == null ? look.size : pen!.size * pen!.stretch * sqrt(lines.a * lines.a + lines.b * lines.b);

  /// Extra room the text was set with, after each letter and after each space.
  double get spacing => pen == null ? 0 : pen!.spacing * reach / pen!.size;
  double get wordSpacing => pen == null ? 0 : pen!.wordSpacing * reach / pen!.size;

  /// What the reader of the page adds by itself after [code].
  double extraAfter(String code) => spacing + (code == '20' ? wordSpacing : 0);
}

class _Glyph {
  const _Glyph(this.ink, this.pen, {this.code = '', this.face, this.rune = 0});
  final _Ink ink;

  /// How far it moves the pen by itself.
  final double pen;
  final String code;

  /// The file of the font it comes from, if that is one of ours.
  final String? face;
  final int rune;
}

/// A letter, a few drawn as one, a space, or a place where a line ends.
class _Unit {
  const _Unit(this.text, this.glyph, this.advance, {this.rise = 0, this.u = 0, this.line = -1, this.starts = false});
  final String text;
  final _Glyph? glyph;

  /// From where it starts to where the next one does.
  final double advance;
  final double rise, u;

  /// The line it was on before the change. -1 for new ones.
  final int line;

  /// Whether it was the first on that line.
  final bool starts;

  bool get isBlank => text.trim().isEmpty;
}

/// One line. [breaks] counts the line ends typed just before it.
typedef _Row = ({double v, List<(_Unit, double)> units, int breaks});

class _Editor {
  _Editor(this.file, this.code, FPDF_PAGE seen, this.objects, this.fonts, this.work)
    : origin = PageOrigin.of(seen),
      letters = withTextPage(seen, lettersOf) {
    blocks = readBlocks(seen, objects, letters);
  }

  final PlainPdf file;
  final PageCode code;
  final List<FPDF_PAGEOBJECT> objects;
  final FontPaths fonts;
  final String work;
  final PageOrigin origin;
  final List<Letter> letters;
  late final List<Block> blocks;
  bool otherFont = false;

  /// Makes [edit]. Returns where the result is, and all places that may look different now.
  (PdfRect?, List<PdfRect>) make(PageEdit edit) => switch (edit) {
    ChangeText() => _changeText(edit),
    RemoveText(:final block) => _changeText(ChangeText(edit.page, block, text: '')),
    AddText() => _addText(edit),
    ChangePicture() || SwapPicture() || RemovePicture() => _changePicture(edit),
    AddPicture(:final picture, :final to, :final turns) => () {
      final box = origin.toRaw(to);
      code.append('q ${_upright(box, turns)} cm ${code.adopt(pictureData(file, picture.bytes), prefix: '/Pic')} Do Q');
      return (box, [box.inflate(1, 1)]);
    }(),
  };

  /// The page's resources without the fonts and pictures that our changes left unused.
  Map<String, Object> tidy(Uint8List contents) {
    final used = {
      for (final op in readOps(contents))
        if (op.name == 'Tf' || op.name == 'Do') '${op.args.first}',
    };
    Map<String, Object> keep(Map<String, Object> all, bool Function(String name) isOurs) => {
      for (final e in all.entries)
        if (used.contains(e.key) || !isOurs(e.key)) e.key: e.value,
    };
    return {
      ...code.resources,
      if (code.group('/Font') case final fonts?) '/Font': keep(fonts, RegExp(r'^/Pf\d+$').hasMatch),
      if (code.group('/XObject') case final drawn?) '/XObject': keep(drawn, _dropped.contains),
    };
  }

  /// Names of pictures taken off the page.
  final _dropped = <String>{};

  // Text --------------------------------------------------------------------------------------------------------------

  final _fonts = <Object, PageFont?>{}, _inks = <int, _Ink>{};

  /// The font of show [i], and all letters it is seen to write on this page.
  PageFont? _fontOf(int i) {
    final font = code.shows[i].pen.font;
    if (font == null) return null;
    Object key(Object f) => f is PdfRef ? f.number : f;
    return _fonts.putIfAbsent(key(font), () {
      final dict = file.dictOf(font), length = dict == null ? null : code.codeLength(dict);
      if (length == null) return null;
      final made = PageFont(file, dict!, pdf.FPDFTextObj_GetFont(code.shows[i].object), length);
      for (final (k, s) in code.shows.indexed) {
        if (s.pen.font == null || key(s.pen.font!) != key(font)) continue;
        final codes = code.codesIn(s), found = code.lettersIn(k, letters);
        if (codes == null || found == null) continue;
        for (final (n, l) in found.indexed) {
          if (l == null || !l.readable) continue;
          final alone = n + 1 == found.length || !_shares(l);
          if (alone) made.seen.putIfAbsent(l.isBlank ? ' ' : String.fromCharCode(l.code), () => codes[n]);
        }
      }
      return made;
    });
  }

  /// Whether the letters of show [i] are where its codes would put them. PDFium lists those of a line that reads from right
  /// to left in an order of its own, in which a quote and the space beside it can trade places.
  bool _isInOrder(int i, List<Letter?> found) {
    if (!found.any((l) => l != null && needsShaping(l.code))) return true;
    final s = code.shows[i], font = _fontOf(i), codes = code.codesIn(s)!;
    if (font == null || s.pen.size == 0) return false;
    final (x, y) = s.step;
    final length = x * x + y * y;
    // The adjustments between each letter and the next.
    final gaps = List.filled(codes.length, 0.0);
    var n = 0;
    for (final p in s.parts) {
      if (p is PdfText) {
        n += p.bytes.length ~/ font.codeLength;
      } else if (n > 0) {
        gaps[n - 1] += asNumber(p);
      }
    }
    for (var k = 0; k + 1 < codes.length; k++) {
      final (here, next) = (found[k], found[k + 1]);
      if (here == null || next == null || length == 0) return false;
      final moved = ((next.x - here.x) * x + (next.y - here.y) * y) / length;
      final extra = s.pen.spacing + (codes[k] == 0x20 && font.codeLength == 1 ? s.pen.wordSpacing : 0);
      final width = (font.width(codes[k], String.fromCharCode(here.code)) + extra / s.pen.size) * 1000;
      if ((gaps[k] - width - moved).abs() > 30) return false;
    }
    return true;
  }

  /// Letters drawn as one, such as "ffi", have the same place.
  late final Set<Letter> _joined = {
    for (var i = 1; i < letters.length; i++)
      if (letters[i].object == letters[i - 1].object &&
          letters[i].object != 0 &&
          (letters[i].x - letters[i - 1].x).abs() + (letters[i].y - letters[i - 1].y).abs() < 0.001) ...[
        letters[i - 1],
        letters[i],
      ],
  };
  bool _shares(Letter l) => _joined.contains(l);

  (PdfRect?, List<PdfRect>) _changeText(ChangeText edit) {
    final was = edit.block;
    final block = blocks
        .where((b) => b.text == was.text)
        .where((b) => _near(origin.toPage(b.area), was.rect))
        .firstOrNull;
    if (block == null || !code.hasText) throw const CannotFollow();
    final change = edit.look ?? was.look, text = (edit.text ?? was.text).replaceAll('\r\n', '\n').trimRight();
    if (text != was.text && text.isNotEmpty && !block.canType) {
      throw const EngineException(
        "Some of these letters can't be read from the document, so this text can't be changed.",
      );
    }

    // What there is now.
    final places = <Letter, (int, int)>{}, shows = <int>{};
    final wanted = {
      for (var i = 0; i < block.length; i++)
        for (final s in block.signsOf(i))
          if (s.letter != null) s.letter!.object,
    };
    for (final (i, s) in code.shows.indexed) {
      if (!wanted.contains(s.object.address)) continue;
      final found = code.lettersIn(i, letters);
      if (found == null || !_isInOrder(i, found)) throw const CannotFollow();
      shows.add(i);
      for (final (n, l) in found.indexed) {
        if (l != null) places[l] = (i, n);
      }
    }
    final old = <_Unit>[], gone = <Letter>{};
    for (var i = 0; i < block.length; i++) {
      final signs = block.signsOf(i);
      for (final (n, s) in signs.indexed) {
        _Glyph? glyph;
        if (s.letter case final l?) {
          final at = places[l];
          if (at == null) throw const CannotFollow();
          glyph = _glyphAt(at.$1, at.$2, s, block, was.look, change);
          gone.add(l);
        }
        final advance = n + 1 < signs.length ? signs[n + 1].u - s.u : glyph?.pen ?? 0;
        old.add(_Unit(s.text, glyph, advance, rise: s.v - block.baseline(i), u: s.u, line: i, starts: n == 0));
      }
      if (i + 1 < block.length) {
        final breaks = block.breaksAfter(i);
        old.addAll(breaks > 0 ? List.filled(breaks, const _Unit('\n', null, 0)) : [_Unit(block.joinAfter(i), null, 0)]);
      }
    }

    // Take it out. What is written instead goes where its last part was, so nothing drawn in between covers it.
    final first = shows.first, anchor = code.shows[shows.reduce(max)], copies = <PagePoint>[(0, 0)], done = <int>{};
    for (final i in shows) {
      if (done.contains(i)) continue;
      final found = code.lettersIn(i, letters)!, marked = [for (final l in found) l != null && gone.contains(l)];
      PageCode.widen(marked, found);
      final changed = code.strike(i, marked, found, skip: {...done, ...shows.where((k) => k != i)});
      if (i == first) {
        copies.addAll([
          for (final c in changed.entries)
            if (c.key != i) c.value,
        ]);
      }
      done.addAll(changed.keys);
    }
    final labels = {for (final i in done) ...code.shows[i].labels};
    labels.forEach(code.silence);
    final before = block.area, margin = block.look.size * 0.5;
    if (text.isEmpty) return (null, [before.inflate(margin, margin)]);

    // Write it again.
    final k = change.size / was.look.size;
    final rows = _arrange(block, old, text, k, edit.width, reface: !change.sameLetters(was.look));
    final area = _areaOf(rows, block).translate(edit.dx, edit.dy);
    final spot = _spotFor(anchor.pen, anchor.blockEnd, before.merge(area).inflate(1, 1));
    final out = StringBuffer('q ${spot.ctm.inverse} cm ');
    if (spot.isElsewhere) out.write(_looksOf(anchor.pen));
    for (final (dx, dy) in copies) {
      out.write(_write(rows, block.align, block.place, block.ux, block.uy, edit.dx + dx, edit.dy + dy));
    }
    out.write('Q');
    spot.at == null ? code.append('$out') : code.put(spot.at!, spot.at!, '$out');
    return (area, [before.inflate(margin, margin), area.inflate(margin * k, margin * k)]);
  }

  static bool _near(PdfRect a, PdfRect b) =>
      (a.left - b.left).abs() + (a.top - b.top).abs() + (a.right - b.right).abs() + (a.bottom - b.bottom).abs() < 2;

  _Glyph _glyphAt(int show, int n, Sign s, Block block, TextLook was, TextLook change) {
    final font = _fontOf(show), own = code.shows[show];
    if (font == null || own.pen.size * own.pen.stretch <= 0) throw const CannotFollow();
    final ink = _inks[show] ??= () {
      final pen = own.pen, m = pen.text.then(pen.ctm), k = change.size / was.size, look = block.styleOf(s).look;
      final color = change.color == was.color ? null : _colorOf(change.color);
      return _Ink(
        TextLook(
          type: change.type == was.type ? look.type : change.type,
          bold: change.bold == was.bold ? look.bold : change.bold,
          italic: change.italic == was.italic ? look.italic : change.italic,
          size: look.size * k,
          color: change.color == was.color ? look.color : change.color,
        ),
        font: font,
        name: pen.fontName ?? code.adopt(pen.font!, kind: '/Font', prefix: '/Pf'),
        pen: pen,
        lines: Matrix(m.a * k, m.b * k, m.c * k, m.d * k, 0, 0),
        fill: color == null ? pen.fill : '$color rg',
        stroke: color == null ? pen.stroke : '$color RG',
      );
    }();
    final number = code.codesIn(own)![n];
    return _Glyph(ink, font.width(number, s.text) * ink.reach, code: _hex(number, font.codeLength));
  }

  static String _hex(int code, int length) => code.toRadixString(16).padLeft(length * 2, '0');
  static String _colorOf(int rgb) =>
      [rgb >> 16, rgb >> 8, rgb].map((c) => ((c & 255) / 255).toStringAsFixed(3)).join(' ');

  /// Writes one letter, in the document's own font if that has it and [ours] is false.
  _Glyph _letter(int rune, _Ink ink, {bool ours = false}) {
    final text = String.fromCharCode(rune);
    if (!ours && ink.font != null) {
      final number = ink.font!.codeFor(text);
      if (number != null) {
        return _Glyph(ink, ink.font!.width(number, text) * ink.reach, code: _hex(number, ink.font!.codeLength));
      }
    }
    if (needsShaping(rune)) {
      throw const EngineException("Paddlefish can't write this script into a page yet. Nothing was changed.");
    }
    final Typeface type = ink.look.type;
    final face = FontShelf.instance.covering(rune, fonts.face(type, bold: ink.look.bold, italic: ink.look.italic));
    if (face == null) throw EngineException('No font on this device has the letter "$text". Nothing was changed.');
    return _Glyph(ink, face.advance(rune) * ink.look.size, face: face.path, rune: rune);
  }

  _Unit _newUnit(int rune, _Ink ink, {bool ours = false, double rise = 0}) {
    final glyph = _letter(rune, ink, ours: ours), text = String.fromCharCode(rune);
    final extra = glyph.face != null ? 0 : ink.spacing + (rune == 0x20 ? ink.wordSpacing : 0);
    return _Unit(text, glyph, glyph.pen + extra, rise: rise);
  }

  /// Works out where each letter of [text] goes when it replaces [old].
  List<_Row> _arrange(Block block, List<_Unit> old, String text, double k, double? width, {required bool reface}) {
    // Letters before and after the change stay the very same ones.
    var head = 0, tail = 0, start = 0, end = text.length;
    while (head < old.length && text.startsWith(old[head].text, start)) {
      start += old[head++].text.length;
    }
    while (tail < old.length - head &&
        end - old[old.length - 1 - tail].text.length >= start &&
        text.substring(start, end).endsWith(old[old.length - 1 - tail].text)) {
      end -= old[old.length - 1 - tail++].text.length;
    }
    final changed = head + tail < old.length || start < end;
    _Ink? inkIn(Iterable<_Unit> units) => units.map((u) => u.glyph?.ink).nonNulls.firstOrNull;
    final ink =
        inkIn(old.sublist(head, old.length - tail)) ??
        inkIn(old.sublist(0, head).reversed) ??
        inkIn(old.sublist(old.length - tail))!;

    _Unit scaled(_Unit u) =>
        k == 1 ? u : _Unit(u.text, u.glyph, u.advance * k, rise: u.rise * k, u: u.u, line: u.line, starts: u.starts);
    var units = [
      ...old.take(head).map(scaled),
      for (final r in text.substring(start, end).runes)
        r == 10 ? const _Unit('\n', null, 0) : _newUnit(r == 9 || r == 0xA0 ? 0x20 : r, ink),
      ...old.skip(old.length - tail).map(scaled),
    ];
    if (reface) {
      units = [for (final u in units) ..._reface(u)];
    } else if (changed) {
      units = _matchWords(units);
    }

    final isAlone = block.length == 1 && width == null && !text.contains('\n');
    final last = block.length - 1, pitch = block.pitch * k;
    final top = block.baseline(0) - (last > 0 ? (k - 1) * 0.78 * block.look.size : 0);
    double baseline(int row) => k != 1 || block.emptyLines > 0
        ? top - row * pitch
        : row <= last
        ? block.baseline(row)
        : block.baseline(last) - (row - last) * pitch;
    // Up to the edge of the paper, less a little margin, unless it already runs further than that.
    final paper = _paper(block.ux, block.uy),
        low = min(block.lowest, paper.$1 + 24),
        high = max(block.right, paper.$2 - 24);
    // Lines that only end where someone typed a line end have no width to keep to.
    final isLoose = [for (var i = 0; i < last; i++) block.breaksAfter(i)].every((n) => n > 0);
    final middle = (block.lowest + block.right) / 2, reach = min(middle - low, high - middle);
    var (first, left, right) = !isLoose
        ? (block.left(0), last > 0 ? block.left(1) : block.left(0), block.right)
        : switch (block.align) {
            MarkupAlign.left => (block.lowest, block.lowest, high),
            MarkupAlign.center => (middle - reach, middle - reach, middle + reach),
            MarkupAlign.right => (low, low, block.right),
          };
    if (width != null) (first, left, right) = (block.left(0), block.lowest, block.lowest + width);
    if (isAlone) {
      var u = 0.0;
      final placed = <(_Unit, double)>[];
      for (final x in units) {
        placed.add((x, u));
        u += x.advance;
      }
      final length = u - units.last.advance + (units.last.glyph?.pen ?? 0),
          was = old.last.u + old.last.advance - old.first.u;
      final shift = switch (block.align) {
        MarkupAlign.left => 0.0,
        MarkupAlign.center => (was - length) / 2,
        MarkupAlign.right => was - length,
      };
      final from = block.left(0) + shift;
      if (from + length <= high || block.align != MarkupAlign.left) {
        return [
          (v: baseline(0), units: [for (final (x, at) in placed) (x, from + at)], breaks: 0),
        ];
      }
      return _flow(units, block, from, from, high, baseline, 0, pitch);
    }
    if (!changed && !reface && k == 1 && width == null) {
      return [for (var i = 0; i < block.length; i++) _rowOf(block, units, i, block.baseline(i))];
    }
    // Lines before the change stay. The one just above may take a word that has become shorter.
    final whole = reface || k != 1 || width != null || block.emptyLines > 0;
    final from = whole ? 0 : max(0, (head < old.length ? _lineAt(old, head) : last) - 1);
    final begin = whole || from == 0 ? 0 : units.indexWhere((u) => u.line == from && u.starts);
    if (begin < 0) return _flow(units, block, first, left, right, baseline, 0, pitch);
    final settled = whole ? units.length : units.length - tail;
    return [
      for (var i = 0; i < from; i++) _rowOf(block, units, i, block.baseline(i)),
      ..._flow(
        units.sublist(begin),
        block,
        from == 0 ? first : left,
        left,
        right,
        baseline,
        from,
        pitch,
        settled: settled - begin,
        breaks: from == 0 ? 0 : block.breaksAfter(from - 1),
      ),
    ];
  }

  static int _lineAt(List<_Unit> old, int i) =>
      old.skip(i).map((u) => u.line).where((l) => l >= 0).firstOrNull ?? old.last.line;

  static _Row _rowOf(Block block, List<_Unit> units, int line, double v) => (
    breaks: line == 0 ? 0 : block.breaksAfter(line - 1),
    v: v,
    units: [
      for (final u in units)
        if (u.line == line) (u, u.u),
    ],
  );

  /// Where the page starts and ends, going in a direction.
  (double, double) _paper(double ux, double uy) {
    final box = [
      for (final x in [origin.x, origin.x + origin.width])
        for (final y in [origin.y, origin.y + origin.height]) x * ux + y * uy,
    ];
    return (box.reduce(min), box.reduce(max));
  }

  List<_Unit> _reface(_Unit u) =>
      u.glyph == null ? [u] : [for (final r in u.text.runes) _newUnit(r, u.glyph!.ink, ours: true, rise: u.rise)];

  /// A word looks odd in two fonts. If ours had to help out with one letter, it writes the whole word.
  List<_Unit> _matchWords(List<_Unit> units) {
    final out = <_Unit>[];
    for (var i = 0; i < units.length;) {
      if (units[i].isBlank) {
        out.add(units[i++]);
        continue;
      }
      var end = i;
      while (end < units.length && !units[end].isBlank) {
        end++;
      }
      final word = units.sublist(i, end);
      if (word.any((u) => u.glyph?.face != null)) {
        otherFont = true;
        out.addAll(word.expand(_reface));
      } else {
        out.addAll(word);
      }
      i = end;
    }
    return out;
  }

  /// Breaks [units] into lines. From unit [settled] on nothing changed, so once a line starts where one did before, the
  /// rest can stay as it was.
  List<_Row> _flow(
    List<_Unit> units,
    Block? block,
    double firstLeft,
    double left,
    double right,
    double Function(int row) baseline,
    int row,
    double pitch, {
    int? settled,
    int breaks = 0,
  }) {
    // Words, with the spaces or line end before each.
    final words = <({int start, int end, int spaces, bool fresh})>[];
    var spaces = 0, fresh = false;
    for (var i = 0; i < units.length;) {
      final u = units[i];
      if (u.isBlank) {
        if (u.text == '\n') {
          // An empty line still takes up a line.
          if (fresh) words.add((start: i, end: i, spaces: 0, fresh: true));
          fresh = true;
          spaces = 0;
        } else {
          spaces += u.text.length;
        }
        i++;
        continue;
      }
      var end = i;
      while (end < units.length && !units[end].isBlank) {
        end++;
      }
      words.add((start: i, end: end, spaces: spaces, fresh: fresh));
      (spaces, fresh, i) = (0, false, end);
    }

    final space = _spaceIn(units);
    double widthOf(({int start, int end, int spaces, bool fresh}) w) {
      if (w.start == w.end) return 0;
      var sum = 0.0;
      for (var i = w.start; i < w.end - 1; i++) {
        sum += units[i].advance;
      }
      return sum + units[w.end - 1].glyph!.pen;
    }

    final rows = <_Row>[];
    for (var i = 0; i < words.length; row++) {
      final begin = units[words[i].start == units.length ? 0 : words[i].start];
      if (settled != null && rows.isNotEmpty && words[i].start >= settled && begin.starts) {
        for (var l = begin.line; l < block!.length; l++, row++) {
          rows.add(_rowOf(block, units, l, baseline(row)));
        }
        return rows;
      }
      final from = rows.isEmpty ? firstLeft : left, room = right - from;
      var end = i + 1, length = widthOf(words[i]);
      while (end < words.length && !words[end].fresh) {
        final more = words[end].spaces * space.advance + widthOf(words[end]);
        if (length + more > room * 1.005 + 0.5) break;
        length += more;
        end++;
      }
      final gaps = words.sublist(i + 1, end).fold(0, (n, w) => n + w.spaces);
      final isLast = end == words.length || words[end].fresh;
      final stretch = (block?.isJustified ?? false) && !isLast && gaps > 0 ? max(0, room - length) / gaps : 0.0;
      var u =
          from +
          switch (block?.align ?? MarkupAlign.left) {
            MarkupAlign.left => 0.0,
            MarkupAlign.center => (room - length) / 2,
            MarkupAlign.right => room - length,
          };
      final placed = <(_Unit, double)>[];
      for (final (n, w) in words.sublist(i, end).indexed) {
        for (var s = 0; n > 0 && s < w.spaces; s++) {
          placed.add((space, u));
          u += space.advance + stretch;
        }
        for (var c = w.start; c < w.end; c++) {
          placed.add((units[c], u));
          u += c + 1 < w.end ? units[c].advance : units[c].glyph!.pen;
        }
      }
      rows.add((v: baseline(row), units: placed, breaks: rows.isEmpty ? breaks : (words[i].fresh ? 1 : 0)));
      i = end;
    }
    return rows;
  }

  /// A plain space in the font most of [units] use.
  _Unit _spaceIn(List<_Unit> units) {
    final glyph = units.map((u) => u.glyph).nonNulls.first, ink = glyph.ink;
    if (glyph.face != null) return _newUnit(0x20, ink, ours: true);
    // Some documents have no spaces at all, and just start the next word further on.
    return ink.font?.codeFor(' ') == null ? _Unit(' ', null, ink.look.size * 0.26) : _newUnit(0x20, ink);
  }

  PdfRect _areaOf(List<_Row> rows, Block block) => rows
      .where((r) => r.units.isNotEmpty)
      .map((r) {
        final size = r.units.map((u) => u.$1.glyph?.ink.look.size ?? 0).reduce(max);
        final (last, at) = r.units.last;
        return block.box(r.units.first.$2, at + (last.glyph?.pen ?? 0), r.v - size * 0.22, r.v + size * 0.78);
      })
      .reduce((a, b) => a.merge(b));

  /// The instructions that write [rows].
  String _write(
    List<_Row> rows,
    MarkupAlign align,
    PagePoint Function(double u, double v) place,
    double ux,
    double uy,
    double dx,
    double dy,
  ) {
    final faces = <String, Set<int>>{};
    for (final (u, _) in rows.expand((r) => r.units)) {
      if (u.glyph case _Glyph(:final face?, :final rune)) (faces[face] ??= {}).add(rune);
    }
    final added = <String, (String, Map<int, String>)>{
      for (final f in faces.entries) f.key: _added[f.key] ??= _add(f.key, f.value.toList()),
    };
    final out = StringBuffer('BT 0 Ts '), id = DateTime.now().microsecondsSinceEpoch & 0x7FFFFFFF;
    var part = 0;
    for (final row in rows) {
      part += row.breaks;
      out.write('${OwnText(id, part, align).code} ');
      _Glyph? last;
      var pen = 0.0, rise = 0.0;
      void close() {
        if (last != null) out.write('>] TJ\n');
        last = null;
      }

      for (final (u, at) in row.units) {
        final g = u.glyph;
        if (g == null) continue;
        final code = g.face == null ? g.code : added[g.face]!.$2[g.rune]!;
        final sameInk = last != null && identical(last!.ink, g.ink) && last!.face == g.face && rise == u.rise;
        if (sameInk) {
          final per = g.face == null ? g.ink.reach : g.ink.look.size, n = (pen - at) / per * 1000;
          if (n.abs() >= 0.5) {
            out.write('> ${n.toStringAsFixed(1)} <');
            pen = at;
          }
        } else {
          close();
          final (x, y) = place(at, row.v + u.rise);
          final ink = g.ink, set = ink.pen;
          final ours = g.face != null, mode = set?.mode ?? 0;
          final m = ours ? Matrix(ux, uy, -uy, ux, 0, 0) : ink.lines;
          out
            ..write('${ink.fill} ${mode == 0 ? '' : ink.stroke} $mode Tr ')
            ..write('${ours ? added[g.face]!.$1 : ink.name} ${ours ? ink.look.size : set!.size} Tf ')
            ..write(
              '${ours ? 100 : set!.stretch * 100} Tz ${ours ? 0 : set!.spacing} Tc ${ours ? 0 : set!.wordSpacing} Tw ',
            )
            ..write('${Matrix(m.a, m.b, m.c, m.d, x + dx, y + dy)} Tm [<');
          pen = at;
          rise = u.rise;
        }
        out.write(code);
        pen += g.pen + (g.face == null ? g.ink.extraAfter(code) : 0);
        last = g;
      }
      close();
      out.write('EMC ');
    }
    out.write('ET ');
    return '$out';
  }

  final _added = <String, (String, Map<int, String>)>{};
  (String, Map<int, String>) _add(String path, List<int> runes) {
    final (font, codes) = packFont(file, path, runes, work);
    return (code.adopt(font, kind: '/Font', prefix: '/Pf'), codes);
  }

  (PdfRect?, List<PdfRect>) _addText(AddText edit) {
    final angle = edit.turns * pi / 2, ux = cos(angle).roundToDouble(), uy = sin(angle).roundToDouble();
    final x = edit.at.x + origin.x, y = edit.at.y + origin.y, u = x * ux + y * uy, v = y * ux - x * uy;
    final ink = _Ink(edit.look, fill: '${_colorOf(edit.look.color)} rg');
    final units = [
      for (final r in edit.text.replaceAll('\r\n', '\n').trimRight().runes)
        r == 10 ? const _Unit('\n', null, 0) : _newUnit(r == 9 ? 0x20 : r, ink, ours: true),
    ];
    final pitch = edit.look.size * 1.2;
    final rows = _flow(units, null, u, u, u + edit.width, (row) => v - row * pitch, 0, pitch);
    PagePoint place(double u, double v) => (u * ux - v * uy, u * uy + v * ux);
    code.append('q ${_write(rows, MarkupAlign.left, place, ux, uy, 0, 0)}Q');
    final right = rows.expand((r) => r.units).map((x) => x.$2 + (x.$1.glyph?.pen ?? 0)).reduce(max);
    final low = v - (rows.length - 1) * pitch - edit.look.size * 0.22, high = v + edit.look.size * 0.78;
    final area = around([place(u, low), place(right, low), place(right, high), place(u, high)]);
    return (area, [area.inflate(edit.look.size / 2, edit.look.size / 2)]);
  }

  // Placing -----------------------------------------------------------------------------------------------------------

  /// Where to draw so that all of [bounds] shows: right [here], or after whatever limits it ends. Null for the page's end.
  /// If what stood at [drawnAt] was the first thing within those limits, it goes before them and stays behind the rest.
  ({int? at, Matrix ctm, bool isElsewhere}) _spotFor(Pen pen, int here, PdfRect bounds, {int? drawnAt}) {
    for (final c in pen.clips) {
      final b = c.box;
      if (c.isBox &&
          b.left <= bounds.left + 1.5 &&
          b.right >= bounds.right - 1.5 &&
          b.bottom <= bounds.bottom + 1.5 &&
          b.top >= bounds.top - 1.5) {
        continue;
      }
      final Level(:start, :end) = c.level;
      if (drawnAt != null && !code.drawsBetween(start, drawnAt)) {
        return (at: start, ctm: c.level.ctm, isElsewhere: true);
      }
      return (at: end, ctm: end == null ? _still : c.level.ctm, isElsewhere: true);
    }
    return (at: here, ctm: pen.ctm, isElsewhere: false);
  }

  /// Settings such as see-through that were in force at [pen], for use where they are not.
  static String _looksOf(Pen pen) => [for (final (m, set) in pen.looks) '$m cm $set ${m.inverse} cm '].join();

  // Pictures ----------------------------------------------------------------------------------------------------------

  /// Fills [box] with a picture that reads upright after [turns] quarter turns.
  static Matrix _upright(PdfRect box, int turns) {
    final t = Turn(box, turns);
    final ((x, y), (rx, ry), (tx, ty)) = (t.map(0, 0), t.map(t.width, 0), t.map(0, t.height));
    return Matrix(rx - x, ry - y, tx - x, ty - y, x, y);
  }

  (PdfRect?, List<PdfRect>) _changePicture(PageEdit edit) {
    final picture = switch (edit) {
      ChangePicture(:final picture) || SwapPicture(:final picture) || RemovePicture(:final picture) => picture,
      _ => throw const CannotFollow(),
    };
    final shown = picturesOn(objects);
    if (shown.length != code.pictures.length || shown[picture.index] == null) throw const CannotFollow();
    final drawn = code.pictures[picture.index], pen = drawn.pen, op = drawn.op, from = shown[picture.index]!;
    if (!_near(origin.toPage(from), picture.rect)) throw const CannotFollow();
    if (edit is! ChangePicture && drawn.data != null) _dropped.add('${op.args.first}');
    if (edit is RemovePicture) {
      code.put(op.start, op.end);
      return (null, [from.inflate(1, 1)]);
    }
    if (edit is SwapPicture) {
      final name = code.adopt(pictureData(file, edit.by.bytes), prefix: '/Pic');
      final odd = edit.turns.isOdd, shape = edit.by.width / edit.by.height;
      final w = odd ? from.height : from.width, h = odd ? from.width : from.height;
      final (nw, nh) = shape > w / h ? (w, w / shape) : (h * shape, h);
      final (hw, hh) = odd ? (nh / 2, nw / 2) : (nw / 2, nh / 2);
      final x = (from.left + from.right) / 2, y = (from.top + from.bottom) / 2;
      final box = PdfRect(x - hw, y + hh, x + hw, y - hh);
      code.put(op.start, op.end, 'q ${pen.ctm.inverse} cm ${_upright(box, edit.turns)} cm $name Do Q');
      return (box, [from.inflate(1, 1)]);
    }

    code.put(op.start, op.end);
    final change = edit as ChangePicture;
    final Matrix move;
    if (change.turn) {
      final x = (from.left + from.right) / 2, y = (from.top + from.bottom) / 2;
      move = Matrix(0, -1, 1, 0, x - y, y + x);
    } else {
      final to = origin.toRaw(change.to!), sx = to.width / from.width, sy = to.height / from.height;
      move = Matrix(sx, 0, 0, sy, to.left - from.left * sx, to.bottom - from.bottom * sy);
    }
    final to = move.box(from), spot = _spotFor(pen, op.end, from.merge(to), drawnAt: op.start);
    final out = StringBuffer('q ${spot.ctm.inverse} cm $move cm ');
    if (spot.isElsewhere) {
      // Its outline comes along, so a cropped or round picture stays that way.
      out.write(_looksOf(pen));
      for (final c in pen.clips) {
        out.write('${c.ctm} cm ${c.code} ${c.ctm.inverse} cm ');
      }
    }
    out.write('${pen.ctm} cm ${String.fromCharCodes(code.code.sublist(op.start, op.end))} Q');
    spot.at == null ? code.append('$out') : code.put(spot.at!, spot.at!, '$out');
    return (to, [from.inflate(1, 1), to.inflate(1, 1)]);
  }
}
