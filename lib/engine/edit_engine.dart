/// Changing the text and pictures of a page.
///
/// Whatever changes is taken out of the page's instructions and written anew right after, in the same font whenever that
/// font has the letters. Everything else on the page stays exactly as it was, and is compared with how it looked before.
library;

import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:collection/collection.dart';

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
import 'scan_layout.dart';
import 'scan_sheet.dart';
import 'unseen_text.dart';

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

/// Several changes to one page at once.
class Several extends PageEdit {
  const Several(super.page, this.edits);
  final List<PageEdit> edits;
}

class EditReport {
  const EditReport(this.areas, {this.otherFont = false, this.madeRoom = false, this.runsInto = false});

  /// Where the results are, in page space. Nothing for what was removed.
  final List<PdfRect> areas;

  /// Whether the document's own font lacked letters, so a similar one was used.
  final bool otherFont;

  /// Whether what is below moved down, as the text got longer.
  final bool madeRoom;

  /// Whether the text now lies on top of something else, as there was no way to make room.
  final bool runsInto;
}

class _TooOdd extends EngineException {
  const _TooOdd() : super("This part of the page is built in a way Paddlefish can't change yet. Nothing was changed.");
}

const _still = Matrix(1, 0, 0, 1, 0, 0);

/// Writes a copy of [from] to [to] with one [edit] made. The copy has no password.
EditReport editPage({
  required String from,
  String? password,
  required PageEdit edit,
  required String to,
  required FontPaths fonts,
}) {
  EditReport make(PageEdit edit, {String? of, bool makeRoom = false}) => _make(
    from: of ?? from,
    password: of == null ? password : null,
    edit: edit,
    to: to,
    fonts: fonts,
    makeRoom: makeRoom,
  );
  if (edit is ChangeText && edit.dx == 0 && edit.dy == 0) {
    try {
      return make(edit, makeRoom: true);
    } on _TooOdd {
      // What is below may be harder to change than the text itself.
      return make(edit);
    }
  }
  if (edit is! Several) return make(edit);
  try {
    return make(edit);
  } on _TooOdd {
    // Some pages write a whole row of a table in one go. Its cells have to be changed one after another.
    final areas = <PdfRect>[], last = '$to.last';
    try {
      for (final (i, e) in edit.edits.indexed) {
        areas.addAll(make(e, of: i == 0 ? null : last).areas);
        if (i + 1 < edit.edits.length) File(to).renameSync(last);
      }
      return EditReport(areas);
    } finally {
      if (File(last).existsSync()) File(last).deleteSync();
    }
  }
}

EditReport _make({
  required String from,
  String? password,
  required PageEdit edit,
  required String to,
  required FontPaths fonts,
  required bool makeRoom,
}) {
  final work = '$to.edit';
  try {
    return withFile(from, password: password, (before) {
      saveDocument(before, work, keepSecurity: false, subsetFonts: false);
      final file = PlainPdf.parse(File(work).readAsBytesSync());
      final page = file.dictOf(PdfRef(file.pageNumbers[edit.page - 1]))!;
      final (report, areas) = withPage(before, edit.page, (seen) {
        final objects = objectsOn(seen), code = PageCode.of(file, page)..match(objects);
        final editor = _Editor(file, page, code, seen, objects, fonts, '$to.font', makeRoom: makeRoom);
        final (results, touched) = editor.make(edit);
        editor.finish();
        final contents = code.finish();
        page
          ..['/Resources'] = editor.tidy(contents)
          ..['/Contents'] = file.add(PdfData.pack(contents));
        final report = EditReport(
          [for (final r in results) editor.origin.toPage(r)],
          otherFont: editor.otherFont,
          madeRoom: editor.madeRoom,
          runsInto: editor.runsInto,
        );
        return (report, touched);
      });
      file.dropUnused();
      File(to).writeAsBytesSync(file.write(), flush: true);
      withFile(to, (after) {
        if (!looksTheSame(after, before, edit.page, areas)) throw const _TooOdd();
      });
      return report;
    });
  } catch (e) {
    if (File(to).existsSync()) File(to).deleteSync();
    if (e is CannotFollow) throw const _TooOdd();
    rethrow;
  } finally {
    if (File(work).existsSync()) File(work).deleteSync();
  }
}

