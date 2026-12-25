import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:pdfrx/pdfrx.dart' hide PdfPoint, PdfRect;

import '../../core/letters.dart';
import '../../engine/engine.dart' show PdfRect;
import 'page_moves.dart';

/// Finds words in the document.
class SearchModel extends ChangeNotifier {
  SearchModel(PdfViewerController pdf, this._moves) {
    _finder = PdfTextSearcher(pdf, onNavigateToMatch: (_, match) async => _show(match))..addListener(notifyListeners);
    focus.addListener(notifyListeners);
  }

  final PageMoves _moves;
  late final PdfTextSearcher _finder;
  final words = TextEditingController();

  /// The search field's hold on the keyboard.
  final focus = FocusNode();

  bool _isOpen = false;
  bool get isOpen => _isOpen;

  /// Whether every match is listed beside the pages, on wide screens.
  bool listed = false;

  List<PdfPageTextRange> get matches => _finder.matches;

  /// Which of [matches] the reader is at.
  int? get current => _finder.currentIndex;
  bool get isDone => _finder.isSearchComplete;
  bool get isBusy => _finder.isSearching;
  bool get hasWords => words.text.trim().isNotEmpty;

  /// Where the reader was when they began. Every new letter looks on from there, not from the last thing found.
  int _from = 1;
  bool _hasLeft = false;

  /// Opens the search, or takes the reader back to its field. The last words are still there to use or type over.
  void open([String? text]) {
    if (!_isOpen) {
      _isOpen = true;
      _from = _moves.page;
      _hasLeft = false;
    }
    if (text != null) words.text = text;
    words.selection = TextSelection(baseOffset: 0, extentOffset: words.text.length);
    if (hasWords) look();
    focus.requestFocus();
    notifyListeners();
  }

  void close() {
    _isOpen = listed = false;
    _finder.resetTextSearch();
    notifyListeners();
  }

  void look() {
    final pattern = patternFor(words.text);
    pattern == null ? _finder.resetTextSearch() : _finder.startTextSearch(pattern, startPageNumber: _from);
    notifyListeners();
  }

  /// Pastes into the search field. A paragraph copied from a page has a line break at every line, which the field itself
  /// would simply drop, gluing words together.
  Future<void> paste() async {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text?.replaceAll(RegExp(r'\s+'), ' ').trim() ?? '';
    if (text.isEmpty || !_isOpen) return;
    final at = words.selection.isValid ? words.selection : TextSelection.collapsed(offset: words.text.length);
    words.value = words.value.copyWith(
      text: words.text.replaceRange(at.start, at.end, text),
      selection: TextSelection.collapsed(offset: at.start + text.length),
      composing: TextRange.empty,
    );
    look();
  }

  /// Looks again after the document has changed. The searcher would take the same words for the same search.
  void lookAgain() {
    if (!_isOpen) return;
    _finder.resetTextSearch();
    look();
  }

  /// On to the next match, or back with -1. After the last comes the first.
  void step(int by) {
    if (matches.isEmpty) return;
    pick(current == null ? 0 : (current! + by) % matches.length);
  }

  void pick(int index) => _finder.goToMatchOfIndex(index);

  Future<void> _show(PdfPageTextRange match) async {
    void show() => _moves.show(match.pageNumber, firstLineOf(match));
    // One way back for the whole search, to where it began.
    _hasLeft ? show() : _hasLeft = _moves.jump(show);
  }

  /// What to look for when someone types [text]. Any run of spaces matches any other, a word may be split over two
  /// lines, and capitals, accents and the kind of quote or dash
  /// don't matter.
  static RegExp? patternFor(String text) {
    final words = text.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
    if (words.isEmpty) return null;
    final letter = RegExp(r'[\p{L}\p{M}]', unicode: true);
    String one(String c) => switch (c) {
      "'" || '‘' || '’' => "['‘’]",
      '"' || '“' || '”' => '["“”]',
      '-' || '‐' || '‑' || '–' || '—' => '[-‐‑–—\u00ad]',
      _ => anyFormOf(c),
    };
    String word(String w) {
      final out = StringBuffer();
      final letters = w.characters.toList();
      for (final (i, c) in letters.indexed) {
        if (i > 0 && letter.hasMatch(c) && letter.hasMatch(letters[i - 1])) {
          out.write('(?:[\u00ad\u0002]\\s*|[-‐]\\s*[\\r\\n]+\\s*)?');
        }
        out.write(one(c));
      }
      return '$out';
    }

    return RegExp(words.map(word).join(r'\s+'), caseSensitive: false, unicode: true);
  }

  /// Where the match that the reader is at begins.
  InHand? get place => switch (current) {
    final i? when _isOpen && i < matches.length => InHand(matches[i].pageNumber, firstLineOf(matches[i])),
    _ => null,
  };

  static PdfRect firstLineOf(PdfPageTextRange words) => _linesOf(words).firstOrNull ?? words.bounds;

  /// The area of [match] on each line it is on.
  static List<PdfRect> _linesOf(PdfPageTextRange match) {
    final lines = <PdfRect>[];
    for (final PdfTextFragmentBoundingRect(bounds: piece) in match.enumerateFragmentBoundingRects()) {
      final last = lines.lastOrNull;
      final same = last != null && min(last.top, piece.top) - max(last.bottom, piece.bottom) > piece.height / 2;
      same ? lines.last = last.merge(piece) : lines.add(piece);
    }
    return lines;
  }

  /// Marks the matches on a page: all of them lightly, and the one the reader is at so it can't be missed.
  void paint(Canvas canvas, Rect sheet, PdfPage page, {required Color accent}) {
    final range = _finder.getMatchesRangeForPage(page.pageNumber);
    if (range == null) return;
    final light = Paint()..color = const Color(0x73F2C230);
    for (var i = range.start; i < range.end; i++) {
      for (final line in _linesOf(matches[i])) {
        final box = line.toRect(page: page, scaledPageSize: sheet.size).shift(sheet.topLeft);
        if (i != current) {
          canvas.drawRect(box, light);
          continue;
        }
        final edge = max(1.5, box.height * 0.1);
        final around = RRect.fromRectAndRadius(box.inflate(edge * 1.5), Radius.circular(edge * 2));
        canvas
          ..drawRRect(around, Paint()..color = accent.withValues(alpha: 0.35))
          ..drawRRect(
            around,
            Paint()
              ..color = accent
              ..style = PaintingStyle.stroke
              ..strokeWidth = edge,
          );
      }
    }
  }

  @override
  void dispose() {
    _finder.dispose();
    words.dispose();
    focus.dispose();
    super.dispose();
  }
}
