import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:paddlefish/engine/engine.dart';
import 'package:paddlefish/features/markup/text_lines.dart';
import 'package:paddlefish/features/redact/finder.dart';
import 'package:pdfrx/pdfrx.dart';

import 'support.dart';

void main() {
  setUpAll(startEngine);
  const engine = Engine(testFonts);

  String squeeze(String s) => s.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).join(' ');

  test('scans can be searched, and look the same', () async {
    final real = await PdfDocument.openFile('test/fixtures/report.pdf');
    final from = await scanOf(real, 2), doc = await PdfDocument.openFile(from);
    expect(await engine.looksScanned(real, 1), isFalse);
    expect(await engine.looksScanned(doc, 1), isTrue);
    expect((await doc.pages.first.loadStructuredText()).fullText.trim(), isEmpty);

    final to = tempPath('read.pdf'), readings = <PageReading>[];
    for (var n = 1; n <= 2; n++) {
      final picture = await engine.drawForReading(doc, n);
      expect(max(picture.width, picture.height), inInclusiveRange(3000, 3600));
      readings.add(await readPerfectly(real, n, picture));
    }
    final added = await engine.addReadings(from: from, readings: readings, to: to);
    expect(added, (words: readings.fold(0, (n, r) => n + r.words.length), pages: 2));

    final after = await PdfDocument.openFile(to);
    expect(await engine.looksScanned(after, 1), isFalse);
    for (var n = 1; n <= 2; n++) {
      final want = await real.pages[n - 1].loadStructuredText(), got = await after.pages[n - 1].loadStructuredText();
      expect(squeeze(got.fullText), squeeze(want.fullText));
      // What can be selected sits where the words are.
      final k = after.pages[n - 1].width / real.pages[n - 1].width;
      final at = want.fullText.indexOf(RegExp(r'\w{5,}')), there = got.fullText.indexOf(RegExp(r'\w{5,}'));
      final a = want.charRects.sublist(at, at + 5).reduce((a, b) => a.merge(b));
      final b = got.charRects.sublist(there, there + 5).reduce((a, b) => a.merge(b));
      expect(b.left, closeTo(a.left * k, 3));
      expect(b.bottom, closeTo(a.bottom * k, 3));
      expect(b.height, greaterThan(a.height * k * 0.8));
    }
    // Reading it again adds nothing on top.
    final again = await engine.addReadings(
      from: to,
      readings: [await readPerfectly(real, 1, await engine.drawForReading(after, 1))],
      to: tempPath('twice.pdf'),
    );
    expect(again, (words: 0, pages: 0));
    File(to).copySync('build/shots/engine/read.pdf');
  });

  test('a scan that says little is read once', () async {
    final doc = await PdfDocument.openFile('test/fixtures/scan.pdf'), to = tempPath('short.pdf');
    expect(await engine.looksScanned(doc, 1), isTrue);
    final picture = await engine.drawForReading(doc, 1);
    final reading = PageReading(picture, const [
      SeenWord('Invoice', 0, [400, 300, 700, 300, 700, 360, 400, 360]),
    ]);
    final added = await engine.addReadings(from: 'test/fixtures/scan.pdf', readings: [reading], to: to);
    expect(added, (words: 1, pages: 1));
    expect(await engine.looksScanned(await PdfDocument.openFile(to), 1), isFalse);
  });

  test('one odd page does not keep the others from being read', () async {
    final odd = written('BT /F1 12 Tf 72 700 Td (never closed'), both = tempPath('both.pdf');
    await engine.arrange(
      from: 'test/fixtures/scan.pdf',
      plan: [
        PageSlot(1, file: odd),
        const PageSlot(1),
      ],
      to: both,
    );
    final doc = await PdfDocument.openFile(both), to = tempPath('read-one.pdf');
    final readings = [
      for (final n in [1, 2])
        PageReading(await engine.drawForReading(doc, n), const [
          SeenWord('Invoice', 0, [400, 300, 700, 300, 700, 360, 400, 360]),
        ]),
    ];
    expect(await engine.addReadings(from: both, readings: readings, to: to), (words: 1, pages: 1));
    final after = await PdfDocument.openFile(to);
    expect((await after.pages[1].loadStructuredText()).fullText, contains('Invoice'));
    await expectLater(
      engine.addReadings(from: both, readings: readings.take(1).toList(), to: to),
      throwsA(isA<EngineException>().having((e) => e.message, 'message', startsWith('Page 1 cannot be edited'))),
    );
  });

  test('words that a reader ran together are taken apart, and only those', () async {
    for (final (name, tilt) in const [
      ('letter', 0.0),
      ('letter', 0.02),
      ('report', 0.0),
      ('news', 0.0),
      ('claim', 0.0),
    ]) {
      final real = await PdfDocument.openFile('test/fixtures/$name.pdf');
      final from = await scanOf(real, 1, tilt: tilt), scan = await PdfDocument.openFile(from);
      final picture = await engine.drawForReading(scan, 1);
      final good = await readPerfectly(real, 1, picture, tilt: tilt), glued = runTogether(picture, good);
      List<String> texts(List<SeenWord> of) => [for (final w in of) w.text];
      expect(texts(takeApart(picture, good.words)), texts(good.words), reason: name);
      expect(glued.words.length, lessThan(good.words.length * 0.7), reason: name);
      final apart = takeApart(picture, glued.words), all = texts(good.words).toSet();
      // An f may reach so far over the space behind it that hardly any of it is left.
      final stuck = texts(apart).where((w) => !all.contains(w)).toList();
      expect(stuck.length, lessThan(good.words.length * 0.02), reason: '$name: $stuck');
      expect(apart.length, good.words.length - stuck.length, reason: name);
    }
  });

  test('words that a scanner left beside where they are seen are put right', () async {
    final real = await PdfDocument.openFile('test/fixtures/letter.pdf');
    final from = await scanOf(real, 1), picture = await engine.drawForReading(await PdfDocument.openFile(from), 1);
    final reading = await readPerfectly(real, 1, picture), good = tempPath('good.pdf'), bad = tempPath('beside.pdf');
    await engine.addReadings(from: from, readings: [reading], to: good);
    await engine.addReadings(from: from, readings: [slipped(picture, reading)], to: bad);
    expect(await engine.hasSlipped(await PdfDocument.openFile(good), 1), isFalse);
    expect(await engine.hasSlipped(await PdfDocument.openFile(bad), 1), isTrue);
    expect(await engine.hasSlipped(real, 1), isFalse, reason: 'Text that is seen is where it is');

    final to = tempPath('settled.pdf');
    expect(await engine.settleScans(from: bad, pages: [1], to: to), greaterThan(40));
    final after = await PdfDocument.openFile(to);
    expect(await engine.hasSlipped(after, 1), isFalse);
    final want = await (await PdfDocument.openFile(good)).pages.first.loadStructuredText();
    final got = await after.pages.first.loadStructuredText();
    Set<String> words(String s) => s.trim().split(RegExp(r'\s+')).toSet();
    expect(words(got.fullText), words(want.fullText));
    expect(got.fullText.trimLeft(), startsWith('Riverside'), reason: 'Nothing is left of what it said before');
    for (final word in ['Lindqvist', 'Riverside', '810.00']) {
      PdfRect boxIn(PdfPageText text) {
        final at = text.fullText.indexOf(word);
        return text.charRects.sublist(at, at + word.length).reduce((a, b) => a.merge(b));
      }

      expect(boxIn(got).left, closeTo(boxIn(want).left, 3), reason: word);
      expect(boxIn(got).right, closeTo(boxIn(want).right, 3), reason: word);
      expect(boxIn(got).center.y, closeTo(boxIn(want).center.y, 4), reason: word);
    }
  });

  test('words on tilted and turned pages end up in the right place', () async {
    final real = await PdfDocument.openFile('test/fixtures/report.pdf');
    const tilt = 0.02;
    final flat = await scanOf(real, 1, tilt: tilt), turned = tempPath('turned.pdf'), to = tempPath('turned-read.pdf');
    await engine.arrange(from: flat, plan: const [PageSlot(1, turns: 1)], to: turned);
    final doc = await PdfDocument.openFile(turned);
    // The page is shown on its side, so it takes three more quarters to read it.
    final picture = await engine.drawForReading(doc, 1, turns: 3);
    expect(picture.height, greaterThan(picture.width));
    final reading = await readPerfectly(real, 1, picture, tilt: tilt);
    await engine.addReadings(from: turned, readings: [reading], to: to);
    final after = await PdfDocument.openFile(to);
    expect(after.pages.first.height, greaterThan(after.pages.first.width), reason: 'It is upright now');
    final got = await after.pages.first.loadStructuredText(), want = await real.pages.first.loadStructuredText();
    expect(squeeze(got.fullText), squeeze(want.fullText));
  });

  test('redacting a scan that was read removes the words and the picture of them', () async {
    final real = await PdfDocument.openFile('test/fixtures/report.pdf');
    final from = await scanOf(real, 1), doc = await PdfDocument.openFile(from), read = tempPath('read-1.pdf');
    final reading = await readPerfectly(real, 1, await engine.drawForReading(doc, 1));
    await engine.addReadings(from: from, readings: [reading], to: read);
    final text = await (await PdfDocument.openFile(read)).pages.first.loadStructuredText();
    final details = [
      for (final f in findDetails(text.fullText)) (f.start, f.end),
      ...findWords(text.fullText, 'Maya Lindqvist'),
    ];
    final words = {for (final (start, end) in details) text.fullText.substring(start, end)};
    expect(words, {
      'maya.lindqvist@example.com',
      '(415) 555-0132',
      '536-90-4399',
      '4111 1111 1111 1111',
      '04/12/1986',
      'Maya Lindqvist',
    });
    final spots = [for (final (start, end) in details) ...lineBoxes(text, start, end)];
    final to = tempPath('read-redacted.pdf');
    final report = await engine.redactFile(
      from: read,
      what: Redaction({1: spots}, words: words),
      to: to,
    );
    expect(report.pictured, isEmpty);
    expect(report.elsewhere, isEmpty);
    final after = await PdfDocument.openFile(to);
    final left = (await after.pages.first.loadStructuredText()).fullText;
    for (final w in words) {
      expect(left, isNot(contains(w)));
    }
    expect(left, contains('The river was low'));
    // The picture is black there too, not just covered: wherever there was ink of these words.
    final page = await snap(after, 1, 'read-redacted', scale: 1.5);
    final before = await snap(await PdfDocument.openFile(read), 1, 'read-unredacted', scale: 1.5);
    final truth = await real.pages.first.loadStructuredText(),
        k = after.pages.first.width / real.pages.first.width * 1.5;
    for (final w in words) {
      final at = truth.fullText.indexOf(w);
      for (final r in lineBoxes(truth, at, at + w.length)) {
        final high = real.pages.first.height;
        var ink = 0;
        for (var y = ((high - r.top) * k).ceil(); y < ((high - r.bottom) * k).floor(); y++) {
          for (var x = (r.left * k).ceil(); x < (r.right * k).floor(); x++) {
            final was = before.getPixel(x, y), dot = page.getPixel(x, y);
            if (was.r + was.g + was.b > 600) continue;
            ink++;
            expect(dot.r + dot.g + dot.b, lessThan(60), reason: '$w shows at $x, $y');
          }
        }
        expect(ink, greaterThan(100), reason: 'nothing to hide in $w');
      }
    }
  });
}
