import 'dart:ui' as ui;

import 'package:collection/collection.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paddlefish/engine/engine.dart';
import 'package:paddlefish/features/edit/block_layout.dart';
import 'package:paddlefish/features/edit/edit_part.dart';
import 'package:paddlefish/features/edit/guides.dart';
import 'package:paddlefish/features/edit/paper_color.dart';
import 'package:paddlefish/features/edit/reading_order.dart';

import 'engine/edit_test.dart' show Desk;
import 'engine/support.dart';
import 'screens/stage.dart' show Stage;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await startEngine();
    await Stage.loadFonts();
  });

  TypedText typed(TextBlock block, {TextLook? look}) => TypedText(
    page: 1,
    look: look ?? block.look,
    at: block.start,
    angle: 0,
    width: block.rect.width,
    area: block.rect,
    block: block,
  );

  test('breaks lines where the page does while typing, whatever font it uses', () async {
    var seen = 0, same = 0;
    for (final name in ['news', 'letter', 'report', 'rich']) {
      for (final block in (await Desk('test/fixtures/$name.pdf').parts()).texts) {
        if (block.lines.length < 3) continue;
        // As on a screen. Heights of lines are rounded to whole pixels, which at the size of the page is too rough.
        const zoom = 3.0;
        final layout = BlockLayout(typed(block)), width = block.rect.width * zoom * BlockLayout.give;
        final painter = TextPainter(
          text: TextSpan(text: block.text, style: layout.style(zoom)),
          textAlign: layout.align,
          textDirection: TextDirection.ltr,
        )..layout(minWidth: width, maxWidth: width);
        final lines = <int>[];
        for (var at = 0; at < block.text.length;) {
          final line = painter.getLineBoundary(TextPosition(offset: at));
          lines.add(line.start);
          at = line.end;
        }
        // As high as on the page, too, or what is below would be covered.
        expect(
          painter.height,
          closeTo(block.pitch * zoom * lines.length, block.pitch * zoom * 0.2),
          reason: block.text,
        );
        painter.dispose();
        seen++;
        lines.equals(block.starts) ? same++ : printOnFailure('$name: ${block.text}\n$lines not ${block.starts}');
      }
    }
    expect(seen, greaterThan(6));
    // Now and then one line would need narrower letters than the document's, and the next one wider ones.
    expect(same, greaterThanOrEqualTo(seen - 1));
  });

  test('knows a stretched paragraph and which letter was pointed at', () async {
    final block = await Desk('test/fixtures/news.pdf').text('The old crane');
    expect(block.isJustified, isTrue);
    // Its spaces aren't counted as wide as they are on the page.
    expect(block.length, lessThan(block.rect.width * block.lines.length));
    final layout = BlockLayout(typed(block));
    expect(layout.letterAt(PdfPoint(block.rect.left, block.rect.top - 3)), 0);
    expect(layout.letterAt(PdfPoint(block.rect.right, block.rect.bottom + 1)), block.text.length);
    final second = block.text.indexOf('November');
    expect(layout.letterAt(PdfPoint(block.rect.left, block.start.y - block.pitch)), second);
    // Another font is shown as it is.
    final other = BlockLayout(typed(block, look: block.look.copyWith(type: Typeface.mono)));
    expect(other.style(2).letterSpacing, 0);
    expect(other.style(2).fontSize, block.look.size * 2);
  });

  test('reads columns one after another, and a table row by row', () async {
    final desk = Desk('test/fixtures/news.pdf');
    Future<List<String>> read(int page) async => [
      for (final p in inReadingOrder(page, await desk.parts(page)))
        p.text?.text.split(RegExp('[ \n]')).take(2).join(' ') ?? 'picture',
    ];
    final news = await read(1);
    expect(news.take(4), ['Harbor News', 'Issue 12,', 'The crane', 'The old']);
    expect(news.indexOf('picture'), lessThan(news.indexOf('Photo: M.')));
    expect(news.indexOf('Eleven boats'), lessThan(news.indexOf('Dates')));
    expect(news.last, 'Page 1');
    expect((await read(2)).skip(4), containsAllInOrder(['Oil change', '30 min', r'$49.00', 'Windshield', '2 h']));
  });

  test('finds the color of the paper between the letters', () async {
    ui.Image paint(void Function(ui.Canvas) draw) {
      final recorder = ui.PictureRecorder();
      draw(ui.Canvas(recorder));
      return recorder.endRecording().toImageSync(200, 100);
    }

    final cream = paint((canvas) {
      canvas.drawColor(const Color(0xFFFAF3E3), BlendMode.src);
      for (var x = 10.0; x < 200; x += 12) {
        canvas.drawRect(Rect.fromLTWH(x, 20, 4, 60), Paint()..color = const Color(0xFF223344));
      }
    });
    expect(await commonColor(cream, const Rect.fromLTWH(5, 10, 300, 80)), const Color(0xFFFAF3E3));
    expect(await commonColor(cream, const Rect.fromLTWH(300, 10, 50, 50)), isNull);
    final sky = paint(
      (canvas) => canvas.drawPaint(
        Paint()..shader = ui.Gradient.linear(Offset.zero, const Offset(200, 100), const [Colors.blue, Colors.orange]),
      ),
    );
    expect(await commonColor(sky, const Rect.fromLTWH(0, 0, 200, 100)), isNull);
  });

  test('pulls what is moved in line with its neighbors, and shows how', () {
    const page = Rect.fromLTWH(0, 0, 600, 800), other = Rect.fromLTWH(100, 100, 200, 50);
    // Near the left edge of the other box.
    var (to, guides) = lineUp(const Rect.fromLTWH(103, 300, 80, 20), [other], page);
    expect(to, const Rect.fromLTWH(100, 300, 80, 20));
    expect(guides.single, (const Offset(100, 90), const Offset(100, 330)));
    // Near nothing.
    (to, guides) = lineUp(const Rect.fromLTWH(130, 300, 80, 20), [other], page);
    expect(to, const Rect.fromLTWH(130, 300, 80, 20));
    expect(guides, isEmpty);
    // In the middle of the page, and level with the other box.
    (to, guides) = lineUp(const Rect.fromLTWH(352, 102, 200, 50), [other], page);
    expect(to.top, 100);
    expect(guides.length, 3);
  });
}
