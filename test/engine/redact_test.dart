import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/painting.dart' show Rect;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:paddlefish/engine/engine.dart';
import 'package:paddlefish/engine/plain_pdf.dart';
import 'package:pdfrx/pdfrx.dart';

import 'support.dart';

const _secret = 'Otterbein 4471';

List<String> _titles(List<PdfOutlineNode> nodes) => [
  for (final n in nodes) ...[n.title, ..._titles(n.children)],
];

void main() {
  setUpAll(startEngine);
  const engine = Engine(testFonts);
  const from = 'test/fixtures/secrets.pdf';

  Future<String> textOf(PdfDocument d, int n) async => (await d.pages[n - 1].loadStructuredText()).fullText;

  /// A box around each place [words] appear on page [n].
  Future<List<PdfRect>> find(PdfDocument d, int n, String words) async {
    final text = await d.pages[n - 1].loadStructuredText();
    return [
      for (final m in words.allMatches(text.fullText))
        text.charRects.sublist(m.start, m.end).reduce((a, b) => a.merge(b)),
    ];
  }

  test('an answer that stands above its boxes goes with them', () async {
    final form = formWithParents(), to = tempPath('parents-redacted.pdf');
    expect(everythingIn(form), allOf(contains('Private Person'), contains('Shared Secret')));
    await engine.redactFile(
      from: form,
      what: const Redaction({
        1: [PdfRect(30, 230, 230, 200)],
      }),
      to: to,
    );
    expect(everythingIn(to), allOf(isNot(matches('Private|Hidden')), contains('Shared Secret')));
    // The same answer shows on two pages. Taken out of one, it can't stay in the other.
    await engine.redactFile(
      from: form,
      what: const Redaction({
        1: [PdfRect(30, 170, 230, 140)],
      }),
      to: to,
    );
    expect(everythingIn(to), allOf(contains('Private Person'), isNot(contains('Shared Secret'))));
  });

  test('a comment is gone from the file, though its window and the replies point at it', () async {
    final from = written(
      'BT /F1 12 Tf 30 700 Td (Some words) Tj ET',
      size: '/MediaBox[0 0 612 792]/Annots[6 0 R 7 0 R 8 0 R]',
      more: [
        '<</Type/Annot/Subtype/Text/Rect[100 600 120 620]/Contents(Secret)/RC(<p>Secret</p>)/NM(one)/Popup 7 0 R>>',
        '<</Type/Annot/Subtype/Popup/Rect[400 600 580 700]/Parent 6 0 R/Contents(Secret)>>',
        '<</Type/Annot/Subtype/Text/Rect[300 300 320 320]/Contents(A reply)/NM(two)/IRT 6 0 R>>',
      ],
    );
    final to = tempPath('uncommented.pdf'), clean = allOf(isNot(contains('Secret')), contains('A reply'));
    const box = PdfRect(90, 630, 130, 590);
    for (final what in const [
      Redaction({
        1: [box],
      }),
      Redaction(
        {},
        marks: {
          1: {'one'},
        },
      ),
    ]) {
      await engine.redactFile(from: from, what: what, to: to);
      expect(everythingIn(to), clean);
    }
    // Nor does one that is simply deleted stay behind.
    final doc = await PdfDocument.openFile(from);
    final comment = (await engine.readMarkup(doc, 1)).firstWhere((m) => m.text == 'Secret');
    await engine.applyMarkup(doc, MarkupChange(remove: [comment]));
    await engine.save(doc, to);
    await doc.dispose();
    expect(everythingIn(to), clean);
  });

  test('removes a secret from everywhere it can hide', () async {
    final before = await PdfDocument.openFile(from);
    final first = await find(before, 1, _secret), second = await find(before, 2, _secret);
    expect(first, hasLength(4));
    final areas = {
      1: [...first, const PdfRect(72, 525, 372, 485)],
      // The outlined number, found by eye: 24 points tall from 640.
      2: [...second, const PdfRect(147, 660, 205, 636)],
      3: await find(before, 3, _secret),
      4: await find(before, 4, _secret),
    };
    final to = tempPath('redacted.pdf');
    final report = await engine.redactFile(
      from: from,
      what: Redaction(areas, words: {_secret}),
      to: to,
    );
    final after = await PdfDocument.openFile(to);
    for (var n = 1; n <= 4; n++) {
      await snap(before, n, 'redact-before-$n');
      await snap(after, n, 'redact-after-$n', scale: 1.5);
    }

    expect(report.pictured, isEmpty);
    expect(report.elsewhere, {
      _secret: [5],
    });
    expect(report.attachments, 1);

    final one = await textOf(after, 1);
    for (final kept in [
      'Patient',
      'arrived on Monday morning.',
      'naïve café.',
      'Spaced',
      'out wide.',
      'Bold',
      'twice.',
    ]) {
      expect(one, contains(kept));
    }
    expect(await textOf(after, 2), contains('stays readable.'));
    expect(await textOf(after, 3), allOf(contains('Scan'), contains('done'), contains('Second line')));
    expect(await textOf(after, 4), allOf(contains('Nested'), contains('here.'), contains('Plain line.')));
    expect((await after.loadOutline()).single.title, 'Notes on ${'█' * _secret.length}');

    // Page 5 is untouched, so take it off before reading every byte of the rest.
    final rest = tempPath('rest.pdf');
    await engine.arrange(from: to, plan: const [PageSlot(1), PageSlot(2), PageSlot(3), PageSlot(4)], to: rest);
    final all = everythingIn(rest);
    for (final part in ['Otterbein', '4471', 'notes.txt', 'mailto']) {
      expect(all.contains(part), isFalse, reason: '"$part" is still in the file');
    }
    // Neither is the photo as it was, which every page could reach.
    Set<String> photos(String path) => {
      for (final o in PlainPdf.parse(File(path).readAsBytesSync()).objects.values)
        if (o is PdfData && '${o.dict['/Subtype']}' == '/Image') md5.convert(o.bytes).toString(),
    };
    final plain = tempPath('plain.pdf');
    await engine.save(before, plain, keepPassword: false);
    expect(photos(plain), hasLength(2));
    expect(photos(rest), hasLength(2));
    expect(photos(to).intersection(photos(plain)), isEmpty);
    // The test itself can see such things.
    expect(everythingIn(to).contains('Otterbein'), isTrue);
    if (Platform.environment['KEEP'] case final dir?) {
      File(rest).copySync('$dir/rest.pdf');
      File(to).copySync('$dir/redacted.pdf');
    }
    await before.dispose();
    await after.dispose();
  });

  test('links that tell what was redacted go, wherever they are, and the others stay', () async {
    String link(int y, String action, [String rest = '']) =>
        '<</Type/Annot/Subtype/Link/Rect[300 $y 400 ${y + 12}]$rest/A<<$action>>>>';
    final gone = [
      link(100, '/S/URI/URI(mailto:bram.otterbein@example.com)'),
      link(120, '/S/URI/URI(https://example.com/people/Bram%20Otterbein)'),
      link(140, '/S/URI/URI(https://example.com/p?name=bram_otterbein%zz)'),
      link(160, '/S/URI/URI(tel:5550132)'),
      link(180, '/S/URI/URI(tel:+15550132)'),
      link(200, '/S/Launch/F<</Type/Filespec/F(otterbein.pdf)>>'),
      link(220, '/S/Named/N/NextPage/Next<</S/URI/URI(https://otterbein.example.com)>>'),
    ];
    final kept = [link(240, '/S/URI/URI(https://example.com/library)', '/Contents(Ask Bram Otterbein)')];
    final from = written(
      'BT /F1 12 Tf 30 700 Td (Bram Otterbein, 1 555-0132) Tj 0 -40 Td (Write to them) Tj ET',
      size: '/MediaBox[0 0 612 792]/Annots[${[for (var i = 0; i < 8; i++) '${i + 6} 0 R'].join(' ')}]',
      more: [...gone, ...kept],
    );
    final to = tempPath('unlinked.pdf');
    // The name and the number are drawn over, not picked, as one box each.
    final before = await PdfDocument.openFile(from);
    final report = await engine.redactFile(
      from: from,
      what: Redaction({
        1: [...await find(before, 1, 'Bram Otterbein'), ...await find(before, 1, '1 555-0132')],
      }),
      to: to,
    );
    await before.dispose();
    expect(report.links, gone.length);
    expect(report.elsewhere, isEmpty);
    final all = everythingIn(to).toLowerCase();
    expect(all, allOf(contains('/library'), contains('write to them')));
    for (final part in ['bram', 'otterbein', '5550132', '555-0132']) {
      expect(all.contains(part), isFalse, reason: '"$part" is still in the file');
    }
  });

  test('says where comments and answers outside the boxes still name someone', () async {
    final from = written(
      'BT /F1 12 Tf 30 700 Td (Bram Otterbein) Tj ET',
      size: '/MediaBox[0 0 612 792]/Annots[6 0 R 7 0 R]',
      more: [
        '<</Type/Annot/Subtype/Text/Rect[300 300 320 320]/Contents(Call Bram Otterbein)>>',
        '<</Type/Annot/Subtype/Link/Rect[300 100 400 112]/A<</S/URI/URI(https://example.com)>>>>',
      ],
    );
    final before = await PdfDocument.openFile(from), boxes = await find(before, 1, 'Bram Otterbein');
    await before.dispose();
    final report = await engine.redactFile(from: from, what: Redaction({1: boxes}), to: tempPath('commented.pdf'));
    expect(report.elsewhere, {
      'Bram Otterbein': [1],
    });
    expect(report.links, 0);
  });

  test('says where words may be left in pictures and drawings', () async {
    final document = await PdfDocument.openFile(from), to = tempPath('drawn.pdf');
    final words = await find(document, 1, 'Otterbein');
    await document.dispose();
    final report = await engine.redactFile(
      from: from,
      what: Redaction({1: words}, words: const {'Otterbein'}),
      to: to,
    );
    // On page 2 a sentence is drawn as shapes.
    expect(report.unsearched, contains(2));
    // Tables and frames are no reason to look.
    final plain = await PdfDocument.openFile('test/fixtures/report.pdf');
    final chapter = await find(plain, 1, 'Chapter');
    await plain.dispose();
    final other = await engine.redactFile(
      from: 'test/fixtures/report.pdf',
      what: Redaction({1: chapter}, words: const {'Chapter'}),
      to: to,
    );
    expect(other.unsearched, isNot(contains(3)));
    printOnFailure('${report.unsearched} ${other.unsearched}');
  });

  test('covers exactly the marked part of turned and cropped pages', () async {
    const odd = 'test/fixtures/odd.pdf';
    final before = await PdfDocument.openFile(odd), areas = <int, List<PdfRect>>{};
    for (final p in before.pages) {
      areas[p.pageNumber] = (await find(before, p.pageNumber, 'river')).take(1).toList();
      expect(areas[p.pageNumber], hasLength(1));
    }
    final to = tempPath('odd-redacted.pdf');
    final report = await engine.redactFile(from: odd, what: Redaction(areas), to: to);
    expect(report.pictured, isEmpty);
    final after = await PdfDocument.openFile(to);
    for (final p in after.pages) {
      final n = p.pageNumber, was = await snap(before, n, 'odd-$n'), now = await snap(after, n, 'odd-redacted-$n');
      final box = areas[n]!.single.toRect(page: p);
      var stray = 0, inside = 0;
      for (final px in now) {
        final within = box.inflate(1.5).contains(Offset(px.x + 0.5, px.y + 0.5));
        if (within) inside += px.g < 60 ? 1 : 0;
        if (!within && (px.g - was.getPixel(px.x, px.y).g).abs() > 150) stray++;
      }
      expect(inside, greaterThan(box.width * box.height * 0.75), reason: 'page $n is not covered');
      expect(stray, lessThan(8), reason: 'page $n changed elsewhere');
    }
    await before.dispose();
    await after.dispose();
  });

  test('removes what was cropped away, and only that', () async {
    // Everything secret on the first page is above the cut, which goes through the photo.
    final doc = await PdfDocument.openFile(from), cropped = tempPath('cropped.pdf'), to = tempPath('trimmed.pdf');
    await engine.crop(doc, [1], const Rect.fromLTRB(0, 312 / 792, 1, 1));
    await engine.save(doc, cropped);
    await doc.dispose();
    expect(everythingIn(cropped), contains('Otterbein'));
    final report = await engine.redactFile(
      from: cropped,
      what: const Redaction({}, words: {_secret}),
      to: to,
    );
    expect(report.trimmed, contains(1));
    expect(report.pictured, isEmpty);

    final before = await PdfDocument.openFile(cropped), after = await PdfDocument.openFile(to);
    final was = await snap(before, 1, 'trim-before'), now = await snap(after, 1, 'trim-after');
    expect((now.width, now.height), (was.width, was.height));
    for (final px in now) {
      expect((px.g - was.getPixel(px.x, px.y).g).abs(), lessThan(60), reason: '${px.x}, ${px.y}');
    }
    final one = tempPath('trimmed-one.pdf');
    await engine.arrange(from: to, plan: const [PageSlot(1)], to: one);
    final all = everythingIn(one);
    for (final part in ['Otterbein', '4471', 'Patient', 'mailto']) {
      expect(all.contains(part), isFalse, reason: '"$part" is still in the file');
    }
    // Nothing is left of the writing in the upper part of the photo either.
    final photo = PlainPdf.parse(File(one).readAsBytesSync()).objects.values
        .whereType<PdfData>()
        .firstWhere((o) => '${o.dict['/Subtype']}' == '/Image');
    final pixels = img.decodeJpg(photo.bytes)!;
    bool written(int y) => img.copyCrop(pixels, x: 0, y: y, width: 600, height: 60).any((px) => px.r < 120);
    expect([written(40), written(200)], [false, true]);
    await before.dispose();
    await after.dispose();
  });

  test('removes what was cropped away on turned pages too', () async {
    const odd = 'test/fixtures/odd.pdf';
    final doc = await PdfDocument.openFile(odd),
        cropped = tempPath('odd-cropped.pdf'),
        to = tempPath('odd-trimmed.pdf');
    final numbers = [for (final p in doc.pages) p.pageNumber];
    await engine.crop(doc, numbers, const Rect.fromLTRB(0.2, 0.2, 0.8, 0.8));
    await engine.save(doc, cropped);
    await doc.dispose();
    final before = await PdfDocument.openFile(cropped);
    final report = await engine.redactFile(from: cropped, what: const Redaction({}), to: to);
    expect(report.trimmed, numbers);
    expect(report.pictured, isEmpty);
    final after = await PdfDocument.openFile(to);
    for (final n in numbers) {
      final was = await snap(before, n, 'odd-crop-$n'), now = await snap(after, n, 'odd-trim-$n');
      expect((now.width, now.height), (was.width, was.height));
      // Letters with only a sliver in sight may go.
      final odd = now
          .where((px) => px.x > 0 && px.y > 0 && px.x < now.width - 1 && px.y < now.height - 1)
          .where((px) => (px.g - was.getPixel(px.x, px.y).g).abs() > 60);
      expect(odd, isEmpty, reason: 'page $n');
      // Letters well within the page all stay, and none that are out of sight do.
      final page = before.pages[n - 1], turned = page.rotation.index.isOdd;
      final sheet = PdfRect(0, turned ? page.width : page.height, turned ? page.height : page.width, 0);
      Future<List<int>> letters(PdfDocument d, double margin) async {
        final text = await d.pages[n - 1].loadStructuredText(), area = sheet.inflate(margin, margin);
        return [
          for (final (i, r) in text.charRects.indexed)
            if (text.fullText[i].trim().isNotEmpty && r.overlaps(area)) text.fullText.codeUnitAt(i),
        ];
      }

      final kept = await letters(after, 1000);
      expect(kept, await letters(after, 0), reason: 'page $n');
      expect(kept, containsAllInOrder(await letters(before, -2)), reason: 'page $n');
      expect(kept.length, lessThan((await letters(before, 1000)).length));
    }
    await before.dispose();
    await after.dispose();
  });

  test('empties form fields under a box', () async {
    final doc = await PdfDocument.openFile('test/fixtures/form.pdf'), filled = tempPath('secret-form.pdf');
    final field = (await engine.readFields(doc)).firstWhere((f) => f.type == FieldType.text);
    await engine.fillFields(doc, [(field, const FieldChange.text(_secret))]);
    await engine.save(doc, filled);
    await doc.dispose();
    expect(everythingIn(filled).contains(_secret), isTrue);
    final to = tempPath('form-redacted.pdf');
    await engine.redactFile(
      from: filled,
      what: Redaction({
        // Only a part of it, which can't be cut out of an answer.
        field.page: [PdfRect(field.rect.left, field.rect.top, field.rect.left + 40, field.rect.bottom)],
      }),
      to: to,
    );
    expect(everythingIn(to).contains('4471'), isFalse);
    final after = await PdfDocument.openFile(to);
    // It is black where the answer was, all of it.
    final shot = await snap(after, field.page, 'redact-form'), black = field.rect.toRect(page: after.pages.first);
    for (final at in [black.center, black.topLeft + const Offset(3, 3), black.bottomRight - const Offset(3, 3)]) {
      expect(shot.getPixel(at.dx.round(), at.dy.round()).g, lessThan(20));
    }
    final names = (await engine.readFields(after)).map((f) => f.name);
    expect(names, isNotEmpty);
    expect(names, isNot(contains(field.name)));
    await after.dispose();
  });

  test('leaves the rest of a rich page exactly as it was', () async {
    const rich = 'test/fixtures/rich.pdf';
    final before = await PdfDocument.openFile(rich), to = tempPath('rich-redacted.pdf');
    final box = (await find(before, 1, _secret)).single;
    final report = await engine.redactFile(
      from: rich,
      what: Redaction({
        1: [box],
      }),
      to: to,
    );
    expect(report.pictured, isEmpty);
    final after = await PdfDocument.openFile(to);
    final was = await snap(before, 1, 'rich'), now = await snap(after, 1, 'rich-redacted');
    final covered = box.toRect(page: before.pages.first).inflate(3);
    for (final px in now) {
      if (covered.contains(Offset(px.x + 0.5, px.y + 0.5))) continue;
      expect((px.g - was.getPixel(px.x, px.y).g).abs(), lessThan(3), reason: '${px.x}, ${px.y}');
    }
    final text = await textOf(after, 1);
    expect(text, allOf(contains('Patient'), contains('was here'), isNot(contains('4471'))));
    await before.dispose();
    await after.dispose();
  });

  test('a redacted heading goes from the chapters too, and only there', () async {
    const report = 'test/fixtures/report.pdf';
    final before = await PdfDocument.openFile(report), to = tempPath('chapters.pdf');
    final titles = _titles(await before.loadOutline());
    expect(titles, containsAll(['Chapter 2', 'Chapter 3']));
    // The whole heading of one page, and a single word of another.
    final done = await engine.redactFile(
      from: report,
      what: Redaction({2: await find(before, 2, 'Chapter 2: Survey notes'), 3: await find(before, 3, 'Chapter')}),
      to: to,
    );
    expect(done.pictured, isEmpty);
    final after = await PdfDocument.openFile(to), left = _titles(await after.loadOutline());
    expect(left, hasLength(titles.length));
    expect(left[titles.indexOf('Chapter 2')], '█' * 9);
    expect(left[titles.indexOf('Chapter 3')], '█' * 9);
    expect(
      [...left]..removeWhere((t) => t.contains('█')),
      [...titles]..removeWhere(['Chapter 2', 'Chapter 3'].contains),
    );
    await before.dispose();
    await after.dispose();
  });

  test('a comment goes without what it is written about', () async {
    const report = 'test/fixtures/report.pdf';
    final doc = await PdfDocument.openFile(report), noted = tempPath('noted.pdf'), to = tempPath('unnoted.pdf');
    final line = (await find(doc, 1, 'The river was low')).first;
    final mark = Markup(
      id: 'theirs',
      type: MarkupType.highlight,
      page: 1,
      rect: line,
      quads: [line],
      color: 0xFFD84D,
      text: 'Ask Otterbein',
    );
    await engine.applyMarkup(doc, MarkupChange(add: [mark]));
    await engine.save(doc, noted);
    await doc.dispose();
    expect(everythingIn(noted), contains('Otterbein'));
    await engine.redactFile(
      from: noted,
      what: const Redaction(
        {},
        marks: {
          1: {'theirs'},
        },
        words: {'Otterbein'},
      ),
      to: to,
    );
    expect(everythingIn(to), isNot(contains('Otterbein')));
    final after = await PdfDocument.openFile(to);
    expect(await textOf(after, 1), contains('The river was low'));
    expect(await engine.readMarkup(after, 1), isEmpty);
    await after.dispose();
  });

  test('a box leaves links on the next line alone, and names people by either name', () async {
    final before = await PdfDocument.openFile(from), to = tempPath('near.pdf');
    Future<int> links(PdfDocument d) async => (await d.pages.first.loadLinks()).length;
    expect(await links(before), 1);
    final link = (await before.pages.first.loadLinks()).first.rects.first;
    // Reaches a point into the link from above.
    final areas = {
      1: [PdfRect(link.left, link.top + 12, link.right, link.top - 1)],
    };
    await engine.redactFile(from: from, what: Redaction(areas), to: to);
    final near = await PdfDocument.openFile(to);
    expect(await links(near), 1);
    await near.dispose();
    final named = await engine.redactFile(
      from: from,
      what: Redaction(areas, words: {'Bram Otterbein'}),
      to: to,
    );
    // Nobody is called that here, but the last name is everywhere, also in where the link leads.
    expect(named.elsewhere.keys, ['Otterbein']);
    expect(named.links, 1);
    final after = await PdfDocument.openFile(to);
    expect(await links(after), 0);
    await before.dispose();
    await after.dispose();
  });

  test('a word on a scan goes whole, though the words behind it are only roughly in place', () async {
    final before = await PdfDocument.openFile(from), to = tempPath('scan-rough.pdf');
    final report = await engine.redactFile(
      from: from,
      what: Redaction({3: await find(before, 3, 'Otterbein')}),
      to: to,
    );
    expect(report.painted, isEmpty);
    expect(report.pictured, isEmpty);
    final after = await PdfDocument.openFile(to);
    expect(await textOf(after, 3), allOf(contains('Scan'), contains('4471 done'), isNot(contains('Otterbein'))));

    // Which columns of the line have something dark in them, as stretches with bare paper between.
    final one = await snap(before, 3, 'scan-rough-before', scale: 2);
    final two = await snap(after, 3, 'scan-rough-after', scale: 2);
    List<(int, int)> words(img.Image look) {
      final out = <(int, int)>[];
      for (var x = 0; x < look.width; x++) {
        if (![for (var y = 140; y < 220; y++) look.getPixel(x, y).luminance].any((v) => v < 160)) continue;
        out.isNotEmpty && x - out.last.$2 < 8 ? out.last = (out.last.$1, x) : out.add((x, x));
      }
      return out;
    }

    final seen = words(one), left = words(two);
    expect(seen, hasLength(4));
    expect(left, hasLength(4), reason: 'The box stands clear of the words beside it');
    for (final i in [0, 2, 3]) {
      expect(left[i], seen[i], reason: 'The other words are as they were');
    }
    // Below the box, where the feet of the letters were, there is paper.
    final (start, end) = left[1];
    expect(start, lessThanOrEqualTo(seen[1].$1));
    expect(end, greaterThanOrEqualTo(seen[1].$2));
    for (var x = start + 1; x < end; x++) {
      final column = [for (var y = 140; y < 220; y++) two.getPixel(x, y).luminance];
      final (first, last) = (column.indexWhere((v) => v < 160), column.lastIndexWhere((v) => v < 160));
      expect(column.sublist(first + 1, last).every((v) => v < 40), isTrue, reason: 'Nothing but the box in column $x');
    }
    await before.dispose();
    await after.dispose();
  });

  test('nor does it matter to which side the words behind a scan are off', () async {
    final real = await PdfDocument.openFile('test/fixtures/letter.pdf'),
        says = await real.pages.first.loadStructuredText();
    final from = await scanOf(real, 1), picture = await engine.drawForReading(await PdfDocument.openFile(from), 1);
    final reading = await readPerfectly(real, 1, picture),
        rough = tempPath('scan-off.pdf'),
        to = tempPath('scan-off-cut.pdf');
    List<Match> wordsOf(PdfPageText text) => [...RegExp(r'\S+').allMatches(text.fullText)];
    PdfRect boxOf(PdfPageText text, Match m) => text.charRects.sublist(m.start, m.end).reduce((a, b) => a.merge(b));
    // Every fifth, long and short ones, some at the end of a line.
    bool isPicked(int word) => word % 5 == 3;

    for (final (right, down) in [(0.2, 0.0), (-0.2, 0.0), (0.0, -0.3), (0.15, 0.2)]) {
      await engine.addReadings(
        from: from,
        readings: [
          PageReading(picture, [
            for (final w in reading.words)
              SeenWord(w.text, w.line, [
                for (final (i, v) in w.corners.indexed) v + (w.corners[7] - w.corners[1]) * (i.isEven ? right : down),
              ]),
          ]),
        ],
        to: rough,
      );
      final before = await PdfDocument.openFile(rough), text = await before.pages.first.loadStructuredText();
      final areas = [
        for (final (i, m) in wordsOf(text).indexed)
          if (isPicked(i)) boxOf(text, m),
      ];
      final report = await engine.redactFile(from: rough, what: Redaction({1: areas}), to: to);
      expect(report.painted, isEmpty);

      // The page of a scan is as large as its picture says, which isn't quite the size of the letter.
      final after = await PdfDocument.openFile(to),
          page = after.pages.first,
          size = page.width / real.pages.first.width;
      final one = await snap(before, 1, 'scan-off-before', scale: 2),
          two = await snap(after, 1, 'scan-off-$right-$down', scale: 2);
      final left = <String>{};
      var lost = 0, ink = 0;
      for (final (i, m) in wordsOf(says).indexed) {
        final box = boxOf(says, m), middle = page.height - box.center.y * size;
        // The middle of the line only, as the lines above and below reach into the box of a word.
        for (
          var y = ((middle - box.height * size * 0.2) * 2).round();
          y < (middle + box.height * size * 0.2) * 2;
          y++
        ) {
          for (var x = (box.left * size * 2).floor(); x < box.right * size * 2; x++) {
            if (one.getPixel(x, y).luminance > 130) continue;
            final isGone = two.getPixel(x, y).luminance < 2;
            if (isPicked(i) && !isGone) left.add(m[0]!);
            if (isPicked(i)) continue;
            ink++;
            if (isGone) lost++;
          }
        }
      }
      expect(left, isEmpty, reason: 'Shifted by $right and $down');
      expect(lost, lessThan(ink * 0.01), reason: 'The words beside them stay');
      await before.dispose();
      await after.dispose();
    }
    await real.dispose();
  });

  test('nothing stays behind a scan whose words are not where they are seen', () async {
    final real = await PdfDocument.openFile('test/fixtures/letter.pdf');
    final from = await scanOf(real, 1), picture = await engine.drawForReading(await PdfDocument.openFile(from), 1);
    final reading = await readPerfectly(real, 1, picture), good = tempPath('scan-good.pdf');
    final bad = tempPath('scan-beside.pdf'), to = tempPath('scan-redacted.pdf');
    await engine.addReadings(from: from, readings: [reading], to: good);
    await engine.addReadings(from: from, readings: [slipped(picture, reading)], to: bad);
    final text = await (await PdfDocument.openFile(good)).pages.first.loadStructuredText();
    final at = text.fullText.indexOf('Lindqvist');
    final box = text.charRects.sublist(at, at + 9).reduce((a, b) => a.merge(b));

    final report = await engine.redactFile(
      from: bad,
      what: Redaction({
        1: [box],
      }),
      to: to,
    );
    expect(report.pictured, [1]);
    expect(report.painted, [1], reason: 'Only people can tell whether that is enough');
    final after = await PdfDocument.openFile(to);
    expect((await after.pages.first.loadStructuredText()).fullText.trim(), isEmpty);
    final look = await snap(after, 1, 'redacted-beside', scale: 2), height = after.pages.first.height;
    final middle = look.getPixel((box.center.x * 2).round(), ((height - box.center.y) * 2).round());
    expect(middle.luminance, lessThan(20), reason: 'The box is where it was drawn');
  });

  test('turns a page it cannot cut into a picture, still covered', () async {
    // A half-covered photo with soft edges can't be cut exactly.
    const rich = 'test/fixtures/rich.pdf', area = PdfRect(100, 400, 220, 300);
    final to = tempPath('pictured.pdf');
    final report = await engine.redactFile(
      from: rich,
      what: const Redaction({
        1: [area],
      }),
      to: to,
    );
    expect(report.pictured, [1]);
    final after = await PdfDocument.openFile(to), shot = await snap(after, 1, 'pictured');
    expect(await textOf(after, 1), isEmpty);
    final box = area.toRect(page: after.pages.first);
    for (final at in [box.center, box.topLeft + const Offset(3, 3), box.bottomRight - const Offset(3, 3)]) {
      expect(shot.getPixel(at.dx.round(), at.dy.round()).g, lessThan(20));
    }
    expect(img.copyCrop(shot, x: 72, y: 80, width: 200, height: 14).where((px) => px.g < 120), isNotEmpty);
    await after.dispose();
  });
}
