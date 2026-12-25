/// Cutting things out of a page while leaving everything else exactly as it was written.
/// See page_code.dart for how.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:pdfrx_engine/pdfrx_engine.dart' show PdfRect;

import 'image_objects.dart';
import 'native.dart';
import 'page_code.dart';
import 'plain_pdf.dart';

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

/// Overwrites the pixels of [picture] that land outside [sheet] once [placed] puts its unit square on the page. They get
/// the color at the edge, so nothing shines through there.
void wipe(img.Image picture, Matrix placed, PdfRect sheet) {
  final w = picture.width, h = picture.height;
  final det = placed.a * placed.d - placed.b * placed.c;
  if (det == 0) return;
  final corners = [
    for (final (x, y) in [
      (sheet.left, sheet.bottom),
      (sheet.right, sheet.bottom),
      (sheet.right, sheet.top),
      (sheet.left, sheet.top),
    ])
      (
        ((x - placed.e) * placed.d - (y - placed.f) * placed.c) / det * w,
        (1 - ((y - placed.f) * placed.a - (x - placed.e) * placed.b) / det) * h,
      ),
  ];

  /// The first and last pixel of row [y] that can be seen. The picture may lie at an angle.
  (int, int)? seenIn(int y) {
    var from = double.infinity, to = double.negativeInfinity;
    for (final (i, (x1, y1)) in corners.indexed) {
      final (x2, y2) = corners[(i + 1) % 4];
      if (max(y1, y2) <= y || min(y1, y2) >= y + 1) continue;
      for (final at in [y1.clamp(y, y + 1), y2.clamp(y, y + 1)]) {
        final x = y1 == y2 ? x1 : x1 + (x2 - x1) * (at - y1) / (y2 - y1);
        from = min(from, x);
        to = max(to, x);
      }
      if (y1 == y2) to = max(to, x2);
    }
    if (from >= to || to <= 0 || from >= w) return null;
    return (max(0, from.floor()), min(w, to.ceil()) - 1);
  }

  final rows = [for (var y = 0; y < h; y++) seenIn(y)];
  final first = rows.indexWhere((r) => r != null), last = rows.lastIndexWhere((r) => r != null);
  if (first < 0) {
    img.fill(picture, color: img.ColorRgb8(255, 255, 255));
    return;
  }
  for (var y = first; y <= last; y++) {
    final (from, to) = rows[y]!;
    final left = picture.getPixel(from, y).clone(), right = picture.getPixel(to, y).clone();
    for (var x = 0; x < from; x++) {
      picture.setPixel(x, y, left);
    }
    for (var x = to + 1; x < w; x++) {
      picture.setPixel(x, y, right);
    }
  }
  for (var y = 0; y < h; y++) {
    if (y >= first && y <= last) continue;
    for (var x = 0; x < w; x++) {
      picture.setPixel(x, y, picture.getPixel(x, y < first ? first : last));
    }
  }
}

// Pages ---------------------------------------------------------------------------------------------------------------

/// Removes what is under [areas] from [page], which PDFium has open as [seen]. Returns how many things went, or null if it
/// can't be done exactly. Adds the whole of anything only partly covered to [boxes], and the numbers of pictures and
/// drawings it no longer uses to [replaced].
///
/// Text is all that can hide more of itself, so shapes and pictures are only cut on the [first] pass.
///
/// Behind a scan, letters nobody sees are not quite where the picture shows them. They only go where [areas] cover what
/// [said] does, or the words beside a box would lose their first letter.
///
/// With [edges], [areas] are what lies beyond the page, so whatever is still partly in sight stays. Pictures are cut at
/// the edge, unless they may [bleed] over it.
int? cutPage(
  PlainPdf file,
  Map<String, Object> page,
  FPDF_PAGE seen,
  List<PdfRect> areas,
  List<PdfRect> boxes, {
  required bool first,
  required Set<int> replaced,
  List<PdfRect>? said,
  bool edges = false,
  bool bleed = false,
}) {
  final cutter = _Cutter(file, withTextPage(seen, lettersOf), areas, said, boxes, first, replaced, edges, bleed);
  if (!first && cutter.struck.isEmpty) return 0;
  try {
    final made = cutter.work(PageCode.of(file, page), objectsOn(seen), 0);
    if (!cutter.handled.containsAll(cutter.struck)) return null;
    if (made != null) {
      page
        ..['/Contents'] = file.add(PdfData.pack(made.code))
        ..['/Resources'] = made.resources;
    }
    return cutter.count;
  } on EngineException {
    return null;
  }
}

