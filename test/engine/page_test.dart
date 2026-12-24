import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:paddlefish/engine/engine.dart';
import 'package:paddlefish/engine/native.dart' show onEngine, withFile;
import 'package:paddlefish/engine/page_look.dart' show looksTheSame;
import 'package:paddlefish/engine/plain_pdf.dart';
import 'package:pdfrx_engine/pdfrx_engine.dart';

import 'support.dart';

bool _same((String, String, int) m) => withFile(m.$1, (a) => withFile(m.$2, (b) => looksTheSame(a, b, m.$3, const [])));

void main() {
  setUpAll(startEngine);
  const engine = Engine(testFonts);
  Future<PdfDocument> open(String name) => PdfDocument.openFile('test/fixtures/$name.pdf');
  Future<String> heading(PdfDocument d, int n) async => (await d.pages[n - 1].loadStructuredText()).fullText;

  Future<PdfDocument> through(PdfDocument doc, String name) async {
    final path = tempPath('$name.pdf');
    await engine.save(doc, path);
    await doc.dispose();
    return PdfDocument.openFile(path);
  }

  test('reorders, repeats, turns, drops and borrows pages', () async {
    final out = tempPath('arranged.pdf');
    await engine.arrange(
      from: 'test/fixtures/report.pdf',
      plan: const [
        PageSlot(3),
        PageSlot(1),
        PageSlot(1, turns: 1),
        PageSlot.blank(300, 400),
        PageSlot(1, file: 'test/fixtures/form.pdf'),
        PageSlot(2),
      ],
      to: out,
    );
    final doc = await PdfDocument.openFile(out);
    expect(doc.pages, hasLength(6));
    expect(await heading(doc, 1), contains('Chapter 3'));
    expect(await heading(doc, 2), contains('Chapter 1'));
    expect(await heading(doc, 3), contains('Chapter 1'));
    expect(doc.pages[2].width, 792);
    expect((doc.pages[3].width, doc.pages[3].height), (300, 400));
    expect(await heading(doc, 5), contains('Volunteer'));
    expect(await heading(doc, 6), contains('Chapter 2'));
    // The outline still leads to the right page.
    final outline = await doc.loadOutline();
    expect(outline.firstWhere((o) => o.title.contains('3')).dest?.pageNumber, 1);
    await doc.dispose();
  });

  test('chapters keep leading to what is left of them', () async {
    // Spring, on pages 1 to 3, holds March and April. Summer has 4 and 5, Autumn the rest.
    final from = tempPath('seasons.pdf'), out = tempPath('seasons-left.pdf');
    final report = await open('report');
    await engine.save(report, from);
    await report.dispose();
    final file = PlainPdf.parse(File(from).readAsBytesSync()), pages = file.pageNumbers;
    final refs = {
      for (final name in ['Spring', 'March', 'April', 'Summer', 'Autumn']) name: file.add(<String, Object>{}),
    };
    void entry(String name, int page, {String? prev, String? next, List<String> inside = const []}) =>
        file.dictOf(refs[name])!.addAll({
          '/Title': PdfText.of(name),
          '/Dest': [PdfRef(pages[page - 1]), const PdfAtom('/Fit')],
          if (prev != null) '/Prev': refs[prev]!,
          if (next != null) '/Next': refs[next]!,
          if (inside.isNotEmpty) ...{
            '/First': refs[inside.first]!,
            '/Last': refs[inside.last]!,
            '/Count': PdfAtom('-${inside.length}'),
          },
        });
    entry('Spring', 1, next: 'Summer', inside: ['March', 'April']);
    entry('March', 1, next: 'April');
    entry('April', 3, prev: 'March');
    entry('Summer', 4, prev: 'Spring', next: 'Autumn');
    entry('Autumn', 6, prev: 'Summer');
    file.root['/Outlines'] = file.add({
      '/First': refs['Spring']!,
      '/Last': refs['Autumn']!,
      '/Count': const PdfAtom('3'),
    });
    file.save(from);

    Future<List<String>> chapters(List<int> kept) async {
      await engine.arrange(from: from, plan: kept.map(PageSlot.new).toList(), to: out);
      final doc = await PdfDocument.openFile(out);
      List<String> list(List<PdfOutlineNode> nodes, String under) => [
        for (final n in nodes) ...['$under${n.title} ${n.dest?.pageNumber}', ...list(n.children, '${n.title} > ')],
      ];
      final all = list(await engine.readChapters(doc), '');
      await doc.dispose();
      return all;
    }

    expect(await chapters([1, 2, 3, 4, 5, 6]), [
      'Spring 1',
      'Spring > March 1',
      'Spring > April 3',
      'Summer 4',
      'Autumn 6',
    ]);
    expect(await chapters([2, 5, 8]), ['Spring 1', 'Spring > March 1', 'Summer 2', 'Autumn 3']);
    // Nothing is left to say that Spring and Summer were there.
    expect(await chapters([7, 6]), ['Autumn 2']);
    final left = PlainPdf.parse(File(out).readAsBytesSync());
    expect(left.objects.values.whereType<Map<String, Object>>().where((o) => o.containsKey('/Dest')), hasLength(1));
    expect(await chapters([3]), ['Spring 1', 'Spring > April 1']);
    // March is gone and April stays, so Spring leads there though April began on a page of its own.
    expect(await chapters([3, 4]), ['Spring 1', 'Spring > April 1', 'Summer 2']);

    // A broken outline that goes in circles still ends.
    entry('Autumn', 6, prev: 'Summer', next: 'Spring');
    file.save(from);
    expect(await chapters([1, 4, 6]), hasLength(4));
  });

  test('copies look exactly like the pages they came from', () async {
    // Saving once trimmed letters out of copied fonts.
    const report = 'test/fixtures/report.pdf', form = 'test/fixtures/form.pdf';
    final out = tempPath('copies.pdf');
    await engine.arrange(
      from: report,
      plan: const [
        PageSlot(1),
        PageSlot(1),
        PageSlot(1, file: form),
      ],
      to: out,
    );
    final doc = await PdfDocument.openFile(out), report_ = await open('report'), form_ = await open('form');
    final page = await snap(report_, 1, 'source');
    for (final (n, like) in [(1, page), (2, page), (3, await snap(form_, 1, 'source-form'))]) {
      final shot = await snap(doc, n, 'copy-$n');
      // Fields on a copied page become plain drawings, without the tint that says "type here".
      final off = shot.where((px) => (px.g - like.getPixel(px.x, px.y).g).abs() > 90).length;
      expect(off, 0, reason: 'page $n lost something');
    }
    for (final d in [doc, report_, form_]) {
      await d.dispose();
    }
  });

  test('keeps nothing of a deleted page, not even what was typed on it', () async {
    final doc = await open('form'), filled = tempPath('filled.pdf'), left = tempPath('left.pdf');
    final field = (await engine.readFields(doc)).firstWhere((f) => f.type == FieldType.text);
    await engine.fillFields(doc, [(field, const FieldChange.text('Private Person'))]);
    await engine.save(doc, filled);
    await doc.dispose();
    bool mentions(String path) => String.fromCharCodes(File(path).readAsBytesSync()).contains('Private Person');
    expect(mentions(filled), isTrue);
    final pages = field.page == 1 ? const [PageSlot(1, file: 'test/fixtures/report.pdf')] : const [PageSlot(1)];
    await engine.arrange(from: filled, plan: pages, to: left);
    expect(mentions(left), isFalse);
    // Copying the page elsewhere keeps the answer, as ordinary text.
    await engine.arrange(
      from: left,
      plan: [
        const PageSlot(1),
        PageSlot(field.page, file: filled),
      ],
      to: tempPath('kept.pdf'),
    );
    final kept = await PdfDocument.openFile(tempPath('kept.pdf'));
    expect((await kept.pages[1].loadStructuredText()).fullText, contains('Private Person'));
    await kept.dispose();
  });

  test('crops what the reader sees, however the page is turned, and gives it back', () async {
    const odd = 'test/fixtures/odd.pdf';
    var doc = await open('odd');
    final sizes = [for (final p in doc.pages) (p.width, p.height)], wholes = <(double, double)>[];
    final before = [for (final p in doc.pages) await snap(doc, p.pageNumber, 'crop-whole-${p.pageNumber}')];
    for (var n = 1; n <= sizes.length; n++) {
      final alone = tempPath('whole-$n.pdf');
      final shows = await engine.wholePage(from: odd, page: n, to: alone);
      final sheet = await PdfDocument.openFile(alone), size = (sheet.pages.single.width, sheet.pages.single.height);
      await sheet.dispose();
      expect(shows.width * size.$1, closeTo(sizes[n - 1].$1, 0.5));
      expect(shows.height * size.$2, closeTo(sizes[n - 1].$2, 0.5));
      wholes.add(size);
      Rect part(double l, double t, double r, double b) => Rect.fromLTRB(
        shows.left + l * shows.width,
        shows.top + t * shows.height,
        shows.left + r * shows.width,
        shows.top + b * shows.height,
      );
      // The second counts from the whole page again, not from what the first left.
      await engine.crop(doc, [n], part(0.3, 0.3, 0.7, 0.7));
      await engine.crop(doc, [n], part(0.1, 0, 0.6, 0.5));
    }
    expect(wholes, isNot(sizes));
    doc = await through(doc, 'cropped');
    for (final (i, p) in doc.pages.indexed) {
      expect(p.width, closeTo(sizes[i].$1 * 0.5, 0.5));
      expect(p.height, closeTo(sizes[i].$2 * 0.5, 0.5));
      final now = await snap(doc, p.pageNumber, 'crop-${p.pageNumber}');
      final expected = img.copyCrop(
        before[i],
        x: (before[i].width * 0.1).round(),
        y: 0,
        width: now.width,
        height: now.height,
      );
      var off = 0;
      for (final px in now) {
        if ((px.g - expected.getPixel(px.x, px.y).g).abs() > 110) off++;
      }
      expect(off / (now.width * now.height), lessThan(0.02), reason: 'page ${i + 1} shows the wrong part');
    }
    // What was cropped off still counts when looking for the margins.
    final cropped = tempPath('cropped-now.pdf');
    await engine.save(doc, cropped);
    final any = await engine.printedPart(from: odd, numbers: [for (var n = 1; n <= sizes.length; n++) n]);
    for (var n = 1; n <= sizes.length; n++) {
      final was = await engine.printedPart(from: odd, numbers: [n]);
      expect(any!.expandToInclude(was!), any, reason: 'something on page $n would be lost');
      final now = await engine.printedPart(from: cropped, numbers: [n]);
      expect(now!.width * now.height, closeTo(was.width * was.height, 0.01));
    }
    await engine.crop(doc, [for (final p in doc.pages) p.pageNumber], const Rect.fromLTRB(0, 0, 1, 1));
    doc = await through(doc, 'uncropped');
    for (final (i, p) in doc.pages.indexed) {
      expect(p.width, closeTo(wholes[i].$1, 0.5));
      expect(p.height, closeTo(wholes[i].$2, 0.5));
    }
    await doc.dispose();
  });

  test('cutting off empty margins leaves the fields of a form', () async {
    const field = '/Type/Annot/Subtype/Widget/FT/Tx/P 3 0 R';
    for (final turn in [0, 90]) {
      final form = assembled([
        '<</Type/Catalog/Pages 2 0 R/AcroForm<</Fields[4 0 R 5 0 R 6 0 R]>>>>',
        '<</Type/Pages/Kids[3 0 R]/Count 1>>',
        '<</Type/Page/Parent 2 0 R/MediaBox[0 0 200 200]/Rotate $turn/Annots[4 0 R 5 0 R 6 0 R]>>',
        '<<$field/T(a)/Rect[20 40 60 60]>>',
        '<<$field/T(b)/Rect[100 100 180 160]>>',
        '<<$field/T(hidden)/F 2/Rect[0 0 200 200]>>',
      ]);
      final part = await engine.printedPart(from: form, numbers: [1]);
      final expected = turn == 0 ? const Rect.fromLTRB(0.1, 0.2, 0.9, 0.8) : const Rect.fromLTRB(0.2, 0.1, 0.8, 0.9);
      expect((part!.topLeft - expected.topLeft).distance, lessThan(0.001));
      expect((part.bottomRight - expected.bottomRight).distance, lessThan(0.001));
    }
  });

  test('prints watermarks and page numbers upright on turned pages', () async {
    final marked = tempPath('marked.pdf'), printed = tempPath('printed.pdf'), again = tempPath('printed-again.pdf');
    await engine.print(
      from: 'test/fixtures/odd.pdf',
      kind: PrintKind.watermark,
      words: {
        for (var n = 1; n <= 5; n++)
          n: const PrintedWords('Confidential', span: 0.6, angle: null, color: 0xC4321F, opacity: 0.25),
      },
      to: marked,
    );
    Map<int, PrintedWords> numbers(int first) => {
      for (var n = 1; n <= 5; n++) n: PrintedWords('Page ${n + first - 1}', place: PrintPlace.bottomRight),
    };
    await engine.print(from: marked, kind: PrintKind.numbers, words: numbers(7), to: printed);
    // A second time replaces the first, and leaves the watermark as faint as it was.
    await engine.print(from: printed, kind: PrintKind.numbers, words: numbers(1), to: again);
    expect(File(again).lengthSync(), closeTo(File(printed).lengthSync(), 600));
    final doc = await PdfDocument.openFile(again);
    expect(await engine.printedKinds(doc), {PrintKind.numbers, PrintKind.watermark});
    for (final p in doc.pages) {
      final shot = await snap(doc, p.pageNumber, 'printed-${p.pageNumber}');
      bool ink(img.Pixel px) => px.r > px.g + 20;
      expect(shot.where(ink).length, greaterThan(200), reason: 'watermark missing on ${p.pageNumber}');
      final corner = img.copyCrop(shot, x: shot.width - 80, y: shot.height - 45, width: 60, height: 25);
      expect(corner.where((px) => px.g < 100).length, greaterThan(20), reason: 'number missing on ${p.pageNumber}');
    }
    await doc.dispose();

    // Taking both off gives back the pages as they were.
    final less = tempPath('printed-less.pdf'), bare = tempPath('printed-bare.pdf');
    await engine.print(from: again, kind: PrintKind.watermark, words: const {}, to: less);
    await engine.print(from: less, kind: PrintKind.numbers, words: const {}, to: bare);
    final plain = await PdfDocument.openFile(bare), first = await open('odd');
    expect(await engine.printedKinds(plain), isEmpty);
    for (var n = 1; n <= 5; n++) {
      final was = await snap(first, n, 'odd-first-$n'), now = await snap(plain, n, 'odd-bare-$n');
      expect(now.where((px) => px.g != was.getPixel(px.x, px.y).g), isEmpty, reason: 'page $n');
    }
    await plain.dispose();
    await first.dispose();
  });

  test('finds its own page numbers again after the page was edited', () async {
    final numbered = tempPath('n1.pdf'), edited = tempPath('n2.pdf'), again = tempPath('n3.pdf');
    Future<void> number(String from, String words, String to) => engine.print(
      from: from,
      kind: PrintKind.numbers,
      words: {1: PrintedWords(words, place: PrintPlace.bottomRight, size: 40)},
      to: to,
    );
    await number('test/fixtures/report.pdf', '88', numbered);
    var doc = await PdfDocument.openFile(numbered);
    final block = (await engine.readParts(doc, 1)).texts.first;
    await doc.dispose();
    await engine.editPage(from: numbered, edit: RemoveText(1, block), to: edited);
    await number(edited, '1', again);
    doc = await PdfDocument.openFile(again);
    final shot = await snap(doc, 1, 'numbered-after-edit');
    await doc.dispose();
    // An 8 is far inkier than a 1, so any left behind would show.
    final corner = img.copyCrop(shot, x: shot.width - 110, y: shot.height - 70, width: 90, height: 50);
    expect(corner.where((px) => px.g < 100).length, inInclusiveRange(50, 260));
  });

  test('joins files and makes pages from pictures', () async {
    const form = 'test/fixtures/form.pdf', report = 'test/fixtures/report.pdf';
    final merged = tempPath('merged.pdf'), some = tempPath('some.pdf');
    await engine.arrange(
      from: form,
      plan: const [
        PageSlot(1),
        PageSlot(1, file: report),
        PageSlot(2, file: report),
      ],
      to: merged,
    );
    final doc = await PdfDocument.openFile(merged);
    expect(
      [for (var n = 1; n <= 3; n++) await heading(doc, n)],
      [contains('Volunteer'), contains('Chapter 1'), contains('Chapter 2')],
    );
    expect(await engine.readFields(doc), isNotEmpty);
    await doc.dispose();
    await engine.arrange(from: merged, plan: const [PageSlot(3), PageSlot(2)], to: some);
    final part = await PdfDocument.openFile(some);
    expect([await heading(part, 1), await heading(part, 2)], [contains('Chapter 2'), contains('Chapter 1')]);
    await part.dispose();

    final photo = img.encodeJpg(img.fill(img.Image(width: 400, height: 300), color: img.ColorRgb8(200, 60, 20)));
    await engine.fromPictures([(bytes: photo, width: 400, height: 300)], tempPath('photos.pdf'));
    final album = await PdfDocument.openFile(tempPath('photos.pdf'));
    expect(album.pages.single.width / album.pages.single.height, closeTo(4 / 3, 0.01));
    final shot = await snap(album, 1, 'album');
    expect(shot.getPixel(5, 5).r, greaterThan(180));
    expect(shot.getPixel(shot.width - 5, shot.height - 5).r, greaterThan(180));
    await album.dispose();
  });

  test('shrinks photos without changing how they look', () async {
    // A busy photo, far sharper than the page needs.
    final random = Random(4), photo = img.Image(width: 2400, height: 3200);
    for (final px in photo) {
      final wave = 120 + 90 * sin(px.x / 90) * cos(px.y / 130);
      px.setRgb(wave + random.nextInt(12), 140, 255 - wave);
    }
    final big = tempPath('big.pdf'), small = tempPath('small.pdf');
    await engine.fromPictures([(bytes: img.encodeJpg(photo, quality: 95), width: 2400, height: 3200)], big);
    final doc = await PdfDocument.openFile(big);
    final before = await snap(doc, 1, 'big');
    await doc.dispose();
    expect(await engine.shrink(big, small, dpi: 150, quality: 75), 1);
    expect(File(small).lengthSync(), lessThan(File(big).lengthSync() ~/ 5));
    final again = await PdfDocument.openFile(small);
    final after = await snap(again, 1, 'small');
    var drift = 0.0;
    for (final px in after) {
      drift += (px.r - before.getPixel(px.x, px.y).r).abs();
    }
    expect(drift / (after.width * after.height), lessThan(8));
    // A second go finds nothing worth doing.
    await again.dispose();
    expect(await engine.shrink(small, tempPath('smaller.pdf'), dpi: 150, quality: 75), 0);
  });

  test('shrinks photos without touching anything else on the page', () async {
    const rich = 'test/fixtures/rich.pdf';
    final small = tempPath('rich-small.pdf');
    expect(await engine.shrink(rich, small, dpi: 144, quality: 72), 1);
    final before = await open('rich'), after = await PdfDocument.openFile(small);
    final was = await snap(before, 1, 'rich-before'), now = await snap(after, 1, 'rich-small');
    // The photo sits below the rest, on the right.
    for (final px in now) {
      if (px.x > 325 && px.y > 385) continue;
      expect((px.g - was.getPixel(px.x, px.y).g).abs(), lessThan(3), reason: '${px.x}, ${px.y}');
    }
    expect(await heading(after, 1), await heading(before, 1));
    await before.dispose();
    await after.dispose();
  });

  test('what was filled in on pages that are gone is gone', () async {
    final to = tempPath('second-page.pdf');
    await engine.arrange(from: formWithParents(), plan: const [PageSlot(2)], to: to);
    expect(everythingIn(to), allOf(isNot(contains('Private')), contains('Shared Secret'), contains('Hidden rate')));
  });

  test('what a document says of its pages goes with them, and stays when they do', () async {
    String page(int contents) =>
        '<</Type/Page/Parent 2 0 R/Contents $contents 0 R/Resources<</Font<</F1 5 0 R>>>>/Annots[8 0 R]>>';
    String words(String words) =>
        '<</Length ${words.length + 33}>>stream\nBT /F1 12 Tf 20 200 Td ($words) Tj ET \nendstream';
    final from = assembled([
      '<</Type/Catalog/Pages 2 0 R/OpenAction[3 0 R/Fit]/PageLabels<</Nums[0<</S/r>>]>>/MarkInfo<</Marked true>>'
          '/StructTreeRoot 9 0 R>>',
      '<</Type/Pages/Kids[3 0 R 4 0 R]/Count 2/MediaBox[0 0 300 300]>>',
      page(6),
      page(7),
      '<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>',
      words('Private words'),
      words('Shared words'),
      '<</Type/Annot/Subtype/Link/Rect[0 0 50 50]/Border[0 0 0]/Dest[3 0 R/Fit]>>',
      '<</Type/StructTreeRoot/K[10 0 R 11 0 R]>>',
      '<</S/P/P 9 0 R/Pg 3 0 R/K 0/Alt(Private drawing)>>',
      '<</S/P/P 9 0 R/Pg 4 0 R/K 0/Alt(Shared drawing)>>',
    ]);
    bool isNumbered(String path) => PlainPdf.parse(File(path).readAsBytesSync()).root.containsKey('/PageLabels');
    final one = tempPath('one-left.pdf'), turned = tempPath('turned.pdf'), swapped = tempPath('swapped.pdf');
    await engine.arrange(from: from, plan: const [PageSlot(2)], to: one);
    expect(everythingIn(one), allOf(isNot(contains('Private')), contains('Shared words'), contains('Shared drawing')));
    await engine.arrange(from: from, plan: const [PageSlot(1, turns: 1), PageSlot(2)], to: turned);
    await engine.arrange(from: from, plan: const [PageSlot(2), PageSlot(1)], to: swapped);
    expect([one, turned, swapped].map(isNumbered), [false, true, false]);
    expect(everythingIn(swapped), allOf(contains('Private drawing'), contains('Shared drawing')));
  });

  test('prints words and flattens without touching the page beneath', () async {
    final before = await open('rich'), was = await snap(before, 1, 'rich-before');
    final numbered = tempPath('rich-numbered.pdf');
    await engine.print(
      from: 'test/fixtures/rich.pdf',
      kind: PrintKind.numbers,
      words: const {1: PrintedWords('Page 1', place: PrintPlace.bottomRight)},
      to: numbered,
    );
    final live = await PdfDocument.openFile(numbered);
    await engine.flatten(live);
    final after = await through(live, 'rich-printed'), now = await snap(after, 1, 'rich-printed');
    var printed = 0;
    for (final px in now) {
      final change = (px.g - was.getPixel(px.x, px.y).g).abs();
      if (px.y > 720) {
        if (change > 60) printed++;
      } else {
        expect(change, lessThan(3), reason: '${px.x}, ${px.y}');
      }
    }
    expect(printed, greaterThan(20));
    await before.dispose();
    await after.dispose();
  });

  test('reads past half a pointer that PDFium left behind', () {
    final path = written('', size: '/MediaBox[0 0 612 792]/AP<</N 00 R>>/Rotate 90');
    final file = PlainPdf.parse(File(path).readAsBytesSync());
    expect('${file.dictOf(PdfRef(file.pageNumbers.single))!['/Rotate']}', '90');
  });

  test('writes a large document bit by bit, with everything where its index says', () async {
    final doc = await open('report'), path = tempPath('large.pdf'), again = tempPath('large-again.pdf');
    await engine.save(doc, path);
    final file = PlainPdf.parse(File(path).readAsBytesSync()), chance = Random(1);
    final large = [
      for (var i = 0; i < 4; i++)
        (Uint8List.fromList([for (var j = 0; j < 700000 + i; j++) chance.nextInt(256)]), PdfAtom('$i')),
    ];
    final added = [
      for (final (bytes, i) in large) ...[
        file.add(PdfData({}, bytes)),
        file.add(<String, Object>{'/After': i}),
      ],
    ];
    file
      ..root['/Extra'] = added
      ..save(again);

    // PDFium would mend a wrong index without a word. This doesn't.
    final back = PlainPdf.parse(File(again).readAsBytesSync());
    expect(back.objects.keys, unorderedEquals(file.objects.keys));
    for (final (i, (bytes, _)) in large.indexed) {
      expect((back.resolve(added[i * 2])! as PdfData).bytes, bytes);
      expect('${back.dictOf(added[i * 2 + 1])!['/After']}', '$i');
    }

    file.save(again, tight: true);
    final tight = File(again).readAsBytesSync(), end = String.fromCharCodes(tight.sublist(tight.length - 40));
    final index = int.parse(RegExp(r'startxref\s+(\d+)').firstMatch(end)![1]!);
    expect(String.fromCharCodes(tight.sublist(index, index + 20)), matches(r'^\d+ 0 obj'));
    expect(await onEngine(_same, (again, path, 1)), isTrue);
    await doc.dispose();
  });

  test('packs a finished document tightly, and changes nothing else', () async {
    for (final name in ['report', 'form', 'scan', 'odd', 'claim']) {
      final doc = await open(name), path = tempPath('loose-$name.pdf'), packed = tempPath('tight-$name.pdf');
      await engine.save(doc, path);
      File(path).copySync(packed);
      await finishPdf(packed, tight: true);
      expect((isTight(path), isTight(packed)), (false, true));
      expect(File(packed).lengthSync(), lessThan(File(path).lengthSync()), reason: name);
      final again = await PdfDocument.openFile(packed);
      expect(again.pages.length, doc.pages.length);
      expect((await engine.readFields(again)).map((f) => (f.name, f.value)), [
        for (final f in await engine.readFields(doc)) (f.name, f.value),
      ]);
      expect(await engine.readDetails(again), await engine.readDetails(doc));
      for (var n = 1; n <= doc.pages.length; n++) {
        expect(await onEngine(_same, (packed, path, n)), isTrue, reason: '$name $n');
        expect((await engine.readMarkup(again, n)).length, (await engine.readMarkup(doc, n)).length);
      }
      // It goes on like any other: saved again, it is a regular file.
      await engine.save(again, path);
      expect(isTight(path), isFalse);
      await again.dispose();
      await doc.dispose();
      File(packed).copySync('build/shots/engine/tight-$name.pdf');
    }
    final junk = File(tempPath('junk.pdf'))..writeAsStringSync('not a PDF');
    await finishPdf(junk.path, tight: true);
    expect(junk.readAsStringSync(), 'not a PDF', reason: 'what cannot be packed stays');
    await expectLater(finishPdf(junk.path, password: 'river'), throwsA(isA<EngineException>()));
    expect(File('${junk.path}.part').existsSync(), isFalse);
  });

  test('locks a document so only the password opens it', () async {
    for (final (name, tight) in [('report', false), ('form', true), ('scan', false), ('odd', true), ('form', false)]) {
      final doc = await open(name), path = tempPath('locked-$name.pdf');
      final words = await heading(doc, 1);
      await engine.save(doc, path, keepPassword: false);
      await doc.dispose();
      await finishPdf(path, password: 'Störsjö 42', tight: tight);
      expect(isTight(path), tight);
      expect(String.fromCharCodes(File(path).readAsBytesSync()), isNot(contains('Riverside')));
      await expectLater(PdfDocument.openFile(path, passwordProvider: () => null), throwsA(isA<PdfPasswordException>()));
      var asked = 0;
      final open_ = await PdfDocument.openFile(path, passwordProvider: () => asked++ == 0 ? 'Störsjö 42' : null);
      expect(await heading(open_, 1), words);
      await snap(open_, 1, 'locked-$name');
      if (name == 'form') {
        expect((await engine.readFields(open_)).first.label, 'Full name');
      }
      // And off again.
      await engine.save(open_, tempPath('unlocked.pdf'), keepPassword: false);
      await open_.dispose();
      final free = await PdfDocument.openFile(tempPath('unlocked.pdf'));
      expect(await heading(free, 1), words);
      await free.dispose();
      File(path).copySync('build/shots/engine/locked-$name.pdf');
    }
  });
}
