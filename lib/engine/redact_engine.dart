/// Taking things out of a document for good.
///
/// Each page is cut as exactly as possible: only the covered letters, shapes and image pixels go (see cutter.dart). Then
/// the page is drawn and compared with how it looked before. If anything outside the boxes changed, or something under a box could not be
/// cut, the page becomes a picture with the boxes painted in, which can hide nothing. At the end the finished file is
/// opened again and checked.
library;

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';

import 'package:collection/collection.dart';
import 'package:image/image.dart' as img;
import 'package:pdfrx_engine/pdfrx_engine.dart' show PdfOutlineNode, PdfRect;

import 'chapters.dart';
import 'cutter.dart';
import 'image_objects.dart';
import 'letter_cover.dart';
import 'markup_engine.dart' show deleteMarkup, takeOff;
import 'native.dart';
import 'page_code.dart';
import 'page_look.dart';
import 'plain_pdf.dart';
import 'read_engine.dart' show hasSlipped;
import 'scrub.dart';
import 'tidy.dart';

/// What to take out: boxes by page number, in page space, and [marks] by page number and id, which go without what is
/// below them. [words] are those the reader picked. They are looked for elsewhere, like anything telling under a box.
class Redaction {
  const Redaction(this.areas, {this.marks = const {}, this.words = const {}});
  final Map<int, List<PdfRect>> areas;
  final Map<int, Set<String>> marks;
  final Set<String> words;
}

class RedactionReport {
  const RedactionReport({
    required this.pictured,
    required this.trimmed,
    required this.elsewhere,
    required this.attachments,
    required this.painted,
    required this.unsearched,
    this.links = 0,
  });

  /// Pages that had to become pictures.
  final List<int> pictured;

  /// Pages that held something beyond their edges, such as what was cropped away.
  final List<int> trimmed;

  /// Redacted words that also appear where nobody marked them, with the pages they are on. For a full name, also its parts.
  final Map<String, List<int>> elsewhere;

  /// Files that were tucked inside the document.
  final int attachments;

  /// The page of each box that covers part of a picture, and no words that are known. Only people can tell whether such a
  /// box covers enough.
  final List<int> painted;

  /// Pages with pictures or drawings in which nobody looked for the redacted words. Empty if there were no such words.
  final List<int> unsearched;

  /// Links that led to an address with redacted words in it.
  final int links;
}

