/// Finds personal details in plain text. Everything happens here, on the device.
library;

import 'package:material_ui/material_ui.dart' show IconData, Icons;

enum Detail {
  email('Email addresses', Icons.alternate_email_rounded),
  phone('Phone numbers', Icons.call_outlined),
  address('Street addresses', Icons.home_outlined),
  card('Card numbers', Icons.credit_card_rounded),
  bank('Bank accounts', Icons.account_balance_outlined),
  id('ID and account numbers', Icons.badge_outlined),
  date('Dates', Icons.event_outlined),
  link('Web addresses', Icons.link_rounded);

  const Detail(this.label, this.icon);
  final String label;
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

/// Every place [words] appear in [text], whatever their capitals and however the lines break.
List<(int, int)> findWords(String text, String words) {
  final parts = words.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty);
  if (parts.isEmpty) return const [];
  final pattern = RegExp(parts.map(RegExp.escape).join(r'\s+'), caseSensitive: false, unicode: true);
  return [for (final m in pattern.allMatches(text)) (m.start, m.end)];
}

const _month =
    '(?:jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|aug(?:ust)?|sept?(?:ember)?|oct(?:ober)?|'
    'nov(?:ember)?|dec(?:ember)?)';
const _street =
    '(?:street|st|avenue|ave|road|rd|boulevard|blvd|lane|ln|drive|dr|court|ct|place|pl|square|sq|terrace|ter|way|'
    'parkway|pkwy|highway|hwy|circle|cir|close|crescent|row)';

RegExp _r(String source) => RegExp(source, caseSensitive: false, unicode: true);

final _patterns = <(Detail, RegExp, bool Function(String)?)>[
  (Detail.email, _r(r"[\p{L}0-9._%+'-]+@[\p{L}0-9](?:[\p{L}0-9-]*[\p{L}0-9])?(?:\.[\p{L}0-9-]+)*\.\p{L}{2,}"), null),
  (Detail.link, _r(r'(?:https?://|www\.)[^\s<>"]*[^\s<>".,;:!?)\]}]'), null),
  (Detail.bank, _r(r'\b[a-z]{2}\d{2}(?: ?[a-z0-9]{4}){2,7}(?: ?[a-z0-9]{1,3})?\b'), _isIban),
  (Detail.card, _r(r'(?<![\d-])\d(?:[ -]?\d){12,18}(?![\d-])'), _isCard),
  // US Social Security numbers.
  (Detail.id, _r(r'(?<![\d-])(?!000|666|9)\d{3}([- ])(?!00)\d{2}\1(?!0000)\d{4}(?![\d-])'), null),
  // Numbers that say what they are: "Passport no. X1234567", "Account: 0012345".
  (
    Detail.id,
    _r(
      r"(?<=\b(?:passport|licen[cs]e|account|acct|member(?:ship)?|patient|policy|customer|employee|medical record|mrn|"
      r"national insurance|social security|ssn|nino|tax|tin|ein|vat|id)"
      r"(?: (?:number|num|no|id))?\.?[ :#]{1,3})(?=[a-z0-9-]*\d)[a-z0-9][a-z0-9-]{4,19}\b",
    ),
    null,
  ),
  (
    Detail.date,
    _r(
      r'\b\d{4}-(?:0[1-9]|1[0-2])-(?:0[1-9]|[12]\d|3[01])\b'
      r'|(?<![\d./-])(?:0?[1-9]|[12]\d|3[01])([/.-])(?:0?[1-9]|[12]\d|3[01])\1(?:(?:19|20)\d{2}|\d{2})\b'
      '|\\b$_month\\.? \\d{1,2}(?:st|nd|rd|th)?,? \\d{4}\\b'
      '|\\b\\d{1,2}(?:st|nd|rd|th)?(?: of)? $_month\\.?,? \\d{4}\\b',
    ),
    null,
  ),
  (
    Detail.address,
    _r(
      '\\b\\d{1,5}[a-z]? (?:[\\p{L}\'.-]+ ){1,4}$_street\\b\\.?'
      r'(?:,? (?:apt|apartment|suite|ste|unit|floor|fl|#)\.? ?[\w-]+)?'
      r"(?:,? [\p{L}'. -]{2,30},? [a-z]{2} \d{5}(?:-\d{4})?\b)?",
    ),
    null,
  ),
  (Detail.phone, _r(r'(?<![\w+.,/-])(?:\+|00)?\(?\d[\d ().-]{6,18}\d(?![\w/-])(?!\.\d)'), _isPhone),
];

bool _isCard(String s) {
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
  // "1 2 3 4 5 6 7" and "12.50 13.75" are lists and prices.
  if (s.contains('  ') || groups.last.length < 3 || groups.any((g) => g.length == 1 && g != '1')) return false;
  return groups.length > 1 && groups.length < 6 && digits >= 7 || digits == 10 || digits == 11 && s.startsWith('0');
}
