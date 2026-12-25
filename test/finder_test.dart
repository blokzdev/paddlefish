import 'dart:convert';
import 'dart:io';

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

  test('knows the numbers people have elsewhere, by their check digits', () {
    for (final (id, wrong) in [
      ('12345678Z', '12345678A'),
      ('12.345.678-Z', null),
      ('X1234567L', 'X1234567A'),
      ('529.982.247-25', '529.982.247-26'),
      ('11.222.333/0001-81', null),
      ('12.345.678-5', null),
      ('20-12345678-6', '20-12345678-5'),
      ('GOMC850314HDFRRL09', null),
      ('GOMC850314AB1', null),
      ('2 85 07 75 123 456 55', null),
      ('285077512345655', '285077512345656'),
      ('RSSMRA85T10A562S', null),
      ('12345678950', '12345678951'),
      ('85031412347', '85031412346'),
      ('3174051403850001', '3174059903850001'),
      ('AB 12 34 56 C', null),
    ]) {
      expect(found('Here: $id.')[Detail.id], [id], reason: id);
      if (wrong != null) expect(found('Here: $wrong.')[Detail.id], isNull, reason: wrong);
    }
  });

  test('knows what a number is called elsewhere', () {
    for (final (text, id) in [
      ('Kundennummer: 4711 0815', '4711 0815'),
      ('Kunden-Nr. 47110815', '47110815'),
      ('Steuer-ID 65 929 970 489', '65 929 970 489'),
      ('Reisepass C01X00T47', 'C01X00T47'),
      ('Numéro de compte : 00123 45678', '00123 45678'),
      ('Permis de conduire n° 12AB34567', '12AB34567'),
      ('Número de cuenta: 0012 3456', '0012 3456'),
      ('Póliza nº 88123-4', '88123-4'),
      ('Conta: 12345-6', '12345-6'),
      ('Codice fiscale 01234567890', '01234567890'),
      ('BSN 1112 22333', '1112 22333'),
      ('Polisnummer 99 88 77', '99 88 77'),
      ('Nr klienta: 5550123', '5550123'),
      ('Dowód osobisty ABA 300000', 'ABA 300000'),
      ('Nomor rekening: 1234567890', '1234567890'),
      ('Hesap numarası: 12345678', '12345678'),
      ('Müşteri no: 443322', '443322'),
    ]) {
      expect(found(text), {
        Detail.id: [id],
      }, reason: text);
    }
  });

  test('knows the days, streets and phone numbers of other languages', () {
    for (final (text, day) in [
      ('Geburtsdatum: 14. März 1981', '14. März 1981'),
      ('Née le 14 février 1981', '14 février 1981'),
      ('Fecha de nacimiento: 14 de marzo de 1981', '14 de marzo de 1981'),
      ('Nascida em 1º de março de 1981', '1º de março de 1981'),
      ('Nata il 14 marzo 1981', '14 marzo 1981'),
      ('Geboortedatum 14 maart 1981', '14 maart 1981'),
      ('Data urodzenia: 14 sierpnia 1981', '14 sierpnia 1981'),
      ('Tanggal lahir: 14 Agustus 1981', '14 Agustus 1981'),
      ('Doğum tarihi: 14 Ağustos 1981', '14 Ağustos 1981'),
    ]) {
      expect(found(text), {
        Detail.birth: [day],
      }, reason: text);
      expect(found('Berlin, $day'), {
        Detail.date: [day],
      }, reason: day);
    }
    for (final street in [
      '12 rue de la Paix, 75002 Paris',
      '3 bis avenue Foch',
      'Hauptstraße 5, 10115 Berlin',
      'Berliner Allee 7a',
      'Kerkstraat 12, 1012 AB Amsterdam',
      'Calle Mayor 5, 28013 Madrid',
      'Rua Augusta, 1200',
      'Via Roma 10, 00184 Roma',
      'ul. Długa 5/7, 00-238 Warszawa',
      'Jl. Sudirman No. 1',
      'Atatürk Caddesi No: 12, 34000 İstanbul',
      '1 Yonge Street, Toronto, ON M5E 1W7',
    ]) {
      expect(found('An: $street.'), {
        Detail.address: [street],
      }, reason: street);
    }
    for (final phone in [
      '06 12 34 56 78',
      '01.23.45.67.89',
      '612 34 56 78',
      '601 234 567',
      '22 123 45 67',
      '(11) 91234-5678',
      '030/1234567',
      '0171 / 123 45 67',
      '0532 123 45 67',
      '0812-3456-7890',
    ]) {
      expect(found('Tel. $phone!'), {
        Detail.phone: [phone],
      }, reason: phone);
    }
  });

  test('finds nothing personal in what the app and the store say, in any language', () {
    final texts = {
      for (final file in Directory('lib/l10n').listSync().whereType<File>().where((f) => f.path.endsWith('.arb')))
        file.path: (jsonDecode(file.readAsStringSync()) as Map).values.whereType<String>().join('\n'),
      'store': File('store/translations.txt').readAsStringSync(),
      'terms': File('docs/TERMS.md').readAsStringSync(),
      'words':
          'Der Weg 3 führt weiter. Er kam via Zoom 2 mal. Tomó la vía 5. Une place 12 fois. Sur la route 66. '
          'Hasta 12345 pasos. Nie 20000 Euro. 1234567 Kunden. Sim, 12345 vezes. Platz 3 von 12. Seite 5 von 7.',
    };
    texts.forEach((name, text) {
      final all = found(text)..removeWhere((kind, _) => kind == Detail.link || kind == Detail.date);
      all[Detail.email]?.removeWhere((e) => e.endsWith('paddlefish.app'));
      all.removeWhere((_, list) => list.isEmpty);
      expect(all, isEmpty, reason: name);
    });
  });
}