/// Writes a copy of [from] to [to] without anything [what] covers, and without hidden details, which includes what lies
/// beyond the edges of the pages. The copy has no password.
RedactionReport redactFile({required String from, String? password, required Redaction what, required String to}) {
  final work = '$to.cut', trimmed = <int>[];
  try {
    // First whatever lies on top of the pages, which PDFium handles well. The rest needs the file as plain data.
    final areas = <int, List<PdfRect>>{}, tight = <int, List<PdfRect>>{}, under = <int, Set<String>>{};
    final painted = <int>[], slipped = <int>{};
    var chapters = const <PdfOutlineNode>[];
    final attachments = withFile(from, password: password, (doc) {
      what.areas.forEach((number, rects) {
        withPage(doc, number, (page) {
          final origin = PageOrigin.of(page);
          final raw = [for (final r in rects) origin.toRaw(r)], isAdrift = hasSlipped(page);
          final words = isAdrift ? [for (final _ in raw) const <_Word>[]] : _scannedWords(page, raw);
          final pictures = _picturesOn(page), all = <PdfRect>[], near = [...raw, ...words.flattened.map((w) => w.box)];
          final said = isAdrift ? const <String>{} : _wordsUnder(page, near);
          final look = words.every((w) => w.isEmpty) ? null : LetterCover(page);
          for (final (i, r) in raw.indexed) {
            if (pictures.any((p) => touch(p, r)) && (isAdrift || _wordsUnder(page, [r]).isEmpty)) painted.add(number);
            all.add(r);
            for (final (:box, :turned) in words[i]) {
              final seen = look!.around(box, turned: turned), more = min(box.width, box.height) * 0.12;
              if (seen == null) painted.add(number);
              final grown = seen ?? box.inflate(more, more);
              // A box around words becomes a larger one. One that somebody drew around more stays as it is.
              final isAbout = r.width < grown.width * 1.3 && r.height < grown.height * 1.6;
              isAbout ? all.last = r.merge(grown) : all.add(grown);
            }
          }
          // An answer in a form goes whole, so its box grows to match.
          final fields = _removeMarks(page, all);
          areas[number] = all..addAll(fields);
          tight[number] = [...near, ...fields];
          // Behind some scans the words are not where they are seen. Then nobody can say which of them the boxes cover.
          if (isAdrift) slipped.add(number);
          under[number] = said;
        });
      });
      what.marks.forEach((number, ids) {
        withPage(doc, number, (page) {
          for (final id in ids) {
            deleteMarkup(page, id);
          }
        });
      });
      chapters = readChapters(doc);
      for (var n = 1; n <= pdf.FPDF_GetPageCount(doc); n++) {
        withPage(doc, n, (page) => _removeMarks(page, beyond(_sheet(page)), edges: true));
      }
      saveDocument(doc, work, keepSecurity: false, subsetFonts: false);
      return max(0, pdf.FPDFDoc_GetAttachmentCount(doc));
    });
    final file = PlainPdf.parse(File(work).readAsBytesSync()), pages = file.pageNumbers;
    Map<String, Object> pageOf(int number) => file.dictOf(PdfRef(pages[number - 1]))!;

    // Then the pages themselves. Letters lying on top of others hide those from PDFium, so look again until all is gone.
    // A letter half under a box goes whole, so the painted boxes grow to match.
    final boxes = {
      for (final MapEntry(:key, :value) in areas.entries) key: [...value],
    };
    final failed = {...slipped}, replaced = <int>{};
    void cutUntilGone(Set<int> left, int? Function(int number, FPDF_PAGE page, bool first) cut) {
      for (var pass = 0; left.isNotEmpty; pass++) {
        if (pass > 6) {
          failed.addAll(left);
          break;
        }
        withFile(work, (doc) {
          for (final n in left.toList()) {
            final count = withPage(doc, n, (page) => cut(n, page, pass == 0));
            if (count == null) failed.add(n);
            if (count == null || count == 0) left.remove(n);
          }
        });
        file.save(work);
      }
    }

    cutUntilGone(
      areas.keys.toSet()..removeAll(failed),
      (n, page, first) =>
          cutPage(file, pageOf(n), page, areas[n]!, boxes[n]!, first: first, replaced: replaced, said: tight[n]),
    );

    // The same for whatever is beyond the edges, where nothing has to be covered up.
    final cropped = <int, PdfRect>{};
    withFile(work, (doc) {
      for (var n = 1; n <= pages.length; n++) {
        withPage(doc, n, (page) {
          final sheet = _sheet(page), media = _mediaBox(file, pageOf(n));
          if (media != null && covered(media, [sheet]) < 0.998) cropped[n] = sheet;
          if (cropped.containsKey(n) || _hasBeyond(page, beyond(sheet))) trimmed.add(n);
        });
      }
    });
    cutUntilGone(
      trimmed.toSet()..removeAll(failed),
      (n, page, first) => cutPage(
        file,
        pageOf(n),
        page,
        beyond(_sheet(page)),
        [],
        first: first,
        replaced: replaced,
        edges: true,
        bleed: !cropped.containsKey(n),
      ),
    );

    withFile(from, password: password, (original) {
      final changed = {...areas.keys, ...trimmed};
      withFile(work, (doc) {
        for (final n in changed) {
          if (failed.contains(n)) continue;
          // A letter with only a sliver in sight went too, so the very edge may differ.
          final edges = trimmed.contains(n) ? beyond(withPage(doc, n, _sheet)) : const <PdfRect>[];
          if (!looksTheSame(doc, original, n, [...?boxes[n], ...edges])) failed.add(n);
        }
      });
      for (final n in changed) {
        if (failed.contains(n)) {
          final used = file.dictOf(file.dictOf(file.inherited(pageOf(n), '/Resources'))?['/XObject']);
          replaced.addAll(used?.values.whereType<PdfRef>().map((r) => r.number) ?? const []);
          _picture(file, pageOf(n), original, n, boxes[n] ?? const []);
        }
        if (boxes[n] case final painted?) coverPage(file, pageOf(n), smoothed(areas[n]!, painted));
      }
    });
    // With nothing left beyond them, the edges of the page are its real size.
    cropped.forEach((n, sheet) {
      final page = pageOf(n)..removeWhere((key, _) => const {'/BleedBox', '/TrimBox', '/ArtBox'}.contains(key));
      page['/MediaBox'] = page['/CropBox'] = <Object>[sheet.left, sheet.bottom, sheet.right, sheet.top];
    });
    dropReplaced(file, replaced);
    final words = {...what.words, for (final some in under.values) ...some.where(_isTelling)};
    tidyFields(file, keepsHidden: false);
    final parts = {for (final w in words) ..._nameParts(w)};
    final links = scrub(file, covered: under, words: words, parts: parts, chapters: chapters);
    file.save(to);
    final (:elsewhere, :unsearched) = _prove(to, what.areas, words, saidOnTop(file));
    return RedactionReport(
      pictured: failed.toList()..sort(),
      trimmed: trimmed,
      elsewhere: elsewhere,
      attachments: attachments,
      painted: painted..sort(),
      unsearched: unsearched,
      links: links,
    );
  } catch (_) {
    if (File(to).existsSync()) File(to).deleteSync();
    rethrow;
  } finally {
    if (File(work).existsSync()) File(work).deleteSync();
  }
}

