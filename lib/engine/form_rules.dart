/// What a form's author asks of a field, beyond its type.
///
/// Forms carry this in small scripts. We recognize the ones Acrobat writes itself, and never run any.
library;

import '../core/months.dart';
import '../l10n/l10n.dart';

/// What belongs in a text field.
enum FieldHint { any, date, number, phone, email }

class FieldRules {
  const FieldRules({this.hint = FieldHint.any, this.datePattern = '', this.isSignature = false, this.total});

  /// From a field's [keystroke], [format] and [calculate] scripts, and the [label] people read.
  factory FieldRules.of(String label, {String keystroke = '', String format = '', String calculate = ''}) {
    final scripts = '$format $keystroke', total = FieldTotal.of(calculate, decimals: _decimals(scripts));
    final pattern = _date.firstMatch(scripts)?.group(1) ?? _patternIn(label);
    final hint = switch (scripts) {
      _ when total != null => FieldHint.number,
      _ when pattern.isNotEmpty || scripts.contains('AFDate') => FieldHint.date,
      _ when scripts.contains(RegExp('AFNumber|AFPercent')) => FieldHint.number,
      _ when scripts.contains(RegExp(r'AFSpecial_\w+\(\s*2')) => FieldHint.phone,
      _ when label.contains(_email) => FieldHint.email,
      _ when label.contains(_phone) => FieldHint.phone,
      _ when label.contains(_day) => FieldHint.date,
      _ => FieldHint.any,
    };
    return FieldRules(
      hint: hint,
      datePattern: pattern.toLowerCase(),
      isSignature: label.contains(_signature) && !label.contains(_notSignature),
      total: total,
    );
  }

  final FieldHint hint;

  /// How the form wants a date written, such as `mm/dd/yyyy`. Empty if it doesn't say.
  final String datePattern;

  /// Whether a signature belongs in it. Many forms use a plain text field for that.
  final bool isSignature;

  /// Set when the field adds up others.
  final FieldTotal? total;

  static final _date = RegExp(r'''AFDate_\w+Ex\(\s*["']([^"']+)["']''');
  static final _email = RegExp(r'\be-?(mail|posta?)\b|\bcorreo\b|\bcourriel\b|\bsurel\b', caseSensitive: false);
  static final _phone = RegExp(
    r'\b(tele)?phone\b|\bmobiel\b|\bmobile\b|\bfaks?\b|\bfax\b|\btel\b|\bt[eé]l[eéè](f|ph)|\bcellulare\b|\bcelular\b|\btelepon\b|'
    r'\bmobil|\bhandy\b|\bkom[oó]rk',
    caseSensitive: false,
  );
  static final _day = RegExp(
    r'^date\b|\bdate$|\bdate of\b|^fecha\b|^data\b|^datum\b|datum$|^tanggal\b|^tarih|\btarihi?$',
    caseSensitive: false,
  );
  // "Firma" alone is a company in German, and a signature in Spanish and Italian.
  static final _signature = RegExp(
    r'\bsignature\b|\bsign here\b|\bfirma del?\b|\bunterschrift\b|\bassinatura\b|\bhandtekening\b|\bunderskrift\b|\bpodpis\b|\btanda ?tangan\b|\bimza',
    caseSensitive: false,
  );
  static final _notSignature = RegExp(
    r'\b(date|name|title|printed?|fecha|nombre|datum|data|nome|nom|naam|navn|nama|tanggal|tarihi?|nazwisko|ad[ıi]?)\b',
    caseSensitive: false,
  );
  static final _written = RegExp(
    r'\b(?:(mm|dd|tt|jj)([/.\-])(mm|dd|tt|jj)\2(yyyy|aaaa|jjjj|yy|aa)|(yyyy)([/.\-])(mm)\6(dd))\b',
    caseSensitive: false,
  );

  /// How a label says a date should be written, whether as `mm/dd/yyyy`, `dd/mm/aaaa` or `TT.MM.JJJJ`.
  static String _patternIn(String label) => (_written.firstMatch(label)?.group(0) ?? '')
      .toLowerCase()
      .replaceAll(RegExp('aaaa|jjjj'), 'yyyy')
      .replaceAll('aa', 'yy')
      .replaceAll(RegExp('tt|jj'), 'dd');

  static int? _decimals(String scripts) =>
      int.tryParse(RegExp(r'AF(?:Number|Percent)_\w+\(\s*(\d)').firstMatch(scripts)?.group(1) ?? '');

  /// [day] the way the form asks for it, or null if it doesn't say.
  String? write(DateTime day) {
    if (datePattern.isEmpty) return null;
    String two(int n) => '$n'.padLeft(2, '0');
    final name = _months[day.month - 1], short = '${name[0].toUpperCase()}${name.substring(1)}';
    return datePattern.replaceAllMapped(
      RegExp('yyyy|yy|mmm|mm|m|dd|d'),
      (m) => switch (m[0]) {
        'yyyy' => '${day.year}'.padLeft(4, '0'),
        'yy' => two(day.year % 100),
        'mmm' => short,
        'mm' => two(day.month),
        'm' => '${day.month}',
        'dd' => two(day.day),
        _ => '${day.day}',
      },
    );
  }

  /// How a date is to be typed. Nobody knows what `mmm` stands for, so that is shown with a date.
  String get dateHint => datePattern.contains('mmm') ? l10n.forExample(write(DateTime(2026, 1, 31))!) : datePattern;

