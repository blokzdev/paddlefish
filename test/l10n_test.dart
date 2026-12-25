import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show GlobalMaterialLocalizations;
import 'package:paddlefish/core/letters.dart';
import 'package:paddlefish/engine/form_rules.dart';
import 'package:paddlefish/l10n/gen/gen.dart';
import 'package:paddlefish/l10n/l10n.dart';

void main() {
  tearDown(() => speak(const Locale('en')));

  Map<String, Object?> texts(String tag) =>
      jsonDecode(File('lib/l10n/app_${tag.replaceAll('-', '_')}.arb').readAsStringSync()) as Map<String, Object?>;

  /// The names of what is filled in, without the words inside of plurals and choices.
  Set<String> filledIn(String text) =>
      RegExp(r'\{(\w+)(?=[,}])')
          .allMatches(text.replaceAll(RegExp(r'(?:=\d+|\b(?:zero|one|two|few|many|other|click))\{'), '<'))
          .map((m) => m[1]!)
          .toSet();

  test('every language says everything, and fills in the same', () {
    final english = texts('en')..removeWhere((key, _) => key.startsWith('@'));
    for (final tag in languages.keys) {
      final its = texts(tag)..removeWhere((key, _) => key.startsWith('@'));
      expect(its.keys.toSet().difference(english.keys.toSet()), isEmpty, reason: tag);
      // Spain only has what is said differently there.
      if (!tag.contains('-')) expect(english.keys.toSet().difference(its.keys.toSet()), isEmpty, reason: tag);
      its.forEach((key, text) => expect(filledIn('$text'), filledIn('${english[key]}'), reason: '$tag: $key'));
    }
  });

  test('the languages are the same in our settings, in the app and in those of Android', () {
    final made = {for (final l in L10n.supportedLocales) l.toLanguageTag()};
    expect(languages.keys.toSet(), made);
    final xml = File('android/app/src/main/res/xml/locales.xml').readAsStringSync();
    expect(RegExp('android:name="([^"]+)"').allMatches(xml).map((m) => m[1]).toSet(), made);
  });

  test('speaks the language someone picked, or the first one of the device that we know', () {
    String spoken(String? chosen, List<Locale> device) => localeFor(chosen, device).toLanguageTag();
    const german = Locale('de', 'AT'), greek = Locale('el', 'GR');
    expect(spoken(null, const [greek, german]), 'de-AT');
    expect(spoken(null, const [greek]), 'en');
    expect(spoken(null, const []), 'en');
    expect(
      spoken(null, const [Locale.fromSubtags(languageCode: 'tr', scriptCode: 'Latn', countryCode: 'TR')]),
      'tr-TR',
    );
    expect(spoken('fr', const [german]), 'fr');
    expect(spoken('en', const [german, Locale('en', 'GB')]), 'en-GB');
    expect(spoken('es', const [Locale('es', 'ES')]), 'es-419');
    expect(spoken('es', const [Locale('es', 'MX')]), 'es-MX');
    expect(spoken('es-ES', const [german]), 'es-ES');
    expect(spoken('xx', const [german]), 'de-AT', reason: 'one that a later version knew');
  });

  test('writes days, numbers and paper as people there do', () async {
    final day = DateTime(2026, 1, 31);
    Future<List<String>> written(Locale l) async {
      // The app does this when it starts to speak a language.
      await GlobalMaterialLocalizations.delegate.load(l);
      speak(l);
      return [dayText(day), numberText(1.5, 1), paperText(595.3, 841.9), paperText(612, 792), paperText(200, 100)];
    }

    expect(await written(const Locale('en')), [
      'Jan 31, 2026',
      '1.5',
      'A4, 8.3 × 11.7 in',
      'Letter, 8.5 × 11 in',
      '2.8 × 1.4 in',
    ]);
    expect((await written(const Locale('en', 'GB'))).take(3), ['31 Jan 2026', '1.5', 'A4, 210 × 297 mm']);
    expect((await written(const Locale('de', 'AT'))).take(3), ['31. Jan. 2026', '1,5', 'A4, 210 × 297 mm']);
    expect((await written(const Locale('fr'))).take(2), ['31 janv. 2026', '1,5']);
    expect((await written(const Locale('es', '419')))[1], '1.5');
    expect((await written(const Locale('fr', 'CA')))[3], 'Letter, 8,5 × 11 in');
  });

  test('writes percentages as people there do', () {
    String written(Locale l) {
      speak(l);
      return percentText(0.2).replaceAll(RegExp(r'\s'), ' ');
    }

    expect(written(const Locale('en')), '20%');
    expect(written(const Locale('de')), '20 %');
    expect(written(const Locale('fr', 'CA')), '20 %');
    expect(written(const Locale('tr')), '%20');
  });

  test('names go into sentences with the capitals of the language', () {
    expect(inSentence('Add text'), 'add text');
    speak(const Locale('de'));
    expect(inSentence('Text hinzufügen'), 'Text hinzufügen');
    speak(const Locale('tr'));
    expect([inSentence('İmza'), inSentence('Işık')], ['imza', 'ışık']);
  });

  test('capitals and accents make no difference to someone looking for a word', () {
    for (final (typed, there) in [
      ('Muñoz', 'MUNOZ'),
      ('munoz', 'Mun\u0303oz'),
      ('IŞIK', 'ışık'),
      ('isik', 'IŞIK'),
      ('Łódź', 'lodz'),
      ('İstanbul', 'istanbul'),
    ]) {
      final pattern = RegExp(typed.split('').map(anyFormOf).join(), caseSensitive: false, unicode: true);
      expect(there, matches(pattern), reason: '$typed, $there');
    }
    expect(plainLetters('İSTANBUL, Łódź, Straße'), 'istanbul, lodz, straße');
    expect(RegExp(anyFormOf('.'), unicode: true).hasMatch('a'), isFalse);
  });

  test('a stamp in Turkish has the capitals of Turkish', () {
    expect(inCapitals('Gizli'), 'GIZLI');
    speak(const Locale('tr'));
    expect(inCapitals('Gizli'), 'GİZLİ');
  });

  test('reads a day in the order people write it, unless the form asks for another', () {
    const open = FieldRules(hint: FieldHint.date), us = FieldRules(datePattern: 'mm/dd/yyyy');
    final day = DateTime(2026, 2, 3);
    expect(open.read('2/3/2026'), day);
    expect(open.read('Feb 3, 2026'), day);
    expect(open.read('2026-02-03'), day);
    speak(const Locale('de', 'DE'));
    expect(open.read('3.2.2026'), day);
    expect(open.read('3. Februar 2026'), day);
    expect(us.read('02/03/2026'), day);
    expect(open.read('3 şubat 2026'), day);
  });
}