/// Where a word is, and whether it runs up or down the page.
typedef _Word = ({PdfRect box, bool turned});

/// The words on a scan that each of [areas] touches, whole. Behind a scan is unseen text, whose letters are only roughly
/// where the picture shows them, so a box around some of them could leave others in sight.
List<List<_Word>> _scannedWords(FPDF_PAGE page, List<PdfRect> areas) => withTextPage(page, (text) {
  final known = <int, bool>{}, isOnItsSide = pdf.FPDFPage_GetRotation(page).isOdd;
  bool isUnseen(Letter l) => l.object != 0 && !l.isBlank && (known[l.object] ??= isUnseenText(l.object));
  bool isApart(Letter a, Letter b) => (a.x - b.x).abs() + (a.y - b.y).abs() > b.box.height * 3;
  final words = lettersOf(text).splitBetween((a, b) => !isUnseen(a) || !isUnseen(b) || isApart(a, b));
  return [
    for (final area in areas)
      words.where((w) => isUnseen(w.first) && w.any((l) => l.isUnder([area]))).fold(<_Word>[], (out, w) {
        final box = w.map((l) => l.box).reduce((a, b) => a.merge(b)), last = out.lastOrNull?.box;
        final turned = w.length < 2 ? isOnItsSide : (w.last.y - w.first.y).abs() > (w.last.x - w.first.x).abs();
        // Words side by side under one box stay under one box.
        final isNext =
            last != null &&
            (box.center.y - last.center.y).abs() < min(box.width, box.height) * 0.12 &&
            box.left - last.right < box.height;
        isNext ? out.last = (box: last.merge(box), turned: turned) : out.add((box: box, turned: turned));
        return out;
      }),
  ];
});

/// All that is drawn on [page], drawings inside drawings too, and where.
List<(FPDF_PAGEOBJECT, PdfRect)> _drawnOn(FPDF_PAGE page) => using((a) {
  final l = a<Float>(), b = a<Float>(), r = a<Float>(), t = a<Float>(), all = <(FPDF_PAGEOBJECT, PdfRect)>[];
  void look(Iterable<FPDF_PAGEOBJECT> objects, Matrix at, int depth) {
    for (final o in objects) {
      if (pdf.FPDFPageObj_GetType(o) == FPDF_PAGEOBJ_FORM) {
        if (depth > 12) continue;
        look(
          [for (var i = 0; i < pdf.FPDFFormObj_CountObjects(o); i++) pdf.FPDFFormObj_GetObject(o, i)],
          Matrix.of(o).then(at),
          depth + 1,
        );
      } else if (pdf.FPDFPageObj_GetBounds(o, l, b, r, t) != 0) {
        all.add((o, at.box(PdfRect(l.value, t.value, r.value, b.value))));
      }
    }
  }

  look(objectsOn(page), const Matrix(1, 0, 0, 1, 0, 0), 0);
  return all;
});

/// Where the pictures on [page] are.
List<PdfRect> _picturesOn(FPDF_PAGE page) => [
  for (final (o, place) in _drawnOn(page))
    if (pdf.FPDFPageObj_GetType(o) == FPDF_PAGEOBJ_IMAGE) place,
];

/// Whether something is drawn on [page] outside [areas] that could be words turned into shapes, as programs for posters
/// and some printer drivers make them. A few letters have more curves than tables and charts do.
bool _hasShapesLikeWords(FPDF_PAGE page, List<PdfRect> areas) {
  var curves = 0;
  for (final (o, place) in _drawnOn(page)) {
    if (pdf.FPDFPageObj_GetType(o) != FPDF_PAGEOBJ_PATH || covered(place, areas) > 0.95) continue;
    for (var i = 0, n = pdf.FPDFPath_CountSegments(o); i < n; i++) {
      if (pdf.FPDFPathSegment_GetType(pdf.FPDFPath_GetPathSegment(o, i)) != FPDF_SEGMENT_BEZIERTO) continue;
      // Three points each.
      if (++curves >= 150) return true;
    }
  }
  return false;
}

