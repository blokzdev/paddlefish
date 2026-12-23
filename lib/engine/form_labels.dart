/// Finds what is printed next to a form field, for the many forms whose authors left it at `Text1`.
library;

import 'dart:ffi';
import 'dart:math';

import 'package:collection/collection.dart';
import 'package:pdfrx_engine/pdfrx_engine.dart' show PdfRect;

import 'native.dart';

/// The words on one page. Everything here is in the page's own coordinates.
class PrintedLabels {
  PrintedLabels(this._page);
  final FPDF_PAGE _page;

  late final List<(String, PdfRect)> _letters = _read();
  late final bool _isUpright = pdf.FPDFPage_GetRotation(_page) == 0;

  /// Room for one line, how far off a label can start, and the gap that sets one label apart from the next.
  static const _line = 15.0, _reach = 90.0, _gap = 9.0;

  /// The label of the field at [box], or null if there is none to be found. Ticks have theirs on the right.
  String? near(PdfRect box, {required bool isTick}) {
    if (!_isUpright) return null;
    // Beside a tall box, the label is level with its first line.
    final level = max(box.center.y, box.top - _line * 0.7);
    final right = _runs(level).firstWhereOrNull((r) => r.left >= box.right - 2 && r.left < box.right + _reach / 3);
    final left = _runs(level).lastWhereOrNull((r) => r.right <= box.left + 2 && r.right > box.left - _reach);
    if (isTick) return (right ?? left)?.words;
    // Above or below it has to start with the box, or it is just the text that happens to be there.
    bool starts(_Run r) => r.left > box.left - 8 && r.left < box.right;
    return left?.words ??
        _runs(box.top + _line / 2).firstWhereOrNull(starts)?.words ??
        _runs(box.bottom - _line / 2).firstWhereOrNull(starts)?.words;
  }

  /// What is printed at height [y], from left to right, cut where there is a gap.
  List<_Run> _runs(double y) {
    final line = [
      for (final letter in _letters)
        if (letter.$2.bottom < y + 2 && letter.$2.top > y - 2) letter,
    ]..sort((a, b) => a.$2.left.compareTo(b.$2.left));
    return [
      for (final run in line.splitBetween((a, b) => b.$2.left - a.$2.right > _gap))
        if (_Run.of(run) case final r when r.words.contains(RegExp(r'\p{L}{2}', unicode: true))) r,
    ];
  }

  List<(String, PdfRect)> _read() => using((a) {
    final text = pdf.FPDFText_LoadPage(_page);
    if (text == nullptr) return const [];
    final l = a<Double>(), r = a<Double>(), b = a<Double>(), t = a<Double>();
    try {
      return [
        for (var i = 0; i < pdf.FPDFText_CountChars(text); i++)
          if (pdf.FPDFText_GetUnicode(text, i) case final code when code > 0x20 && code != 0x5F && code != 0xFFFE)
            if (pdf.FPDFText_GetCharBox(text, i, l, r, b, t) != 0)
              (String.fromCharCode(code), PdfRect(l.value, t.value, r.value, b.value)),
      ];
    } finally {
      pdf.FPDFText_ClosePage(text);
    }
  });

  /// What a person needs of a label written for screen readers, which can go on for paragraphs: the end, where it gets to
  /// the point.
  static String brief(String label) {
    var rest = label.replaceAll(RegExp(r'\s+'), ' ').trim();
    while (rest.length > 60) {
      final next = RegExp(r'[.?!] (?=.{8})').firstMatch(rest);
      if (next == null) break;
      rest = rest.substring(next.end);
    }
    return rest;
  }
}

/// Words that are printed together.
class _Run {
  const _Run(this.words, this.left, this.right);

  factory _Run.of(List<(String, PdfRect)> letters) {
    final words = StringBuffer(), tall = letters.map((l) => l.$2.top - l.$2.bottom).max;
    for (final (i, (letter, box)) in letters.indexed) {
      if (i > 0 && box.left - letters[i - 1].$2.right > tall * 0.22) words.write(' ');
      words.write(letter);
    }
    final tidy = words.toString().replaceAll(RegExp(r'^[ :.,;*]+|[ :.,;*(]+$'), '');
    return _Run(
      tidy.length <= 60 ? tidy : '${tidy.substring(0, 60).trimRight()}…',
      letters.first.$2.left,
      letters.last.$2.right,
    );
  }

  final String words;
  final double left, right;
}
