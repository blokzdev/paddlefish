import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:paddlefish/engine/engine.dart';
import 'package:paddlefish/engine/pictures.dart';
import 'package:pdfrx_engine/pdfrx_engine.dart' hide PdfPoint;

import 'support.dart';

/// A document that is edited step by step.
class Desk {
  Desk(this.path);
  String path;
  final engine = const Engine(testFonts);
  static int _made = 0;

  Future<PdfDocument> open() => PdfDocument.openFile(path);

  Future<PageParts> parts([int page = 1]) async {
    final doc = await open();
    final parts = await engine.readParts(doc, page);
    await doc.dispose();
    return parts;
  }

  Future<TextBlock> text(String start, [int page = 1]) async =>
      (await parts(page)).texts.firstWhere((t) => t.text.startsWith(start), orElse: () => fail('No "$start"'));

  Future<EditReport> make(PageEdit edit) async {
    final to = tempPath('edit${_made++}.pdf');
    final report = await engine.editPage(from: path, edit: edit, to: to);
    path = to;
    return report;
  }

  Future<img.Image> shot(String name, [int page = 1, double scale = 1.5]) async {
    final doc = await open();
    final image = await snap(doc, page, name, scale: scale);
    await doc.dispose();
    return image;
  }

  Future<String> words([int page = 1]) async {
    final doc = await open();
    final text = (await doc.pages[page - 1].loadStructuredText()).fullText;
    await doc.dispose();
    return text;
  }
}

