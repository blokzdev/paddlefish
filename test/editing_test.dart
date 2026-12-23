import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:paddlefish/features/edit/guides.dart';
import 'package:paddlefish/features/edit/reading_order.dart';

import 'engine/edit_test.dart' show Desk;
import 'engine/support.dart';

void main() {
  setUpAll(startEngine);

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
