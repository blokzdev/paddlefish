/// The app's words, and how dates and numbers are written, in the language people read.
///
/// Reached without a `BuildContext`, because engines and models have things to say too.
library;

import 'dart:math';
import 'dart:ui';

import 'package:intl/intl.dart';

import 'gen/gen.dart';

/// Everything the app says. Each language has a file next to this one.
L10n get l10n => _l10n;
L10n _l10n = lookupL10n(const Locale('en'));

/// The language and, if known, the country. Dates and numbers follow it.
Locale get locale => _locale;
Locale _locale = const Locale('en');

/// From now on everything is said in the language of [wanted], one that [localeFor] returned.
void speak(Locale wanted) {
  if (wanted == _locale) return;
  _l10n = lookupL10n(wanted);
  _locale = wanted;
}

/// The languages to choose from, by the tag they are remembered by, each as its own people call it.
const languages = {
  'en': 'English',
  'de': 'Deutsch',
  'es': 'Español (Latinoamérica)',
  'es-ES': 'Español (España)',
  'fr': 'Français',
  'id': 'Bahasa Indonesia',
  'it': 'Italiano',
  'nl': 'Nederlands',
  'pl': 'Polski',
  'pt': 'Português (Brasil)',
  'tr': 'Türkçe',
};

/// What to speak to someone who reads the languages of the [device], best first, or picked one in our settings.
Locale localeFor(String? chosen, List<Locale> device) {
  if (languages.containsKey(chosen)) {
    final [language, ...country] = chosen!.split('-');
    // The device still knows whose dates and numbers to use, unless the choice already says that.
    final near = device.where((l) => l.languageCode == language && l.countryCode != null && l.countryCode != 'ES');
    return country.isEmpty ? _plain(near.firstOrNull ?? Locale(language)) : Locale(language, country.single);
  }
  return _plain(device.where((l) => languages.containsKey(l.languageCode)).firstOrNull ?? const Locale('en'));
}

/// Without a script, which none of our languages needs. Spanish of nowhere in particular is that of Latin America.
Locale _plain(Locale l) => Locale(l.languageCode, l.countryCode ?? (l.languageCode == 'es' ? '419' : null));

/// [name] as it reads after other words, such as in "Undo: add text". German nouns keep their capitals.
String inSentence(String name) {
  if (name.isEmpty || _locale.languageCode == 'de') return name;
  final first = name[0], isTurkish = _locale.languageCode == 'tr';
  final small = isTurkish && first == 'I'
      ? 'ı'
      : isTurkish && first == 'İ'
      ? 'i'
      : first.toLowerCase();
  return small + name.substring(1);
}

/// [words] in capitals. In Turkish that of i is İ.
String inCapitals(String words) => (_locale.languageCode == 'tr' ? words.replaceAll('i', 'İ') : words).toUpperCase();

/// [value] with [digits] after the point, or the comma.
String numberText(double value, int digits) =>
    NumberFormat.decimalPatternDigits(locale: _known(NumberFormat.localeExists), decimalDigits: digits).format(value);

/// [share], from 0 to 1, in percent: "20%", "20 %" or "%20".
String percentText(double share) => NumberFormat.percentPattern(_known(NumberFormat.localeExists)).format(share);

/// The size of a sheet of [width] by [height] points, with its name if it has one: "A4, 210 × 297 mm".
String paperText(double width, double height) {
  const known = {'A3': (842, 1191), 'A4': (595, 842), 'A5': (420, 595), 'Letter': (612, 792), 'Legal': (612, 1008)};
  final short = min(width, height), long = max(width, height);
  final name = known.entries.where((e) => (e.value.$1 - short).abs() < 3 && (e.value.$2 - long).abs() < 3).firstOrNull;
  final format = NumberFormat('0.#', _known(NumberFormat.localeExists)), digits = usesInches ? 1 : 0;
  String side(double points) =>
      format.format(double.parse((points / (usesInches ? 72 : 72 / 25.4)).toStringAsFixed(digits)));
  return '${name == null ? '' : '${name.key}, '}${side(width)} × ${side(height)} ${usesInches ? 'in' : 'mm'}';
}

/// Whether people write 1/31/2026 where the reader is. Everywhere else the day comes first.
bool get writesMonthFirst => _isAmerican || _locale.countryCode == 'PH';

/// Whether paper is Letter and measured in inches. English without a country is taken for American.
bool get usesInches => _isAmerican || _locale.countryCode == 'CA';
bool get _isAmerican => _locale.countryCode == 'US' || _locale.languageCode == 'en' && _locale.countryCode == null;

/// [day] in short, such as "Jan 31" or "31 janv.".
String dayText(DateTime day, {bool withYear = true}) {
  final tag = _known(DateFormat.localeExists);
  return (withYear ? DateFormat.yMMMd(tag) : DateFormat.MMMd(tag)).format(day);
}

String _known(bool Function(String? tag) exists) =>
    [_locale.toString(), _locale.languageCode].where(exists).firstOrNull ?? 'en_US';