void main() {
  setUpAll(startEngine);

  test('changes a price and keeps it lined up', () async {
    final desk = Desk('test/fixtures/letter.pdf');
    final before = await desk.text(r'$1,055.50');
    final report = await desk.make(ChangeText(1, before, text: r'$15,105.50'));
    expect(report.otherFont, isFalse);
    final after = await desk.text(r'$15,105.50');
    expect(after.rect.right, closeTo(before.rect.right, 0.3));
    expect(after.look, before.look);
    expect(await desk.words(), isNot(contains('1,055')));
    await desk.shot('edit_price');
  });

  test('sets a paragraph anew when words change', () async {
    final desk = Desk('test/fixtures/letter.pdf');
    final before = await desk.text('The patch');
    final text = before.text.replaceFirst(
      'two days',
      'three days, or perhaps even four if the weather stays as cold as it is, for all of the glue',
    );
    await desk.make(ChangeText(1, before, text: text));
    final after = await desk.text('The patch');
    expect(after.text, text);
    expect(after.lines.length, 4);
    expect(after.rect.right, closeTo(before.rect.right, 1));
    await desk.shot('edit_paragraph');
    // And back again, which should take up the same room as at first.
    await desk.make(ChangeText(1, after, text: before.text));
    final again = await desk.text('The patch');
    expect(again.lines.length, 3);
    expect(again.rect.bottom, closeTo(before.rect.bottom, 0.5));
    await desk.shot('edit_paragraph_back');
  });

  test('restyles, moves and removes text', () async {
    final desk = Desk('test/fixtures/letter.pdf');
    var t = await desk.text('Riverside Boat Repair');
    await desk.make(ChangeText(1, t, look: t.look.copyWith(color: 0xB3261E, size: 30)));
    t = await desk.text('Quote 2041');
    await desk.make(ChangeText(1, t, dx: 200, dy: -4));
    t = await desk.text('Thank you');
    await desk.make(ChangeText(1, t, look: t.look.copyWith(italic: true, type: Typeface.sans)));
    t = await desk.text('Replace');
    await desk.make(ChangeText(1, t, text: 'Replace new bilge pump and hose'));
    t = await desk.text('Hull patch');
    await desk.make(RemoveText(1, t));
    t = await desk.text('Before and after');
    await desk.make(ChangeText(1, t, width: 60));
    await desk.shot('edit_styles');
    final parts = await desk.parts();
    expect(parts.texts.any((t) => t.text.contains('Hull patch')), isFalse);
    expect((await desk.text('Riverside Boat Repair')).look.size, closeTo(30, 0.1));
    expect((await desk.text('Thank you')).look.italic, isTrue);
    expect((await desk.text('Before and')).lines.length, 2);
  });

  test('uses a matching font for letters the document lacks', () async {
    final desk = Desk('test/fixtures/letter.pdf');
    final before = await desk.text('Quote 2041');
    final report = await desk.make(ChangeText(1, before, text: 'Quote 2041 for Zoë Ångström & sons'));
    expect(report.otherFont, isTrue);
    expect((await desk.text('Quote')).text, 'Quote 2041 for Zoë Ångström & sons');
    // Its size in the file stays small.
    expect(File(desk.path).lengthSync() - File('test/fixtures/letter.pdf').lengthSync(), lessThan(30000));
    await desk.shot('edit_font');
    final arabic = await desk.text('Quote');
    await expectLater(desk.make(ChangeText(1, arabic, text: 'مرحبا')), throwsA(isA<EngineException>()));
  });

  test('keeps spacing, gradients and everything else on a rich page', () async {
    final desk = Desk('test/fixtures/rich.pdf');
    final t = await desk.text('Patient');
    await desk.make(ChangeText(1, t, text: 'Patient Lindqvist 9 was here'));
    await desk.shot('edit_rich');
    expect((await desk.text('Patient')).text, 'Patient Lindqvist 9 was here');
    await desk.shot('edit_rich');
  });

  test('edits turned pages, small caps of pages and adds text upright', () async {
    final desk = Desk('test/fixtures/odd.pdf');
    for (final page in [2, 3, 4, 5]) {
      final t = await desk.text('The river', page);
      await desk.make(ChangeText(page, t, text: t.text.replaceFirst('river', 'broad and winding river')));
      final doc = await desk.open(), turns = doc.pages[page - 1].rotation.index;
      await doc.dispose();
      final at = switch (turns) {
        1 => const PdfPoint(60, 100),
        2 => const PdfPoint(500, 100),
        3 => const PdfPoint(560, 700),
        _ => const PdfPoint(60, 60),
      };
      await desk.make(
        AddText(page, 'Added here,\nupright', const TextLook(size: 16, color: 0x0D5C63), at, width: 300, turns: turns),
      );
      expect((await desk.parts(page)).texts.map((t) => t.text), contains('Added here,\nupright'));
      await desk.shot('edit_odd$page', page);
    }
  });

  test('keeps typed line ends and alignment through later edits', () async {
    final desk = Desk('test/fixtures/letter.pdf');
    const look = TextLook(type: Typeface.serif, size: 13, color: 0x1D5FBF);
    await desk.make(const AddText(1, 'First\n\nThird', look, PdfPoint(72, 200), width: 400));
    var t = await desk.text('First');
    expect(t.text, 'First\n\nThird');
    expect(t.look, look);
    await desk.make(ChangeText(1, t, text: 'First line that is much longer than before\n\nThird\nFourth'));
    t = await desk.text('First');
    expect(t.text, 'First line that is much longer than before\n\nThird\nFourth');
    expect(t.lines.length, 3);
    // A centered footer stays centered, on two lines and at another size.
    var foot = await desk.text('Riverside Boat Repair, 12');
    final middle = (foot.rect.left + foot.rect.right) / 2;
    await desk.make(ChangeText(1, foot, text: 'Riverside Boat Repair, 12 Slipway Lane\nOpen all winter'));
    foot = await desk.text('Riverside Boat Repair, 12');
    await desk.make(ChangeText(1, foot, look: foot.look.copyWith(size: 14)));
    foot = await desk.text('Riverside Boat Repair, 12');
    expect(foot.text, 'Riverside Boat Repair, 12 Slipway Lane\nOpen all winter');
    for (final l in foot.lines) {
      expect((l.left + l.right) / 2, closeTo(middle, 0.3));
    }
    await desk.shot('edit_breaks');
  });

  test('leaves text where it is when nothing about it changes', () async {
    // Lines that end at the same place, one that starts with a tiny blank, and one that starts with a small star.
    final desk = Desk(
      written('''
BT /F1 12 Tf 1 0 0 1 443.31 700 Tm (Total: 21) Tj ET
BT /F1 12 Tf 1 0 0 1 433.97 680 Tm (All of it: 31) Tj ET
BT /F1 3 Tf 1 0 0 1 72 600 Tm ( ) Tj /F1 40 Tf (Pencil) Tj ET
BT /F1 40 Tf 1 0 0 1 72 550 Tm (Smiley) Tj ET
BT /F1 6 Tf 1 0 0 1 72 404 Tm (*) Tj /F1 12 Tf 1 0 0 1 75 400 Tm (Equal shares) Tj ET
'''),
    );
    final parts = await desk.parts(), start = desk.path, before = await desk.shot('edit_same_before');
    expect(parts.texts, hasLength(5));
    expect(parts.texts.take(2).map((t) => t.align), everyElement(MarkupAlign.right));
    // How large most of it is, not how large the first sign is.
    expect(parts.texts[2].rect.height, closeTo(40, 1));
    expect(parts.texts[4].look.size, 12);
    expect(parts.texts[4].rect.height, closeTo(12, 0.5));
    for (final t in parts.texts) {
      desk.path = start;
      final report = await desk.make(ChangeText(1, t));
      expect(report.madeRoom, isFalse, reason: t.text);
      final after = await desk.shot('edit_same_after');
      expect(after.every((p) => (p.g - before.getPixel(p.x, p.y).g).abs() <= 24), isTrue, reason: t.text);
    }
    // One digit for another of the same width moves nothing.
    desk.path = start;
    await desk.make(ChangeText(1, parts.texts.first, text: 'Total: 31'));
    final total = await desk.text('Total');
    expect(total.rect.left, closeTo(parts.texts.first.rect.left, 0.1));
  });

  test('makes room for a paragraph that gets longer', () async {
    final desk = Desk('test/fixtures/news.pdf');
    final before = await desk.parts(), crane = before.texts.firstWhere((t) => t.text.startsWith('The old crane'));
    Future<List<double>> links() async {
      final doc = await desk.open(), links = await doc.pages.first.loadLinks();
      await doc.dispose();
      return [for (final l in links) l.rects.first.top]..sort();
    }

    final linksBefore = await links();
    expect(linksBefore, hasLength(5));
    final report = await desk.make(ChangeText(1, crane, text: '${crane.text} Nobody was hurt, and the tea was good.'));
    expect(report.madeRoom, isTrue);
    expect(report.runsInto, isFalse);
    final after = await desk.parts();
    expect(after.texts.firstWhere((t) => t.text.startsWith('The old crane')).lines.length, crane.lines.length + 1);
    PdfRect at(PageParts p, String start, [int which = 0]) =>
        p.texts.where((t) => t.text.startsWith(start)).elementAt(which).rect;
    for (final (start, which) in [('On a clear', 0), ('Photo:', 0), ('Eleven boats', 0)]) {
      expect(at(after, start, which).top, closeTo(at(before, start, which).top - 14.5, 0.3), reason: start);
    }
    expect(after.pictures.single.rect.top, closeTo(before.pictures.single.rect.top - 14.5, 0.3));
    // The other column and the page number stay where they are.
    expect(at(after, 'Dates').top, closeTo(at(before, 'Dates').top, 0.1));
    expect(at(after, 'Page 1').top, closeTo(at(before, 'Page 1').top, 0.1));
    expect(await links(), [for (final top in linksBefore) closeTo(top - 14.5, 0.3)]);
    await desk.shot('edit_room');
  });

  test('says so when there is no room to make', () async {
    final desk = Desk('test/fixtures/news.pdf');
    final cell = await desk.text('Brake pads, front', 2);
    final report = await desk.make(
      ChangeText(2, cell, text: 'Brake pads, front ${'and all that belongs to them ' * 4}'),
    );
    expect(report.madeRoom, isFalse);
    expect(report.runsInto, isTrue);
    await desk.shot('edit_no_room', 2);
  });

  test('knows a list, the edge prices line up on, and how wide a column is', () async {
    final desk = Desk('test/fixtures/news.pdf'), texts = (await desk.parts()).texts;
    TextBlock text(String start) => texts.firstWhere((t) => t.text.startsWith(start));
    expect(text('October 3:').text, 'October 3: Open day at the lighthouse');
    expect(text('November 7:').text, 'November 7: Club dinner, 7 pm');
    expect(text('Issue 12').align, MarkupAlign.right);
    expect(text('Page 1').align, MarkupAlign.center);
    final column = text('On a clear').rect;
    expect(text('Eleven boats').rect.right + text('Eleven boats').roomAfter, closeTo(column.right, 0.5));

    // A line that gets longer stays within its column.
    await desk.make(
      ChangeText(1, text('October 3:'), text: 'October 3: Open day at the lighthouse, 2 pm, with tea and cake for all'),
    );
    final longer = await desk.text('October 3:');
    expect(longer.lines.length, 2);
    expect(longer.rect.right, lessThan(column.right + 262));
    expect((await desk.text('October 15:')).text, 'October 15: Last day for crane parts');

    for (final price in [r'$139.00', r'$189.00']) {
      final before = await desk.text(price, 2);
      expect(before.align, MarkupAlign.right);
      await desk.make(ChangeText(2, before, text: '\$1,${price.substring(1)}'));
      final after = await desk.text('\$1,${price.substring(1)}', 2);
      expect(after.rect.right, closeTo(before.rect.right, 0.2));
    }
    expect((await desk.text('Small dent', 2)).align, MarkupAlign.left);
    await desk.shot('edit_list');
    await desk.shot('edit_prices', 2);
  });

  test('moves and removes several at once', () async {
    final desk = Desk('test/fixtures/news.pdf'), before = await desk.parts();
    final photo = before.pictures.single, caption = before.texts.firstWhere((t) => t.text.startsWith('Photo'));
    final to = photo.rect.translate(0, -6);
    final report = await desk.make(Several(1, [ChangePicture(1, photo, to: to), ChangeText(1, caption, dy: -6)]));
    expect(report.areas.length, 2);
    final after = await desk.parts();
    expect(after.pictures.single.rect.top, closeTo(to.top, 0.1));
    expect((await desk.text('Photo')).rect.top, closeTo(caption.rect.top - 6, 0.1));

    final row = [
      for (final start in ['Windshield', '2 h', r'$320.00']) await desk.text(start, 2),
    ];
    await desk.make(Several(2, [for (final t in row) RemoveText(2, t)]));
    expect(await desk.words(2), allOf(isNot(contains('Windshield')), isNot(contains('320')), contains('Small dent')));
  });

  test('takes pictures with 16 bits to a color', () async {
    final picture = img.Image(width: 40, height: 30, format: img.Format.uint16, numChannels: 4);
    for (final p in picture) {
      p.setRgba(65535, 32768, 0, 65535);
    }
    final desk = Desk('test/fixtures/letter.pdf'), made = (await preparePicture(img.encodePng(picture)))!;
    await desk.make(AddPicture(1, made, const PdfRect(100, 200, 140, 170)));
    final page = await desk.shot('edit_16bit', 1, 2);
    final at = page.getPixel(240, page.height - 370);
    expect([at.r, at.g, at.b].map((v) => (v / 32).round()), [8, 4, 0]);
  });

  test('moves, turns, swaps, adds and removes pictures', () async {
    final desk = Desk('test/fixtures/letter.pdf');
    var parts = await desk.parts();
    final round = parts.pictures[0], r = round.rect;
    final to = PdfRect(r.left + 60, r.top - 130, r.left + 60 + r.width * 1.5, r.top - 130 - r.height * 1.5);
    final report = await desk.make(ChangePicture(1, round, to: to));
    expect(report.areas.single.left, closeTo(to.left, 0.1));
    parts = await desk.parts();
    expect(parts.pictures.length, 2);
    final shot = await desk.shot('edit_pictures1');
    // Still round: its corner shows the paper, its middle the picture.
    img.Pixel at(double x, double y) => shot.getPixel((x * 1.5).round(), ((792 - y) * 1.5).round());
    expect(at(to.left + 4, to.top - 4).r, 255);
    expect(at(to.left + to.width / 2, to.top - to.height / 2).r, lessThan(250));
    expect(at(r.left + r.width / 2, r.top - r.height / 2).r, 255);

    final square = img.Image(width: 80, height: 40, numChannels: 4)..clear(img.ColorRgba8(200, 30, 30, 120));
    final png = (bytes: img.encodePng(square), width: 80, height: 40);
    final crop = parts.pictures.reduce((a, b) => a.rect.width > b.rect.width ? a : b);
    await desk.make(ChangePicture(1, crop, turn: true));
    await desk.shot('edit_pictures2');
    parts = await desk.parts();
    await desk.make(SwapPicture(1, parts.pictures.last, png));
    await desk.make(AddPicture(1, png, const PdfRect(400, 200, 500, 150)));
    await desk.shot('edit_pictures3');
    parts = await desk.parts();
    expect(parts.pictures.length, 3);
    while (parts.pictures.isNotEmpty) {
      await desk.make(RemovePicture(1, parts.pictures.last));
      parts = await desk.parts();
    }
    await desk.shot('edit_pictures4');
    // The photos are really gone, not just out of sight.
    expect(latin1.decode(File(desk.path).readAsBytesSync()), isNot(contains('/Subtype /Image')));
  });
}