/// Writes a copy of [from] to [to] in which the unseen text of scanned [pages] lies under the words that their pictures
/// show. Nothing looks any different. Returns how many words were put right. The copy has no password.
int settleScans({
  required String from,
  String? password,
  required List<int> pages,
  required String to,
  required FontPaths fonts,
}) => withFile(from, password: password, (before) {
  saveDocument(before, to, keepSecurity: false, subsetFonts: false);
  final file = PlainPdf.parse(File(to).readAsBytesSync()), numbers = file.pageNumbers;
  var settled = 0;
  for (final number in pages) {
    try {
      withPage(before, number, (seen) {
        final page = file.dictOf(PdfRef(numbers[number - 1]))!;
        final objects = objectsOn(seen), code = PageCode.of(file, page)..match(objects);
        final editor = _Editor(file, page, code, seen, objects, fonts, '$to.font', makeRoom: false);
        final words = editor.settle([
          for (final b in readScan(seen, objects, editor.letters, fonts))
            if (b.isLegible) b.describe(0, editor.origin),
        ]);
        if (words == 0) return;
        editor.finish();
        final contents = code.finish();
        page
          ..['/Resources'] = editor.tidy(contents)
          ..['/Contents'] = file.add(PdfData.pack(contents));
        settled += words;
      });
    } on CannotFollow {
      // An odd page stays as it is. The others needn't.
    }
  }
  file.dropUnused();
  File(to).writeAsBytesSync(file.write(), flush: true);
  withFile(to, (after) {
    for (final n in pages) {
      if (!looksTheSame(after, before, n, const [])) throw const _TooOdd();
    }
  });
  return settled;
});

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

/// Where the results of a change are, and all places that may look different now.
typedef _Done = (List<PdfRect>, List<PdfRect>);

/// One line. [breaks] counts the line ends typed just before it.
typedef _Row = ({double v, List<(_Unit, double)> units, int breaks});

class _Editor {
  _Editor(
    this.file,
    this.page,
    this.code,
    FPDF_PAGE seen,
    this.objects,
    this.fonts,
    this.work, {
    required this.makeRoom,
  }) : origin = PageOrigin.of(seen),
       letters = withTextPage(seen, lettersOf) {
    blocks = readBlocks(seen, objects, letters);
  }

  final PlainPdf file;
  final Map<String, Object> page;
  final PageCode code;
  final List<FPDF_PAGEOBJECT> objects;
  final FontPaths fonts;
  final String work;
  final PageOrigin origin;
  final List<Letter> letters;
  late final List<Block> blocks;

  /// Whether to move down what a longer text would run into.
  final bool makeRoom;
  bool otherFont = false, madeRoom = false, runsInto = false;

