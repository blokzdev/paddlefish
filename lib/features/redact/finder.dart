/// Finds personal details in plain text. Everything happens here, on the device.
library;

import 'dart:math';

import 'package:material_ui/material_ui.dart' show IconData, Icons;

import '../../core/letters.dart';
import '../../core/months.dart';
import '../../l10n/l10n.dart';
import 'local_patterns.dart';

enum Detail {
  email(Icons.alternate_email_rounded),
  phone(Icons.call_outlined),
  address(Icons.home_outlined),
  card(Icons.credit_card_rounded),
  bank(Icons.account_balance_outlined),
  id(Icons.badge_outlined),
  birth(Icons.cake_outlined),
  date(Icons.event_outlined),
  link(Icons.link_rounded);

  const Detail(this.icon);
  String get label => switch (this) {
    email => l10n.emailAddresses,
    phone => l10n.phoneNumbers,
    address => l10n.streetAddresses,
    card => l10n.cardNumbers,
    bank => l10n.bankAccounts,
    id => l10n.idNumbers,
    birth => l10n.datesOfBirth,
    date => l10n.dates,
    link => l10n.webAddresses,
  };
  final IconData icon;

  /// Dates and links are everywhere and mostly harmless, so they are offered but not ticked.
  bool get usuallyPrivate => this != date && this != link;
}

class Finding {
  const Finding(this.kind, this.start, this.end);
  final Detail kind;
  final int start, end;
}

/// Personal details in [text], in reading order and never overlapping.
List<Finding> findDetails(String text) {
  // Details can run over the end of a line. Swapping one character for another keeps every position the same.
  final flat = text.replaceAll(RegExp(r'[\r\n\t\u00A0]'), ' ').replaceAll(RegExp('[\u2010-\u2015]'), '-');
  final found = <Finding>[];
  // The surest patterns come first and claim their characters, so a card number is never also a phone number.
  for (final (kind, pattern, check) in _patterns) {
    for (final m in pattern.allMatches(flat)) {
      if (found.any((f) => m.start < f.end && f.start < m.end) || !(check?.call(m[0]!) ?? true)) continue;
      found.add(Finding(kind, m.start, m.end));
    }
  }
  return found..sort((a, b) => a.start - b.start);
}

/// What is meant by the letters from [start] to [end]: all of the number or date they are part of, or just them.
(int, int) wholeDetail(String text, int start, int end) {
  const inPieces = {Detail.phone, Detail.card, Detail.bank, Detail.id, Detail.birth, Detail.date};
  for (final f in findDetails(text)) {
    if (inPieces.contains(f.kind) && f.start < end && start < f.end) return (min(start, f.start), max(end, f.end));
  }
  return (start, end);
}

/// Personal details in each of [texts]. A number that its label gives away in one place is found in the others too.
List<List<Finding>> findEverywhere(List<String> texts) {
  final found = [for (final t in texts) findDetails(t)];
  final known = {
    for (final (i, list) in found.indexed)
      for (final f in list)
        if (f.kind == Detail.id || f.kind == Detail.birth) _loosely(texts[i].substring(f.start, f.end)): f.kind,
  };
  if (known.isEmpty) return found;
  final kinds = known.values.toList();
  final pattern = _r('(?<!\\w)(?:${known.keys.map((k) => '($k)').join('|')})(?!\\w)');
  for (final (i, text) in texts.indexed) {
    final list = found[i];
    for (final m in pattern.allMatches(text)) {
      final kind = kinds[List.generate(m.groupCount, (g) => g).firstWhere((g) => m[g + 1] != null)];
      final same = list.where((f) => m.start < f.end && f.start < m.end).toList();
      // Where nothing said so, a date of birth was a mere date and a policy number may have passed for a phone number.
      bool isGuess(Finding f) =>
          (f.kind == Detail.date || f.kind == Detail.phone) && m.start <= f.start && f.end <= m.end;
      if (!same.every(isGuess)) continue;
      list
        ..removeWhere(same.contains)
        ..add(Finding(kind, m.start, m.end));
    }
    list.sort((a, b) => a.start - b.start);
  }
  return found;
}