/// What [areas] cover, line by line.
Set<String> _wordsUnder(FPDF_PAGE page, List<PdfRect> areas) => withTextPage(page, (text) {
  final out = <String>{}, line = StringBuffer();
  void end() {
    if ('$line'.trim() case final words when words.isNotEmpty) out.add(words);
    line.clear();
  }

  for (final l in lettersOf(text)) {
    if (l.isBlank && l.code != 0x0A && l.code != 0x0D) {
      if (line.isNotEmpty) line.write(' ');
    } else if (l.isUnder(areas)) {
      line.writeCharCode(l.code);
    } else {
      end();
    }
  }
  end();
  return out;
});

/// Whether [words] say something about someone wherever they appear: a number, an address, a name.
bool _isTelling(String words) =>
    words.length <= 60 && (words.contains('@') || words.contains(RegExp(r'\d{3}')) || _nameParts(words).isNotEmpty);

/// "Marion" and "Kessler" for "Marion Kessler". Empty for anything that doesn't look like a name.
List<String> _nameParts(String words) {
  final parts = words.split(RegExp(r'[\s,]+')).where((p) => p.isNotEmpty).toList(),
      name = RegExp(r"^\p{Lu}[\p{L}'’-]*\.?$", unicode: true);
  return parts.length < 2 || parts.length > 4 || !parts.every(name.hasMatch)
      ? const []
      : [
          for (final p in parts)
            if (p.length > 2 && !p.endsWith('.')) p,
        ];
}

/// The part of the paper that shows.
PdfRect _sheet(FPDF_PAGE page) {
  final o = PageOrigin.of(page);
  return PdfRect(o.x, o.y + o.height, o.x + o.width, o.y);
}

PdfRect? _mediaBox(PlainPdf file, Map<String, Object> page) {
  final box = file.inherited(page, '/MediaBox');
  if (box is! List<Object> || box.length != 4) return null;
  final v = [for (final v in box) asNumber(file.resolve(v))];
  return PdfRect(min(v[0], v[2]), max(v[1], v[3]), max(v[0], v[2]), min(v[1], v[3]));
}

/// Whether anything on [page] is wholly within [areas], where it can't be seen.
bool _hasBeyond(FPDF_PAGE page, List<PdfRect> areas) =>
    withTextPage(page, (text) => lettersOf(text).any((l) => l.isBeyond(areas))) ||
    using((a) {
      final l = a<Float>(), b = a<Float>(), r = a<Float>(), t = a<Float>();
      return objectsOn(page).any(
        (o) =>
            pdf.FPDFPageObj_GetType(o) != FPDF_PAGEOBJ_TEXT &&
            pdf.FPDFPageObj_GetBounds(o, l, b, r, t) != 0 &&
            covered(PdfRect(l.value, t.value, r.value, b.value), areas) > 0.999,
      );
    });

/// Marks, links and form fields under a box go completely, with whatever they say. At the [edges] of the page only those
/// that can't be seen at all. Returns where the fields were.
List<PdfRect> _removeMarks(FPDF_PAGE page, List<PdfRect> areas, {bool edges = false}) => using((a) {
  final r = a<FS_RECTF>(), fields = <PdfRect>[];
  for (var i = pdf.FPDFPage_GetAnnotCount(page) - 1; i >= 0; i--) {
    final annot = pdf.FPDFPage_GetAnnot(page, i);
    if (annot == nullptr) continue;
    var gone = false;
    try {
      if (pdf.FPDFAnnot_GetRect(annot, r) != 0) {
        final box = PdfRect(
          min(r.ref.left, r.ref.right),
          max(r.ref.top, r.ref.bottom),
          max(r.ref.left, r.ref.right),
          min(r.ref.top, r.ref.bottom),
        );
        // The note that belongs to a mark is often parked beside the page. It says nothing the mark doesn't.
        gone = edges
            ? covered(box, areas) > 0.95 && pdf.FPDFAnnot_GetSubtype(annot) != FPDF_ANNOT_POPUP
            : areas.any((area) => isOn(area, box));
        if (gone && pdf.FPDFAnnot_GetSubtype(annot) == FPDF_ANNOT_WIDGET) fields.add(box);
      }
      if (gone && !edges && pdf.FPDFAnnot_GetSubtype(annot) == FPDF_ANNOT_WIDGET) {
        // The form keeps its own list of fields, which would keep the answer and the drawing of it. See [tidyFields].
        pdf.FPDFAnnot_SetStringValue(annot, a.bytes(redactedMark), a.wide('1'));
      }
    } finally {
      pdf.FPDFPage_CloseAnnot(annot);
    }
    if (gone && !takeOff(page, i)) {
      throw const EngineException('An annotation in a redacted place could not be removed. No changes were made.');
    }
  }
  return fields;
});