/// What to paint for [boxes], which are [areas] and whatever had to go with them. A letter that sticks out makes its area
/// longer, as a box of its own would show as a step at the end of the line.
List<PdfRect> smoothed(List<PdfRect> areas, List<PdfRect> boxes) {
  final out = [...areas];
  for (final b in boxes) {
    if (areas.contains(b)) continue;
    final i = out.indexWhere((a) {
      final shared = min(a.top, b.top) - max(a.bottom, b.bottom);
      return touch(a, b) && shared > b.height * 0.65 && b.width < a.height * 2;
    });
    if (i < 0) {
      out.add(b);
    } else {
      out[i] = PdfRect(min(out[i].left, b.left), out[i].top, max(out[i].right, b.right), out[i].bottom);
    }
  }
  return out;
}

/// Paints black [boxes] over everything on the page.
void coverPage(PlainPdf file, Map<String, Object> page, List<PdfRect> boxes) {
  final contents = file.resolve(page['/Contents']);
  final (:before, :after) = bracketsFor(file, page);
  final paint = StringBuffer('${after}q 0 g\n');
  for (final r in boxes) {
    paint.writeln(
      [r.left, r.bottom, r.width, r.height].map((v) => v.toStringAsFixed(3)).followedBy(['re f']).join(' '),
    );
  }
  page['/Contents'] = <Object>[
    file.add(PdfData.pack(ascii.encode(before))),
    if (contents is List<Object>) ...contents else ?page['/Contents'],
    file.add(PdfData.pack(ascii.encode('${paint}Q\n'))),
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

/// Everything beyond [page], as four boxes that reach far out.
List<PdfRect> beyond(PdfRect page) {
  const far = 1e5;
  return [
    PdfRect(-far, far, page.left, -far),
    PdfRect(page.right, far, far, -far),
    PdfRect(page.left, far, page.right, page.top),
    PdfRect(page.left, page.bottom, page.right, -far),
  ];
}

/// The page that [beyond] was given.
PdfRect insideOf(List<PdfRect> outside) =>
    PdfRect(outside[0].right, outside[2].bottom, outside[1].left, outside[3].top);

typedef _Code = ({Uint8List code, Map<String, Object> resources});

class _Cutter {
  _Cutter(
    this.file,
    this.letters,
    this.areas,
    this.said,
    this.boxes,
    this.first,
    this.replaced,
    this.edges,
    this.bleed,
  ) {
    struck.addAll([
      for (final l in letters)
        if (_goes(l)) l.object,
    ]);
  }

  final PlainPdf file;
  final List<Letter> letters;
  final List<PdfRect> areas, boxes;
  final List<PdfRect>? said;
  final bool first, edges, bleed;
  final Set<int> replaced;

  bool _goes(Letter l) => edges
      ? l.isBeyond(areas)
      : l.isUnder(areas) && (said == null || l.isUnder(said!) || !(_unseen[l.object] ??= isUnseenText(l.object)));
  final _unseen = <int, bool>{};

  /// Text objects with a letter under a box, and those that were dealt with.
  final Set<int> struck = {}, handled = {};
  int count = 0;

  /// Cuts one set of instructions. Null if nothing in it had to change.
  _Code? work(PageCode page, List<FPDF_PAGEOBJECT> objects, int depth) {
    if (depth > 12) throw const CannotFollow();
    page.match(objects);
    if (first) {
      page.labels.forEach(page.silence);
      for (final p in page.paintings) {
        _cutPath(page, p);
      }
      for (var i = 0; i < page.pictures.length; i++) {
        _cutPicture(page, i);
      }
    }
    if (page.hasText) _cutText(page);
    for (var i = 0; i < page.forms.length; i++) {
      _cutForm(page, i, depth);
    }
    return page.isChanged ? (code: page.finish(), resources: page.resources) : null;
  }

  void _retire(PageCode page, PdfOp op) {
    if (page.group('/XObject')?['${op.args.firstOrNull}'] case PdfRef(:final number)) replaced.add(number);
  }

  void _cutPicture(PageCode page, int i) {
    final Drawn(:op, :pen, :data) = page.pictures[i];
    final placed = pen.ctm;
    final box = placed.box(const PdfRect(0, 1, 1, 0));
    if (!areas.any((a) => touch(a, box))) return;
    final whole = covered(box, areas) > 0.999;
    if (bleed && !whole) return;
    count++;
    if (whole) {
      page.put(op.start, op.end);
      _retire(page, op);
      return;
    }
    if (data == null || page.photos.isEmpty) throw const CannotFollow();
    final hides = const ['/SMask', '/Mask', '/ImageMask'].map((k) => file.resolve(data.dict[k]));
    if (hides.any((v) => v != null && '$v' != 'false')) throw const CannotFollow();
    final picture = pixelsOf(page.photos[i]);
    if (picture == null) throw const CannotFollow();
    edges ? wipe(picture, placed, insideOf(areas)) : blacken(picture, placed, areas);
    final jpeg = img.encodeJpg(picture, quality: 92);
    _retire(page, op);
    page.put(op.start, op.end, '${page.adopt(PdfData(jpegDict(picture.width, picture.height), jpeg))} Do');
  }

  void _cutForm(PageCode page, int i, int depth) {
    final Drawn(:op, :pen, :data) = page.forms[i];
    final dict = data!.dict;
    final m = file.resolve(dict['/Matrix']);
    final inner = m is List<Object> && m.length == 6
        ? Matrix.from([for (final v in m) asNumber(file.resolve(v))]).then(pen.ctm)
        : pen.ctm;
    final edges = file.resolve(dict['/BBox']);
    if (edges is List<Object> && edges.length == 4) {
      final e = [for (final v in edges) asNumber(file.resolve(v))];
      final box = inner.box(PdfRect(min(e[0], e[2]), max(e[1], e[3]), max(e[0], e[2]), min(e[1], e[3])));
      if (!areas.any((a) => touch(a, box))) return;
    }
    if (page.drawings.isEmpty) throw const CannotFollow();
    final nested = file.unpack(data), object = page.drawings[i];
    if (nested == null) throw const CannotFollow();
    final made = work(PageCode(file, nested, file.dictOf(dict['/Resources']) ?? page.resources, inner), [
      for (var k = 0; k < pdf.FPDFFormObj_CountObjects(object); k++) pdf.FPDFFormObj_GetObject(object, k),
    ], depth + 1);
    if (made == null) return;
    _retire(page, op);
    page.put(op.start, op.end, '${page.adopt(PdfData.pack(made.code, {...dict, '/Resources': made.resources}))} Do');
  }

  /// Drawings can spell words too, as outlines. Each closed shape goes if a box covers most of it. Larger ones, such as a
  /// panel behind the text, stay and are simply covered.
  void _cutPath(PageCode page, Painted painted) {
    final Painted(:op, :shapes, :clips) = painted;
    final gone = <Shape>[];
    for (final s in shapes) {
      if (s.points.isEmpty) continue;
      final box = around(s.points);
      if (!areas.any((a) => touch(a, box.inflate(0.1, 0.1))) || covered(box, areas) < (edges ? 0.95 : 0.5)) continue;
      gone.add(s);
      if (!clips) boxes.add(box);
    }
    if (gone.isEmpty) return;
    if (clips) {
      if (edges) return;
      // Cutting an outline that something else is seen through would change that. A plain box says nothing.
      if (gone.any((s) => s.steps > 6)) throw const CannotFollow();
      return;
    }
    count += gone.length;
    if (gone.length == shapes.length) return page.put(shapes.first.start, op.end);
    for (final s in gone) {
      page.put(s.start, s.end);
    }
  }

  void _cutText(PageCode page) {
    final done = <int>{};
    for (final (i, s) in page.shows.indexed) {
      if (!struck.contains(s.object.address) || done.contains(i)) continue;
      final found = page.lettersIn(i, letters);
      if (found == null) throw const CannotFollow();
      final gone = [for (final l in found) l != null && _goes(l)];
      for (final l in found.nonNulls) {
        if (_goes(l) && covered(l.box, areas) < 0.99) boxes.add(l.box);
      }
      PageCode.widen(gone, found);
      done.addAll(page.strike(i, gone, found, skip: done).keys);
      count += gone.where((g) => g).length;
    }
    handled.addAll([for (final i in done) page.shows[i].object.address]);
  }
}
