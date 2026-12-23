import 'package:flutter_test/flutter_test.dart';
import 'package:paddlefish/features/redact/finder.dart';

void main() {
  test('part of a number stands for all of it', () {
    const text = 'Call Maya at (415) 555-0132 before\nMarch 4, 2026 about 12 boats.';
    String whole(String part) {
      final at = text.indexOf(part);
      final (start, end) = wholeDetail(text, at, at + part.length);
      return text.substring(start, end);
    }

    expect(whole('0132'), '(415) 555-0132');
    expect(whole('415'), '(415) 555-0132');
    expect(whole('4,'), 'March 4, 2026');
    expect(whole('Maya'), 'Maya');
    expect(whole('12'), '12');
  });

  Map<Detail, List<String>> found(String text) {
    final out = <Detail, List<String>>{};
    for (final f in findDetails(text)) {
      (out[f.kind] ??= []).add(text.substring(f.start, f.end));
    }
    return out;
  }

  test('finds each kind of personal detail', () {
    const samples = {
      Detail.email: ['maya.lindqvist@example.com', "o'neil+tax@mail.example.co.uk"],
      Detail.phone: ['(415) 555-0132', '+44 20 7946 0958', '415-555-0132', '020 7946 0958', '4155550132', '555-0132'],
      Detail.card: ['4111 1111 1111 1111', '5500-0000-0000-0004', '378282246310005'],
      Detail.bank: ['GB29 NWBK 6016 1331 9268 19', 'DE89370400440532013000'],
      Detail.id: ['536-90-4399'],
      Detail.date: ['04/12/1986', '1986-12-04', 'December 4, 1986', '4th of March 1986', '31.01.20'],
      Detail.address: ['1600 Pennsylvania Avenue', '12 Old Mill Rd., Springfield, IL 62704', '221B Baker Street'],
      Detail.link: ['https://example.com/a?b=c', 'www.example.org'],
    };
    samples.forEach((kind, values) {
      for (final v in values) {
        expect(found('It says $v, more or less.'), {
          kind: [v],
        }, reason: v);
      }
    });
    for (final (text, id) in [
      ('Passport no. X1234567.', 'X1234567'),
      ('For account: 00123456, please', '00123456'),
      ('Account number 0048 2291 7730 at the bank', '0048 2291 7730'),
      ('Insurance ID: XGH 220 418 773', 'XGH 220 418 773'),
      ('License MN 48213', 'MN 48213'),
      ('Sort code 20-00-00', '20-00-00'),
      ('Account 00123456 1,250.00 due', '00123456'),
    ]) {
      expect(found(text), {
        Detail.id: [id],
      }, reason: text);
    }
    expect(found('Card ending in 4417, year ending in 2026'), {
      Detail.card: ['4417'],
    });
    expect(found('Date of birth: March 14, 1981. Seen on May 8, 2026. DOB 03/14/1981'), {
      Detail.birth: ['March 14, 1981', '03/14/1981'],
      Detail.date: ['May 8, 2026'],
    });
  });

  test('what a label gives away in one place is found in the others', () {
    const texts = [
      'Policy no. HFC 5530 118, born 03/14/1981',
      'HFC 5530\n118 on 03/14/1981 and 05/08/2026',
      'XHFC 5530a',
    ];
    final all = [
      for (final (i, list) in findEverywhere(texts).indexed)
        [for (final f in list) '${f.kind.name} ${texts[i].substring(f.start, f.end)}'],
    ];
    expect(all, [
      ['id HFC 5530 118', 'birth 03/14/1981'],
      ['id HFC 5530\n118', 'birth 03/14/1981', 'date 05/08/2026'],
      isEmpty,
    ]);
  });

  test('leaves ordinary numbers alone', () {
    for (final text in [
      'Total due: \$1,240.00 by the 1st',
      'Invoice 2041, page 3 of 12',
      'Between 1914 and 1918 there were 65,000,000',
      'Score 1 2 3 4 5 6 7 8',
      '12.50 13.75 14.20',
      // Not written in groups, so the check digit decides.
      'Order 4111111111111112',
      'version 10.4.2.1093',
      'In 24 hours they walked a long way',
      'The ID card is blue',
      'Policy 12 of 2026',
      'The account of 1914',
    ]) {
      expect(found(text), isEmpty, reason: text);
    }
  });

  test('knows a card by its groups, and a street by its capital', () {
    // The last digit is not what it should be. It is still written the way only cards are.
    expect(found('Paid with 4111 1111 1111 1112 today').values.expand((v) => v), ['4111 1111 1111 1112']);
    expect(found('He walked 3 Minutes house row to the river'), isEmpty);
    expect(found('We met at 12 miles road works'), isEmpty);
    expect(found('Sent to 48 Harbor Street, by post').values.expand((v) => v).single, startsWith('48 Harbor Street'));
  });

  test('reads across line breaks', () {
    const text = 'Call (415)\n555-0132 or write to 12 Mill\nStreet';
    expect(found(text), {
      Detail.phone: ['(415)\n555-0132'],
      Detail.address: ['12 Mill\nStreet'],
    });
    expect(findWords('Maya\nLindqvist and maya  lindqvist', ' Maya Lindqvist '), [(0, 14), (19, 34)]);
    expect(findWords('anything', '  '), isEmpty);
  });
}