/// Whether [area] covers part of [mark], and doesn't merely graze it the way a box on the next line does. Then the mark or
/// form field goes as a whole.
bool isOn(PdfRect area, PdfRect mark) {
  if (!touch(area, mark)) return false;
  final across = min(area.right, mark.right) - max(area.left, mark.left);
  final down = min(area.top, mark.top) - max(area.bottom, mark.bottom);
  return across > min(2, mark.width / 4) && down > min(2, mark.height / 4);
}

// Checking and falling back -------------------------------------------------------------------------------------------

/// Reads the finished file back. Throws if anything is left under a box, and says which of [words] are still elsewhere,
/// also in what comments and form answers say [onTop], and on which pages they could be in a picture.
({Map<String, List<int>> elsewhere, List<int> unsearched}) _prove(
  String path,
  Map<int, List<PdfRect>> boxes,
  Set<String> words,
  Map<int, String> onTop,
) => withFile(path, (doc) {
  final elsewhere = <String, List<int>>{}, unsearched = <int>[], whole = {for (final w in words) w: Loose(w)};
  final parts = {
    for (final w in words)
      for (final p in _nameParts(w)) p: Loose(p),
  }..removeWhere((p, _) => whole.containsKey(p));
  for (var number = 1; number <= pdf.FPDF_GetPageCount(doc); number++) {
    withPage(doc, number, (page) {
      final origin = PageOrigin.of(page);
      final areas = [for (final r in boxes[number] ?? const <PdfRect>[]) origin.toRaw(r)];
      withTextPage(page, (text) {
        final letters = lettersOf(text);
        if (whole.isNotEmpty) {
          // Smaller ones are logos and the like. One with words over it is a scan that has been read.
          final least = origin.width * origin.height * 0.03;
          final unread = _picturesOn(page).where(
            (p) =>
                p.width * p.height > least &&
                covered(p, areas) < 0.95 &&
                !letters.any((l) => !l.isBlank && l.isUnder([p])),
          );
          if (unread.isNotEmpty || _hasShapesLikeWords(page, areas)) unsearched.add(number);
        }
        if (letters.any((l) => l.isUnder(areas))) {
          throw EngineException('Some content on page $number could not be removed. No changes were made.');
        }
        final outside = beyond(_sheet(page));
        if (letters.any((l) => l.isBeyond(outside))) {
          throw EngineException(
            'Some content outside the visible area of page $number could not be removed. No changes were made.',
          );
        }
        var all = '${String.fromCharCodes([for (final l in letters) l.code])} | ${onTop[number] ?? ''}';
        for (final some in [whole, parts]) {
          some.forEach((word, loose) {
            if (loose.isIn(all)) (elsewhere[word] ??= []).add(number);
          });
          // A part of a name only counts where the whole of it isn't.
          all = whole.values.fold(all, (text, w) => w.replaceIn(text, (_) => ' | '));
        }
      });
    });
  }
  return (elsewhere: elsewhere, unsearched: unsearched);
});

/// Replaces everything on the page with one picture of it, boxes painted in.
void _picture(PlainPdf file, Map<String, Object> page, FPDF_DOCUMENT original, int number, List<PdfRect> areas) {
  final origin = withPage(original, number, PageOrigin.of);
  // Sharp enough to print, without letting a poster eat all the memory.
  final scale = min(200 / 72, 3600 / max(origin.width, origin.height));
  final picture = drawPage(original, number, scale);
  blacken(picture, Matrix(origin.width, 0, 0, origin.height, origin.x, origin.y), areas);
  final name = file.add(PdfData(jpegDict(picture.width, picture.height), img.encodeJpg(picture, quality: 88)));
  page
    ..['/Resources'] = {
      '/XObject': <String, Object>{'/Page': name},
    }
    ..['/Contents'] = file.add(
      PdfData.pack(ascii.encode('q ${origin.width} 0 0 ${origin.height} ${origin.x} ${origin.y} cm /Page Do Q')),
    );
}
