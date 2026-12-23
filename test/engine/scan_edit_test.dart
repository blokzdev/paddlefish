import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:collection/collection.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:paddlefish/engine/engine.dart';
import 'package:paddlefish/engine/image_objects.dart';
import 'package:paddlefish/engine/plain_pdf.dart';
import 'package:pdfrx_engine/pdfrx_engine.dart' hide PdfPoint;

import 'support.dart';

void main() {
  setUpAll(startEngine);
  const engine = Engine(testFonts);

  /// The first page of a fixture as a scan that was read.
  Future<String> scanned(String name, {double tilt = 0}) async {
    final real = await PdfDocument.openFile('test/fixtures/$name.pdf');
    final flat = await scanOf(real, 1, tilt: tilt), doc = await PdfDocument.openFile(flat);
    final to = tempPath('$name-$tilt-scanned.pdf');
    final reading = await readPerfectly(real, 1, await engine.drawForReading(doc, 1), tilt: tilt);
    await engine.addReadings(from: flat, readings: [reading], to: to);
    return to;
  }

  Future<List<TextBlock>> blocksOf(String path) async =>
      (await engine.readParts(await PdfDocument.openFile(path), 1)).texts;
  Future<TextBlock> blockOf(String path, String start) async =>
      (await blocksOf(path)).firstWhere((b) => b.text.startsWith(start), orElse: () => throw 'No block "$start"');
  Future<String> textOf(String path) async =>
      (await (await PdfDocument.openFile(path)).pages.first.loadStructuredText()).fullText;
  Future<img.Image> look(String path, String name) async =>
      snap(await PdfDocument.openFile(path), 1, 'scan-$name', scale: 2);

  var n = 0;
  Future<(String, EditReport)> change(String from, PageEdit edit) async {
    final to = tempPath('scan-edit-${n++}.pdf');
    return (to, await engine.editPage(from: from, edit: edit, to: to));
  }

  /// How many pixels of [a] and [b] differ clearly, inside and outside of [area] on the page.
  (int, int) compare(img.Image a, img.Image b, PdfRect area) {
    var inside = 0, outside = 0;
    for (final p in a) {
      if ((p.g - b.getPixel(p.x, p.y).g).abs() < 60) continue;
      final x = p.x / 2, y = (a.height - p.y) / 2;
      x > area.left && x < area.right && y > area.bottom && y < area.top ? inside++ : outside++;
    }
    return (inside, outside);
  }

  /// How dark a part of the page is, from 0 to 1.
  double darkness(img.Image page, PdfRect r) {
    final part = img.copyCrop(
      page,
      x: (r.left * 2).round(),
      y: page.height - (r.top * 2).round(),
      width: (r.width * 2).round(),
      height: (r.height * 2).round(),
    );
    return 1 - part.map((p) => p.g / 255).average;
  }

  test('the lines of a scan are read as they look', () async {
    final blocks = await blocksOf(await scanned('letter'));
    expect(blocks.every((b) => b.scan != null), isTrue);
    TextBlock at(String start) => blocks.firstWhere((b) => b.text.startsWith(start));

    final title = at('Riverside Boat Repair'), body = at('Thank you');
    expect((title.look.type, title.look.bold), (Typeface.sans, true));
    expect((body.look.type, body.look.bold, body.look.italic), (Typeface.serif, false, false));
    expect(body.lines, hasLength(3), reason: 'A paragraph is one text');
    // The scan is a little smaller than the letter was, to fit the paper.
    expect(body.look.size, closeTo(13.4, 0.5));
    expect(title.look.size, closeTo(21.6, 0.8));
    expect([at(r'$810.00').align, at('Hull').align], [MarkupAlign.right, MarkupAlign.left]);
    expect(at('Quote').look.color >> 16 & 255, closeTo(0x6c, 14), reason: 'Gray stays gray');
  });

  test('a word in a scan can be changed, again and again', () async {
    final from = await scanned('letter'), before = await look(from, 'word-before');
    final block = await blockOf(from, 'Quote');
    final (to, report) = await change(from, ChangeText(1, block, text: 'Quote 2041 for Theo Marchetti'));
    expect(report.runsInto, isFalse);
    expect(report.areas.single.left, closeTo(block.rect.left, 1));

    final after = await look(to, 'word-after');
    final (inside, outside) = compare(before, after, block.rect.inflate(20, 4));
    expect(inside, greaterThan(100));
    expect(outside, 0, reason: 'The rest of the page is left alone');
    final kept = PdfRect(block.rect.left, block.rect.top, block.scan!.words[2].end + 1, block.rect.bottom);
    expect(compare(before, after, kept).$1, 0, reason: 'So are the words that did not change');

    final text = await textOf(to);
    expect(text, contains('Quote 2041 for Theo Marchetti'));
    expect(text, isNot(contains('Maya')));
    expect(text.indexOf('Theo'), lessThan(text.indexOf('Thank you')), reason: 'It is read where it stands');

    // It is still a scan, and still looks the same to the next one who changes it.
    final again = await blockOf(to, 'Quote');
    expect(again.scan, isNotNull);
    expect(again.look.type, block.look.type);
    expect(again.look.size, closeTo(block.look.size, 0.4));
    final (back, _) = await change(to, ChangeText(1, again, text: 'Quote 2041 for Maya'));
    expect(await textOf(back), contains('Quote 2041 for Maya'));
    expect(await textOf(back), isNot(contains('Theo')));
  });

  test('a longer text in a scan flows on, and words that stay are never drawn anew', () async {
    final from = await scanned('letter'), before = await look(from, 'flow-before');
    final block = await blockOf(from, 'Thank you');
    final wanted = block.text.replaceFirst('We went over', 'We had a very thorough look at');
    final (to, report) = await change(from, ChangeText(1, block, text: wanted));
    expect(report.runsInto, isFalse);
    final after = await look(to, 'flow-after'), now = await blockOf(to, 'Thank you');
    expect(now.text, wanted);
    expect(now.lines, hasLength(3));
    expect(now.rect.right, lessThan(block.rect.right + 4));
    expect(compare(before, after, block.rect.inflate(4, 4)).$2, 0);

    // The last word moved to where it is now, as it was.
    img.Image word(img.Image page, TextBlock block) {
      final scan = block.scan!, w = scan.words.lastWhere((w) => w.text == 'starts.'), base = scan.baselines[w.line];
      return img.copyCrop(
        page,
        x: (w.start * 2).round() - 1,
        y: page.height - ((base + 11) * 2).round(),
        width: ((w.end - w.start) * 2).round(),
        height: 28,
      );
    }

    final was = word(before, block), here = word(after, now);
    expect(
      [
        for (final dx in [-1, 0, 1])
          for (final dy in [-1, 0, 1])
            was
                .where((p) => here.isBoundsSafe(p.x + dx, p.y + dy))
                .map((p) => (p.g - here.getPixel(p.x + dx, p.y + dy).g).abs())
                .average,
      ].min,
      lessThan(12),
    );
  });

  test('too much text in a scan goes on below, and says when something is there', () async {
    final from = await scanned('letter'),
        block = await blockOf(from, 'and call us').catchError((_) => blockOf(from, 'The patch'));
    final (free, report) = await change(
      from,
      ChangeText(1, block, text: '${block.text} Please bring both keys with you.'),
    );
    expect(report.runsInto, isFalse);
    expect(await textOf(free), contains('bring both keys'));
    final more = List.filled(12, 'Please bring both keys and the papers with you.').join(' ');
    final (_, crowded) = await change(from, ChangeText(1, block, text: '${block.text} $more'));
    expect(crowded.runsInto, isTrue);
  });

  test('taking words out of a scan leaves paper, and the lines of the table', () async {
    final from = await scanned('letter'), before = await look(from, 'gone-before');
    final block = await blockOf(from, 'Hull');
    final (to, _) = await change(from, RemoveText(1, block));
    final after = await look(to, 'gone-after');
    expect(darkness(before, block.rect), greaterThan(0.05));
    expect(darkness(after, block.rect), lessThan(0.012));
    final below = PdfRect(block.rect.left, block.rect.bottom - 1, block.rect.right, block.rect.bottom - 14);
    expect(darkness(after, below), closeTo(darkness(before, below), 0.004));
    expect(await textOf(to), isNot(contains('repaint')));
    expect((await blocksOf(to)).where((b) => b.text.startsWith('Hull')), isEmpty);
  });

  test('words in a scan can be moved, and look different', () async {
    final from = await scanned('letter'), block = await blockOf(from, 'Before and after');
    final (moved, report) = await change(from, ChangeText(1, block, dx: 20, dy: -30));
    final now = await blockOf(moved, 'Before and after');
    expect(now.rect.left, closeTo(block.rect.left + 20, 1));
    expect(now.rect.top, closeTo(block.rect.top - 30, 1));
    expect(darkness(await look(moved, 'moved'), block.rect), lessThan(0.012));
    expect(report.runsInto, isFalse);

    final bold = block.look.copyWith(bold: true, color: 0xb02020);
    final (dressed, _) = await change(from, ChangeText(1, block, look: bold));
    await look(dressed, 'bold');
    final red = (await blockOf(dressed, 'Before and after')).look;
    expect(red.bold, isTrue);
    expect((red.color >> 16) - (red.color >> 8 & 255), greaterThan(80));
  });

  test('a crooked scan stays as crooked as it is', () async {
    const tilt = 0.02;
    final from = await scanned('letter', tilt: tilt), block = await blockOf(from, 'Quote');
    expect(block.scan!.uy, closeTo(-sin(tilt), 0.003));
    final (to, _) = await change(from, ChangeText(1, block, text: 'Quote 2041 for Theo Marchetti'));
    await look(to, 'crooked');
    final now = await blockOf(to, 'Quote');
    expect(now.text, 'Quote 2041 for Theo Marchetti');
    expect(now.scan!.baselines.single, closeTo(block.scan!.baselines.single, 0.5));
  });

  /// [from] with its picture changed by [body].
  String repacked(String from, PdfData Function(PlainPdf file, PdfData picture) body) {
    final file = PlainPdf.parse(File(from).readAsBytesSync());
    final MapEntry(:key, :value) = file.objects.entries.firstWhere(
      (e) => e.value is PdfData && '${(e.value as PdfData).dict['/Subtype']}' == '/Image',
    );
    file.objects[key] = body(file, value as PdfData);
    final to = tempPath('repacked-${n++}.pdf');
    File(to).writeAsBytesSync(file.write());
    return to;
  }

  test('a scan in just black and white stays one', () async {
    final from = repacked(await scanned('letter'), (file, picture) {
      return scanData(img.decodeJpg(picture.bytes)!, {'/BitsPerComponent': const PdfAtom('1')});
    });
    final block = await blockOf(from, 'Quote');
    final (to, _) = await change(from, ChangeText(1, block, text: 'Quote 2041 for Theo Marchetti'));
    await look(to, 'black-and-white');
    expect((await blockOf(to, 'Quote')).text, 'Quote 2041 for Theo Marchetti');
    final data = PlainPdf.parse(File(to).readAsBytesSync()).objects.values.whereType<PdfData>();
    final pictures = data.where((d) => '${d.dict['/Subtype']}' == '/Image').toList();
    expect(pictures.map((d) => '${d.dict['/BitsPerComponent']}'), ['1'], reason: 'The old one is gone');
    expect(File(to).lengthSync(), lessThan(File(from).lengthSync() * 1.2));
  });

  test('a scan in layers says so', () async {
    final from = repacked(await scanned('letter'), (file, picture) {
      final mask = PdfData.pack(Uint8List(100), const {});
      picture.dict['/SMask'] = file.add(PdfData(mask.dict, mask.bytes));
      return picture;
    });
    final block = await blockOf(from, 'Quote');
    await expectLater(
      change(from, ChangeText(1, block, text: 'Quote')),
      throwsA(isA<EngineException>().having((e) => e.message, 'message', contains('layers'))),
    );
  });
}
