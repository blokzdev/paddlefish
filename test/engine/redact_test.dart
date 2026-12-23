import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:paddlefish/engine/engine.dart';
import 'package:paddlefish/engine/plain_pdf.dart';
import 'package:pdfrx/pdfrx.dart';

import 'support.dart';

const _secret = 'Otterbein 4471';

/// Everything in the file that could be read, however it is packed.
String _everything(String path) {
  final out = StringBuffer(), file = PlainPdf.parse(File(path).readAsBytesSync());
  void read(Object? value) {
    switch (value) {
      case final Map<String, Object> m:
        m.forEach((k, v) => read(v));
      case final List<Object> l:
        l.forEach(read);
      case final PdfText t:
        out.writeln(t.words);
      case PdfData(:final dict):
        read(dict);
        if ('${dict['/Subtype']}' == '/Image') return;
        out.writeln(latin1.decode(file.unpack(value) ?? fail('The test cannot read ${dict['/Filter']}')));
    }
  }

  read(file.trailer);
  file.objects.values.forEach(read);
  return '$out';
}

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

  test('removes a secret from everywhere it can hide', () async {
    final before = await PdfDocument.openFile(from);
    final first = await find(before, 1, _secret), second = await find(before, 2, _secret);
    expect(first, hasLength(4));
    final areas = {
      1: [...first, const PdfRect(80, 590, 160, 576), const PdfRect(72, 525, 372, 485)],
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
    final all = _everything(rest);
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
    expect(_everything(to).contains('Otterbein'), isTrue);
    if (Platform.environment['KEEP'] case final dir?) {
      File(rest).copySync('$dir/rest.pdf');
      File(to).copySync('$dir/redacted.pdf');
    }
    await before.dispose();
    await after.dispose();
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

  test('empties form fields under a box', () async {
    final doc = await PdfDocument.openFile('test/fixtures/form.pdf'), filled = tempPath('secret-form.pdf');
    final field = (await engine.readFields(doc)).firstWhere((f) => f.type == FieldType.text);
    await engine.fillFields(doc, [(field, const FieldChange.text(_secret))]);
    await engine.save(doc, filled);
    await doc.dispose();
    expect(_everything(filled).contains(_secret), isTrue);
    final to = tempPath('form-redacted.pdf');
    await engine.redactFile(
      from: filled,
      what: Redaction({
        field.page: [field.rect],
      }),
      to: to,
    );
    expect(_everything(to).contains('4471'), isFalse);
    final after = await PdfDocument.openFile(to);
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