/// A pattern for [words] that doesn't mind how the lines break.
String _loosely(String words) => words
    .trim()
    .split(RegExp(r'\s+'))
    .where((p) => p.isNotEmpty)
    .map((p) => p.split('').map(anyFormOf).join())
    .join(r'\s+');

/// Every place [words] appear in [text], whatever their capitals and accents and however the lines break.
List<(int, int)> findWords(String text, String words) {
  final pattern = _loosely(words);
  return [
    if (pattern.isNotEmpty)
      for (final m in _r(pattern).allMatches(text)) (m.start, m.end),
  ];
}

const _street =
    '(?:street|st|avenue|ave|road|rd|boulevard|blvd|lane|ln|drive|dr|court|ct|place|pl|square|sq|terrace|ter|way|'
    'parkway|pkwy|highway|hwy|circle|cir|close|crescent|row)';

final _month = months.join('|');
final _date =
    r'(?:\b\d{4}-(?:0[1-9]|1[0-2])-(?:0[1-9]|[12]\d|3[01])\b'
    r'|(?<![\d./-])(?:0?[1-9]|[12]\d|3[01])([/.-])(?:0?[1-9]|[12]\d|3[01])\1(?:(?:19|20)\d{2}|\d{2})\b(?!\1\d)'
    '|\\b(?:$_month)\\.? \\d{1,2}(?:st|nd|rd|th)?,? \\d{4}\\b'
    '|\\b\\d{1,2}(?:st|nd|rd|th|er|[.º°])?(?: (?:of|de|di))? (?:$_month)\\.?,?(?: del?)? \\d{4}\\b)';

RegExp _r(String source) => RegExp(source, caseSensitive: false, unicode: true);

final _patterns = <(Detail, RegExp, bool Function(String)?)>[
  (Detail.email, _r(r"[\p{L}0-9._%+'-]+@[\p{L}0-9](?:[\p{L}0-9-]*[\p{L}0-9])?(?:\.[\p{L}0-9-]+)*\.\p{L}{2,}"), null),
  (Detail.link, _r(r'(?:https?://|www\.)[^\s<>"]*[^\s<>".,;:!?)\]}]'), null),
  (Detail.bank, _r(r'\b[a-z]{2}\d{2}(?: ?[a-z0-9]{4}){2,7}(?: ?[a-z0-9]{1,3})?\b'), _isIban),
  (Detail.card, _r(r'(?<![\d-])\d(?:[ -]?\d){12,18}(?![\d-])'), _isCard),
  (Detail.card, _r(r'(?<=\bcard\b[^.\d]{0,20}\bending (?:in |with )?)\d{4}\b'), null),
  // US Social Security numbers.
  (Detail.id, _r(r'(?<![\d-])(?!000|666|9)\d{3}([- ])(?!00)\d{2}\1(?!0000)\d{4}(?![\d-])'), null),
  for (final (pattern, check) in idNumbers) (Detail.id, _r(pattern), check),
  // Numbers that say what they are: "Passport no. X1234567", "Account: 0012 3456", "Kundennummer 4711 0815".
  (
    Detail.id,
    _r(
      '(?<=(?<![\\p{L}\\d])(?:$labels)(?:[ -]?(?:$numberWords))?\\.?[ :#]{1,3})'
      '(?!(?:$numberWords|of|in|on|for|from|and|or|to|is)\\b)'
      r'(?=(?:[a-z]{1,4}[ -]?)?\d)[a-z0-9-]+(?: [a-z0-9-]*\d[a-z0-9-]*(?![.,/]\d)){0,5}\b(?![.,/]\d)',
    ),
    (s) => s.length > 4 && s.length < 30,
  ),
  (
    Detail.birth,
    _r('(?<=(?<![\\p{L}\\d])(?:$birthWords)\\.?(?: (?:on|el|em|le|il|am|op|dnia|tanggal))?[ :,-]{1,3})$_date'),
    null,
  ),
  (Detail.date, _r(_date), null),
  (
    Detail.address,
    _r(
      '\\b\\d{1,5}[a-z]? (?:[\\p{L}\'.-]+ ){1,4}$_street\\b\\.?'
      r'(?:,? (?:apt|apartment|suite|ste|unit|floor|fl|#)\.? ?[\w-]+)?'
      r"(?:,? [\p{L}'. -]{2,30},? [a-z]{2} (?:\d{5}(?:-\d{4})?|[a-z]\d[a-z] ?\d[a-z]\d)\b)?",
    ),
    _isAddress,
  ),
  for (final pattern in streets) (Detail.address, _r(pattern), hasCapital),
  (Detail.phone, _r(r'(?<![\w+.,/-])(?:\+|00|0\d{1,4} ?/ ?)?\(?\d[\d ().-]{5,18}\d(?![\w/-])(?!\.\d)'), _isPhone),
];