  /// Makes [edit]. Returns where the results are, and all places that may look different now.
  _Done make(PageEdit edit) => switch (edit) {
    Several(:final edits) => () {
      final done = [for (final e in edits) make(e)];
      return ([for (final d in done) ...d.$1], [for (final d in done) ...d.$2]);
    }(),
    ChangeText(:final block) => block.scan == null ? _changeText(edit) : _changeScan(edit, block.scan!),
    RemoveText(:final block) => make(ChangeText(edit.page, block, text: '')),
    AddText() => _addText(edit),
    ChangePicture() || SwapPicture() || RemovePicture() => _changePicture(edit),
    AddPicture(:final picture, :final to, :final turns) => () {
      final box = origin.toRaw(to);
      code.append('q ${_upright(box, turns)} cm ${code.adopt(pictureData(file, picture.bytes), prefix: '/Pic')} Do Q');
      return ([box], [box.inflate(1, 1)]);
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

  _Done _changeText(ChangeText edit) {
    final was = edit.block;
    _inks.clear();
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
    final old = <_Unit>[], gone = <Letter>{}, k = change.size / was.look.size;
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
        final advance = n + 1 < signs.length ? signs[n + 1].u - s.u : (glyph?.pen ?? 0) / k;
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
    if (text.isEmpty) return (const [], [before.inflate(margin, margin)]);

    // Write it again.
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
    if (edit.dx != 0 || edit.dy != 0) _carry(before, edit.dx, edit.dy);
    final touched = [before.inflate(margin, margin), area.inflate(margin * k, margin * k)];
    if (makeRoom && edit.dx == 0 && edit.dy == 0) {
      final pushed = _push(block, before, area);
      if (pushed == null) {
        runsInto = _hits(block, before, area);
      } else {
        for (final (down, thing) in pushed) {
          touched.addAll(_moveBy(thing, block.uy * down, -block.ux * down));
        }
        madeRoom = pushed.isNotEmpty;
      }
    }
    return ([area], touched);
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

    if (!changed && !reface && k == 1 && width == null) {
      return [for (var i = 0; i < block.length; i++) _rowOf(block, units, i, block.baseline(i))];
    }
    final isAlone = block.length == 1 && width == null && !text.contains('\n');
    // The blank edge of a last letter reaches a little past what can be seen of the line.
    final edge = [
      for (final (i, u) in old.indexed)
        if (u.line >= 0 && (i + 1 == old.length || old[i + 1].line != u.line)) u.u + u.advance - block.right,
    ].fold(0.0, max);
    final low = block.room.$1, high = block.room.$2 + edge;
    final last = block.length - 1, pitch = block.pitch * k;
    final top = block.baseline(0) - (last > 0 ? (k - 1) * 0.78 * block.look.size : 0);
    double baseline(int row) => k != 1 || block.emptyLines > 0
        ? top - row * pitch
        : row <= last
        ? block.baseline(row)
        : block.baseline(last) - (row - last) * pitch;
    var (first, left, right) = block.isLoose ? (low, low, high) : (block.left(0), block.left(1), block.right + edge);
    if (width != null) {
      final middle = (block.lowest + block.right) / 2;
      (first, left, right) = switch (block.align) {
        MarkupAlign.left => (block.left(0), block.lowest, block.lowest + width),
        MarkupAlign.center => (middle - width / 2, middle - width / 2, middle + width / 2),
        MarkupAlign.right => (block.right - width, block.right - width, block.right),
      };
    }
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
      if (from >= low - 0.5 && from + length <= high + 0.5) {
        return [
          (v: baseline(0), units: [for (final (x, at) in placed) (x, from + at)], breaks: 0),
        ];
      }
      return _flow(units, block, low, low, high, baseline, 0, pitch);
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

    final space = _spaceIn(units, isStretched: block?.isJustified ?? false);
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

  /// A plain space in the font most of [units] use. If the lines were stretched, the extra room between words was part of
  /// that.
  _Unit _spaceIn(List<_Unit> units, {required bool isStretched}) {
    final glyph = units.map((u) => u.glyph).nonNulls.first, ink = glyph.ink;
    if (glyph.face != null) return _newUnit(0x20, ink, ours: true);
    // Some documents have no spaces at all, and just start the next word further on.
    if (ink.font?.codeFor(' ') == null) return _Unit(' ', null, ink.look.size * 0.26);
    final unit = _newUnit(0x20, ink);
    return isStretched ? _Unit(' ', unit.glyph, unit.glyph!.pen + ink.spacing) : unit;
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

  _Done _addText(AddText edit) {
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
    return ([area], [area.inflate(edit.look.size / 2, edit.look.size / 2)]);
  }

  // Making room -------------------------------------------------------------------------------------------------------

  /// What has to move down, and by how much, now that [block] takes up [after] and not [before]. Whatever is below keeps
  /// its distance, down to the first gap that can take the rest. Null if something in the way can't be moved.
  List<(double, Object)>? _push(Block block, PdfRect before, PdfRect after) {
    final (ux, uy) = (block.ux, block.uy);
    if ((ux * uy).abs() > 1e-3) return const [];
    PdfRect turned(PdfRect r) => around([
      for (final x in [r.left, r.right])
        for (final y in [r.bottom, r.top]) (x * ux + y * uy, y * ux - x * uy),
    ]);
    final was = turned(before), now = turned(after), size = block.look.size;
    if (now.bottom > was.bottom - 0.5) return const [];
    bool isBelow(PdfRect r) => r.top <= was.bottom + size * 0.35;
    final all = <(PdfRect, Object)>[
      for (final b in blocks)
        if (b != block) (turned(b.area), b),
      for (final (i, box) in picturesOn(objects).indexed)
        if (box != null) (turned(box), i),
    ];
    final things = all.where((t) => isBelow(t.$1)).sortedBy((t) => -t.$1.top), paper = origin.along(-uy, ux);
    final pushed = <(PdfRect, double, Object?)>[(was.merge(now), was.bottom - now.bottom, null)];
    for (final (box, thing) in things) {
      var need = 0.0;
      for (final (above, by, what) in pushed) {
        if (above.left >= box.right || box.left >= above.right) continue;
        final gap = (what == null ? was.bottom : above.bottom) - box.top;
        need = max(need, by - max(0, gap - size * 2));
      }
      // The foot of the page stays where it is.
      if (need > 0.5 && box.bottom > paper.$1 + 50) pushed.add((box, need, thing));
    }
    pushed.removeAt(0);
    if (pushed.isEmpty) return const [];

    // A bullet or number in front of a line goes with it.
    for (final (box, thing) in things) {
      if (thing is! Block || thing.text.length > 4 || pushed.any((p) => p.$3 == thing)) continue;
      for (final (line, by, what) in [...pushed]) {
        final gap = line.left - box.right;
        if (what is! Block || (line.top - box.top).abs() > size * 0.4 || gap < 0 || gap > size * 3) continue;
        pushed.add((box, by, thing));
        break;
      }
    }
    final moved = {for (final p in pushed) p.$3};
    final paths = [for (final (box, by, _) in pushed) box.merge(box.translate(0, -by))];
    final swept = [...paths, was.merge(now)].reduce((a, b) => a.merge(b));
    bool isInTheWay(PdfRect r) => paths.any((p) => touch(p, r));
    if (pushed.any((p) => p.$1.bottom - p.$2 < paper.$1 + 30)) return null;
    for (final (box, thing) in all) {
      if (moved.contains(thing)) continue;
      // The rest of a row would stay behind.
      final isRowMate =
          thing is Block &&
          thing.length == 1 &&
          pushed.any((p) => p.$3 is Block && (p.$3! as Block).length == 1 && (p.$1.top - box.top).abs() < size * 0.1);
      final wasThere = pushed.any((p) => touch(p.$1, box));
      if (isRowMate || !wasThere && isInTheWay(box.inflate(-0.5, -0.5))) return null;
    }
    // Lines and boxes can't be moved. One that is behind all of it is no trouble.
    for (final box in _drawnBoxes().map(turned)) {
      final isBehind =
          box.left <= swept.left + 1 &&
          box.right >= swept.right - 1 &&
          box.bottom <= swept.bottom + 1 &&
          box.top >= swept.top - 1;
      if (!isBehind && isInTheWay(box)) return null;
    }
    if (_marks().any((m) => m.$3 && isInTheWay(turned(m.$2)))) return null;
    return [for (final (_, by, thing) in pushed) (by, thing!)];
  }

  /// The boxes of all lines, shapes and nested drawings.
  List<PdfRect> _drawnBoxes() => using((a) {
    final l = a<Float>(), b = a<Float>(), r = a<Float>(), t = a<Float>();
    return [
      for (final o in objects)
        if (!const {FPDF_PAGEOBJ_TEXT, FPDF_PAGEOBJ_IMAGE}.contains(pdf.FPDFPageObj_GetType(o)) &&
            pdf.FPDFPageObj_GetBounds(o, l, b, r, t) != 0)
          // Lines have no height of their own.
          PdfRect(l.value, t.value, r.value, b.value).inflate(0.3, 0.3),
    ];
  });

  /// Whether [block] covers something at [after] that it didn't at [before].
  bool _hits(Block block, PdfRect before, PdfRect after) {
    final size = block.look.size, now = after.inflate(-size * 0.1, -size * 0.2);
    bool isNew(PdfRect r) => touch(r, now) && !touch(r, before);
    return blocks.any((b) => b != block && [for (var i = 0; i < b.length; i++) b.boxOf(i)].any(isNew)) ||
        picturesOn(objects).nonNulls.any(isNew);
  }

  /// Moves a [Block], or the picture with that number. Returns the places that may look different now.
  List<PdfRect> _moveBy(Object thing, double dx, double dy) {
    if (thing is Block) return _changeText(ChangeText(0, thing.describe(0, origin), dx: dx, dy: dy)).$2;
    final box = origin.toPage(picturesOn(objects)[thing as int]!);
    return _changePicture(
      ChangePicture(
        0,
        PagePicture(index: thing, rect: box),
        to: box.translate(dx, dy),
      ),
    ).$2;
  }

  /// The notes, links and fields that lie on the page: each with its box, and whether it is a field.
  Iterable<(Map<String, Object>, PdfRect, bool)> _marks() sync* {
    if (file.resolve(page['/Annots']) case final List<Object> marks) {
      for (final m in marks) {
        final mark = file.dictOf(m), box = file.resolve(mark?['/Rect']);
        if (mark == null || box is! List<Object> || box.length != 4) continue;
        final [a, b, c, d] = [for (final v in box) asNumber(file.resolve(v))];
        yield (mark, around([(a, b), (c, d)]), '${file.resolve(mark['/Subtype'])}' == '/Widget');
      }
    }
  }

  static PdfAtom _number(double v) => PdfAtom(v.toStringAsFixed(3));

  /// Takes links and marks along that lie on what moved away from [box].
  void _carry(PdfRect box, double dx, double dy) {
    for (final (mark, r, isField) in [..._marks()]) {
      final x = (r.left + r.right) / 2, y = (r.bottom + r.top) / 2;
      final isOn = x > box.left && x < box.right && y > box.bottom && y < box.top;
      if (!isOn || isField || r.width > box.width + 12 || r.height > box.height + 12) continue;
      Object shifted(Object value) {
        final list = file.resolve(value);
        if (list is! List<Object>) return value;
        if (list.isEmpty || file.resolve(list.first) is List<Object>) return [for (final l in list) shifted(l)];
        return [for (final (i, v) in list.indexed) _number(asNumber(file.resolve(v)) + (i.isEven ? dx : dy))];
      }

      for (final key in const ['/Rect', '/QuadPoints', '/InkList', '/L', '/Vertices', '/CL']) {
        if (mark[key] case final places?) mark[key] = shifted(places);
      }
    }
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

  // Scans -------------------------------------------------------------------------------------------------------------

  /// Pictures with words in them that changed, by their number on the page.
  final _scans = <int, ScanSheet>{};
  late final _unseen = UnseenText(file);
  bool _hasSaid = false;

  _Done _changeScan(ChangeText edit, ScanText scan) {
    final block = edit.block, sheet = _scans[scan.picture] ??= _openScan(scan.picture);
    final text = (edit.text ?? block.text).replaceAll('\r\n', '\n').trimRight(), look = edit.look ?? block.look;
    if (text != block.text && text.isNotEmpty && !block.canType) {
      throw const EngineException("Some of these letters can't be read, so this text can't be changed.");
    }
    final words = text.isEmpty
        ? const <PlacedWord>[]
        : placeWords(block, text, look, fonts, dx: edit.dx, dy: edit.dy, width: edit.width);
    final staying = {
      for (final w in words)
        if (w.old case final old?
            when (w.start - old.start).abs() < 0.1 && (w.base - scan.baselines[old.line]).abs() < 0.1)
          old,
    };
    final going = scan.words.where((w) => !staying.contains(w)).toList();
    if (going.isEmpty && words.every((w) => w.old != null)) return ([origin.toRaw(block.rect)], const []);
    final set = [
          for (final w in words)
            if (!staying.contains(w.old)) w,
        ],
        kept = {for (final w in words) ?w.old};
    final isClear = sheet.change(
      scan,
      block.look.size,
      redrawn: {
        for (final w in going.sorted((a, b) => b.text.length - a.text.length).take(4))
          w: ?DrawnWord.of(w.text, block.look, fonts),
      },
      gone: [
        for (final w in going)
          if (!kept.contains(w)) w,
      ],
      moved: {for (final w in set) ?w.old: (start: w.start, end: w.end, base: w.base)},
      fresh: [
        for (final w in set)
          if (w.drawn case final drawn?) (word: drawn, look: look, at: (start: w.start, end: w.end, base: w.base)),
      ],
    );
    if (!isClear) runsInto = true;

    // What the page says has to match what it shows. All of it is said anew, in one go, so that it can be searched.
    final size = look.size;
    _say([
      for (final row in groupBy(words, (w) => w.row).values)
        _lineOf([for (final w in row) (text: w.text, start: w.start, end: w.end)], scan, row.first.base, size),
    ], instead: scan.words);

    PdfRect box(double start, double end, double base, double size) => around([
      for (final (u, v) in [
        (start, base - size * 0.22),
        (end, base - size * 0.22),
        (end, base + size * 0.78),
        (start, base + size * 0.78),
      ])
        (u * scan.ux - v * scan.uy, u * scan.uy + v * scan.ux),
    ]);
    return (
      [if (words.isNotEmpty) words.map((w) => box(w.start, w.end, w.base, size)).reduce((a, b) => a.merge(b))],
      [
        for (final w in going)
          box(w.start, w.end, scan.baselines[w.line], block.look.size).inflate(size * 0.3, size * 0.3),
        for (final w in set) box(w.start, w.end, w.base, size).inflate(size * 0.3, size * 0.3),
      ],
    );
  }

  /// Says again what [blocks] say, right under where their pictures show it. Returns how many words that were.
  int settle(List<TextBlock> blocks) {
    final words = [for (final b in blocks) ...?b.scan?.words];
    if (words.isEmpty) return 0;
    _say(
      [
        for (final b in blocks)
          if (b.scan case final scan?)
            for (final MapEntry(key: line, value: own) in groupBy(scan.words, (w) => w.line).entries)
              _lineOf(
                [for (final w in own) (text: w.text, start: w.start, end: w.end)],
                scan,
                scan.baselines[line],
                b.look.size,
              ),
      ],
      instead: words,
      clears: true,
    );
    return words.length;
  }

  static UnseenLine _lineOf(List<UnseenWord> words, ScanText scan, double base, double size) =>
      (words: words, ux: scan.ux, uy: scan.uy, low: base - size * 0.22, high: base + size * 0.78);

  /// Puts [lines] of unseen text on the page, [instead] of some that is there. [clears] all blanks between that, too.
  void _say(List<UnseenLine> lines, {required List<ScanWord> instead, bool clears = false}) {
    final modes = <int, int>{};
    bool isUnseen(Letter l) =>
        l.object != 0 &&
        (modes[l.object] ??= pdf.FPDFTextObj_GetTextRenderMode(Pointer.fromAddress(l.object)).value) == 3;
    final said = {
      for (final l in letters)
        if (isUnseen(l) && (clears && l.isBlank || instead.any((w) => _isWithin(l.box, w.box)))) l,
    };
    final spoken = {for (final l in said) l.object}, done = <int>{};
    Show? last;
    for (final (i, s) in code.shows.indexed) {
      if (done.contains(i) || !spoken.contains(s.object.address)) continue;
      final found = code.lettersIn(i, letters);
      if (found == null) throw const CannotFollow();
      last = s;
      final marked = [for (final l in found) l != null && said.contains(l)];
      PageCode.widen(marked, found);
      s.labels.forEach(code.silence);
      done.addAll(code.strike(i, marked, found, skip: done).keys);
    }
    if (last == null) return;
    code.putAfter(last, _unseen.write(code, lines));
    _hasSaid = true;
  }

  static bool _isWithin(PdfRect letter, PdfRect word) {
    final x = (letter.left + letter.right) / 2, y = (letter.top + letter.bottom) / 2;
    return x > word.left - 0.01 && x < word.right + 0.01 && y > word.bottom - 0.01 && y < word.top + 0.01;
  }

  ScanSheet _openScan(int index) {
    const layered = EngineException(
      "The words on this page are part of a picture in layers, which Paddlefish can't change yet. You can add text on top.",
    );
    if (picturesOn(objects).length != code.pictures.length) throw const CannotFollow();
    final Drawn(:data, :pen) = code.pictures[index];
    if (data == null) throw const CannotFollow();
    final hides = const ['/SMask', '/Mask', '/ImageMask'].map((k) => file.resolve(data.dict[k]));
    if (hides.any((v) => v != null && '$v' != 'false')) throw layered;
    final photos = [
      for (final o in objects)
        if (pdf.FPDFPageObj_GetType(o) == FPDF_PAGEOBJ_IMAGE) o,
    ];
    final picture = pixelsOf(photos[index]);
    if (picture == null) throw const CannotFollow();
    return ScanSheet(picture, pen.ctm);
  }

  /// Puts what is gathered while changing things into the page.
  void finish() {
    for (final MapEntry(key: index, value: ScanSheet(:picture)) in _scans.entries) {
      final Drawn(:op, :data) = code.pictures[index];
      _dropped.add('${op.args.first}');
      code.put(op.start, op.end, '${code.adopt(scanData(picture, data!.dict), prefix: '/Pic')} Do');
    }
    if (_hasSaid) _unseen.finish();
  }

  // Pictures ----------------------------------------------------------------------------------------------------------

  /// Fills [box] with a picture that reads upright after [turns] quarter turns.
  static Matrix _upright(PdfRect box, int turns) {
    final t = Turn(box, turns);
    final ((x, y), (rx, ry), (tx, ty)) = (t.map(0, 0), t.map(t.width, 0), t.map(0, t.height));
    return Matrix(rx - x, ry - y, tx - x, ty - y, x, y);
  }

  _Done _changePicture(PageEdit edit) {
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
      return (const [], [from.inflate(1, 1)]);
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
      return ([box], [from.inflate(1, 1)]);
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
    if (!change.turn && (to.width - from.width).abs() + (to.height - from.height).abs() < 0.1) {
      _carry(from, to.left - from.left, to.bottom - from.bottom);
    }
    return ([to], [from.inflate(1, 1), to.inflate(1, 1)]);
  }
}
