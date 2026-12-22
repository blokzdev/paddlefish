import 'package:flutter_test/flutter_test.dart';
import 'package:paddlefish/features/redact/finder.dart';

void main() {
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
    expect(found('Passport no. X1234567 and account: 00123456'), {
      Detail.id: ['X1234567', '00123456'],
    });
  });

  test('leaves ordinary numbers alone', () {
    for (final text in [
      'Total due: \$1,240.00 by the 1st',
      'Invoice 2041, page 3 of 12',
      'Between 1914 and 1918 there were 65,000,000',
      'Score 1 2 3 4 5 6 7 8',
      '12.50 13.75 14.20',
      'ISBN-like 4111 1111 1111 1112',
      'version 10.4.2.1093',
      'In 24 hours they walked a long way',
      'The ID card is blue',
    ]) {
      expect(found(text), isEmpty, reason: text);
    }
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