  /// What seems wrong with an answer, in a few words. Null if nothing does. [counts] says that something adds it up.
  String? doubt(String written, {bool counts = false}) {
    if (written.trim().isEmpty) return null;
    if (hint == FieldHint.date && datePattern.isNotEmpty && read(written) == null) {
      return datePattern.contains('mmm') ? l10n.notAValidDate : l10n.useFormat(datePattern);
    }
    if ((counts || hint == FieldHint.number) &&
        !RegExp(r'^[^\p{L}]*\d[^\p{L}]*\p{L}{0,3}$', unicode: true).hasMatch(written)) {
      return l10n.enterANumber;
    }
    return null;
  }

  /// The day someone wrote, if it can be told.
  DateTime? read(String written) {
    final parts = RegExp(r'\d+|\p{L}{3,}', unicode: true).allMatches(written).map((m) => m[0]!).toList();
    if (parts.length != 3) return null;
    // Where the form leaves it open, a name is the month, four digits are the year, and the rest is as at home.
    final names = parts.indexWhere((p) => p.startsWith(RegExp(r'\p{L}', unicode: true)));
    final order = switch (datePattern) {
      '' when parts.first.length == 4 => 'ymd',
      '' when names == 0 || names < 0 && writesMonthFirst => 'mdy',
      '' => 'dmy',
      final p => RegExp('y+|m+|d+').allMatches(p).map((m) => m[0]![0]).join(),
    };
    if (order.length != 3) return null;
    final by = Map.fromIterables(order.split(''), parts), month = by['m'] ?? '';
    final m = int.tryParse(month) ?? _names.indexWhere((n) => n.hasMatch(month)) + 1;
    final d = int.tryParse(by['d'] ?? ''), y = int.tryParse(by['y'] ?? '');
    if (d == null || y == null || m < 1 || m > 12 || d < 1 || d > 31) return null;
    final year = y < 100 ? y + (y > DateTime.now().year % 100 + 20 ? 1900 : 2000) : y;
    final day = DateTime(year, m, d);
    return year < 1900 || year > 2100 || day.day != d ? null : day;
  }

  static final _names = [for (final m in months) RegExp('^(?:$m)\$', caseSensitive: false, unicode: true)];
  static const _months = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'];
}

/// A field that works itself out from others, such as the total of an expense claim.
class FieldTotal {
  const FieldTotal(this.way, this.names, {this.decimals});

  static FieldTotal? of(String script, {int? decimals}) {
    final call = RegExp(r'AFSimple_Calculate\(\s*"(SUM|PRD|AVG|MIN|MAX)"\s*,([^;]*)\)').firstMatch(script);
    if (call == null) return null;
    final names = RegExp('"([^"]*)"').allMatches(call[2]!).expand((m) => m[1]!.split(',')).map((n) => n.trim());
    final wanted = {
      for (final n in names)
        if (n.isNotEmpty) n,
    };
    return wanted.isEmpty ? null : FieldTotal(call[1]!, wanted, decimals: decimals);
  }

  final String way;

  /// Fields, or groups of them: `Row` also means `Row.1` and `Row.2`.
  final Set<String> names;
  final int? decimals;

  bool uses(String field) => names.any((n) => field == n || field.startsWith('$n.'));

  /// The answer for [values], as typed. Empty while there is nothing to add up.
  String from(Iterable<String> values) {
    if (values.every((v) => v.trim().isEmpty)) return '';
    final numbers = [for (final v in values) numberIn(v) ?? 0.0];
    final answer = switch (way) {
      'PRD' => numbers.fold(1.0, (a, b) => a * b),
      'AVG' => numbers.fold(0.0, (a, b) => a + b) / numbers.length,
      'MIN' => numbers.reduce((a, b) => a < b ? a : b),
      'MAX' => numbers.reduce((a, b) => a > b ? a : b),
      _ => numbers.fold(0.0, (a, b) => a + b),
    };
    if (decimals case final d?) return answer.toStringAsFixed(d);
    // Adding 0.1 and 0.2 should not show how computers count.
    final text = answer.toStringAsFixed(6);
    return text.replaceFirst(RegExp(r'\.?0+$'), '');
  }
}

/// The number someone wrote as `$1,234.50`, `1.234,50 €` or `(20)`. Null if it isn't one.
double? numberIn(String text) {
  var t = text.replaceAll(RegExp(r"[^\d.,()\-]"), '');
  if (!t.contains(RegExp(r'\d'))) return null;
  final minus = t.contains('-') || t.startsWith('(');
  t = t.replaceAll(RegExp(r'[()\-]'), '');
  // The last separator is the decimal one, unless it comes more than once or has three digits after it, like 1,234.
  final last = t.lastIndexOf(RegExp('[.,]'));
  if (last >= 0) {
    final mark = t[last], after = t.length - last - 1;
    final groups = mark.allMatches(t).length > 1 || (mark == ',' && after == 3);
    t = groups
        ? t.replaceAll(RegExp('[.,]'), '')
        : '${t.substring(0, last).replaceAll(RegExp('[.,]'), '')}.${t.substring(last + 1)}';
  }
  final n = double.tryParse(t);
  return n == null ? null : (minus ? -n : n);
}