/// Streets have names: "3 Harbor Street", not "3 minutes down the road". Without a capital, "3 mill road" may be one, and
/// "1 more place" is none.
final _surely = RegExp(r'\b(?:street|st|avenue|ave|road|rd|boulevard|blvd|lane|ln|drive|dr)\b', caseSensitive: false);
bool _isAddress(String s) {
  final name = s.split(' ').skip(1).toList();
  final last = name.lastIndexWhere((w) => RegExp('^$_street\\b', caseSensitive: false).hasMatch(w));
  final words = name.take(last < 1 ? 1 : last).toList(), small = RegExp(r'^\p{Ll}', unicode: true);
  return !words.any(small.hasMatch) || words.length == 1 && !words.single.endsWith('s') && _surely.hasMatch(s);
}

bool _isCard(String s) {
  // Four groups of four are a card, even if someone mistyped it.
  if (RegExp(r'^\d{4}([ -])\d{4}\1\d{4}\1\d{4}$').hasMatch(s)) return true;
  final digits = s.replaceAll(RegExp(r'\D'), '');
  var sum = 0;
  for (var i = 0; i < digits.length; i++) {
    final d = digits.codeUnitAt(digits.length - 1 - i) - 0x30;
    sum += i.isEven ? d : (d > 4 ? d * 2 - 9 : d * 2);
  }
  return sum % 10 == 0 && digits.length >= 13 && digits.split('').toSet().length > 1;
}

bool _isIban(String s) {
  final iban = s.replaceAll(' ', '').toUpperCase();
  if (iban.length < 15 || iban.length > 34) return false;
  var rest = 0;
  for (final c in '${iban.substring(4)}${iban.substring(0, 4)}'.split('')) {
    rest = int.parse('$rest${int.parse(c, radix: 36)}') % 97;
  }
  return rest == 1;
}

/// Written the way people write phone numbers: grouped, or with a country code, and of a plausible length.
bool _isPhone(String s) {
  final digits = s.replaceAll(RegExp(r'\D'), '').length;
  if (digits < 7 || digits > 15 || '('.allMatches(s).length != ')'.allMatches(s).length) return false;
  if (s.startsWith('+') || s.startsWith('00')) return digits >= 8;
  final groups = s.split(RegExp(r'[^\d]+')).where((g) => g.isNotEmpty).toList();
  // In pairs, as in France, Spain, Germany and Poland: "06 12 34 56 78", "612 34 56 78".
  if (!s.contains('  ') && digits < 13 && RegExp(r'^\(?0[\d ()./-]+$|^[1-9]\d{1,2} \d{2,3} \d{2} \d{2}$').hasMatch(s)) {
    if (digits > 8 && groups.length < 7 && groups.skip(1).every((g) => g.length > 1)) return true;
  }
  // "1 2 3 4 5 6 7" and "12.50 13.75" are lists and prices.
  if (s.contains('  ') || groups.last.length < 3 || groups.any((g) => g.length == 1 && g != '1')) return false;
  return groups.length > 1 && groups.length < 6 && digits >= 7 || digits == 10 || digits == 11 && s.startsWith('0');
}
