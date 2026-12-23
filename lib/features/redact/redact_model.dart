import 'dart:async';
import 'dart:math';

import 'package:collection/collection.dart';
import 'package:flutter/widgets.dart' show ChangeNotifier, Offset, Rect, ValueNotifier;
import 'package:pdfrx/pdfrx.dart' hide PdfPoint, PdfRect;

import '../../engine/engine.dart';
import '../document/session.dart';
import '../markup/markup_model.dart';
import '../markup/text_lines.dart';
import '../viewer/page_spot.dart';
import 'finder.dart';

/// Something waiting to be redacted.
class RedactSpot {
  const RedactSpot(this.page, this.boxes, [this.words = '']);
  final int page;
  final List<PdfRect> boxes;

  /// What it covers, when that is text.
  final String words;
}

enum RedactTool { text, area }

/// What Find turned up.
class Findings {
  Findings(this.byKind, this.unread);
  final Map<Detail, List<RedactSpot>> byKind;

  /// How many pages have nothing to search, such as scans.
  final int unread;
}

/// Boxes marked for redaction. Nothing leaves the document until they are applied.
class RedactModel extends ChangeNotifier {
  RedactModel(this.session, this._markup, this.pdf) : _arrangement = session.arrangement {
    session.addListener(_sessionChanged);
  }

  final DocumentSession session;
  final MarkupModel _markup;
  final PdfViewerController pdf;
  final draft = ValueNotifier<RedactSpot?>(null);
  int _arrangement;
  bool _disposed = false;

  final _spots = <RedactSpot>[];
  List<RedactSpot> get spots => _spots;

  RedactTool _tool = RedactTool.text;
  RedactTool get tool => _tool;
  set tool(RedactTool value) {
    _tool = value;
    notifyListeners();
  }

  void add(Iterable<RedactSpot> spots) {
    for (final s in spots) {
      if (s.boxes.isNotEmpty && !_spots.any((known) => _covers(known, s))) _spots.add(s);
    }
    _spots.sort((a, b) => a.page != b.page ? a.page - b.page : b.boxes.first.top.compareTo(a.boxes.first.top));
    notifyListeners();
  }

  static bool _covers(RedactSpot a, RedactSpot b) =>
      a.page == b.page &&
      b.boxes.every(
        (r) => a.boxes.any(
          (k) =>
              k.left <= r.left + 0.5 && k.right >= r.right - 0.5 && k.bottom <= r.bottom + 0.5 && k.top >= r.top - 0.5,
        ),
      );

  void remove(RedactSpot spot) {
    _spots.remove(spot);
    notifyListeners();
  }

  void clear() {
    _spots.clear();
    draft.value = null;
    notifyListeners();
  }

  RedactSpot? spotAt(Offset at) {
    final spot = PageSpot.under(pdf, at);
    if (spot == null) return null;
    return _spots.lastWhereOrNull(
      (s) => s.page == spot.number && s.boxes.any((b) => spot.box(b).inflate(4).contains(at)),
    );
  }

  // Marking -----------------------------------------------------------------------------------------------------------

  Future<void> loadText(int page) => _markup.loadText(page);

  /// Shows what would be marked between two points.
  void drag(PageSpot spot, Offset from, Offset to) {
    if (_tool == RedactTool.area) {
      final box = Rect.fromPoints(spot.clamp(from), spot.clamp(to));
      draft.value = RedactSpot(spot.number, [spot.boxToPage(box)]);
      return;
    }
    final text = _markup.textOf(spot.number);
    final run = text == null ? null : wordsBetween(text, spot.toPage(from), spot.toPage(to));
    draft.value = run == null ? null : _textSpot(text!, run.$1, run.$2);
  }

  /// Marks what lies between two points. Waits for the page's text, which a quick first swipe can outrun.
  Future<void> drop(PageSpot at, Offset from, Offset to) async {
    if (_tool == RedactTool.text) await _markup.loadText(at.number);
    if (_disposed) return;
    drag(at, from, to);
    final spot = draft.value;
    draft.value = null;
    if (spot != null) add([spot]);
  }

  void addSelection(List<PdfPageTextRange> ranges) =>
      add([for (final r in ranges) _textSpot(r.pageText, r.start, r.end)]);

  static RedactSpot _textSpot(PdfPageText text, int start, int end) => RedactSpot(
    text.pageNumber,
    // Boxes hug the letters. A little height above and below hides tails and accents too.
    [
      for (final r in lineBoxes(text, start, end))
        PdfRect(r.left, r.top + r.height * 0.16, r.right, r.bottom - r.height * 0.16),
    ],
    text.fullText.substring(max(0, start), min(end, text.fullText.length)).replaceAll(RegExp(r'\s+'), ' ').trim(),
  );

  // Finding -----------------------------------------------------------------------------------------------------------

  /// Everywhere text can be on a page: the page itself, form answers and marks.
  Stream<(int page, String text, RedactSpot Function(int start, int end) spot)> _reading() async* {
    for (var n = 1; n <= session.pageCount; n++) {
      if (_disposed) return;
      final text = await _markup.loadText(n);
      yield (n, text.fullText, (start, end) => _textSpot(text, start, end));
      for (final m in await session.loadMarks(n)) {
        if (m.text.isNotEmpty) yield (n, m.text, (start, end) => RedactSpot(n, [m.rect], m.text.substring(start, end)));
      }
    }
    for (final f in await session.engine.readFields(session.document)) {
      if (f.value.isEmpty) continue;
      yield (f.page, f.value, (start, end) => RedactSpot(f.page, [f.rect], f.value.substring(start, end)));
    }
  }

  /// Looks for personal details on every page. [onPage] hears how far it is.
  Future<Findings> findAll({void Function(int page)? onPage}) async {
    final byKind = <Detail, List<RedactSpot>>{};
    var unread = 0;
    for (var n = 1; n <= session.pageCount && !_disposed; n++) {
      if (await session.engine.looksScanned(session.document, n)) unread++;
    }
    final read = <(String, RedactSpot Function(int, int))>[];
    await for (final (page, text, spot) in _reading()) {
      onPage?.call(page);
      read.add((text, spot));
    }
    for (final (i, found) in findEverywhere([for (final (text, _) in read) text]).indexed) {
      for (final f in found) {
        final s = read[i].$2(f.start, f.end);
        if (s.boxes.isNotEmpty) (byKind[f.kind] ??= []).add(s);
      }
    }
    return Findings(byKind, unread);
  }

  Future<List<RedactSpot>> findEvery(String words) async => [
    await for (final (_, text, spot) in _reading())
      for (final (start, end) in findWords(text, words))
        if (spot(start, end) case final s when s.boxes.isNotEmpty) s,
  ];

  // Applying ----------------------------------------------------------------------------------------------------------

  /// Removes everything marked, for good, from the open document. The original file changes only when it is saved.
  Future<RedactionReport> apply() async {
    final areas = <int, List<PdfRect>>{};
    for (final s in _spots) {
      (areas[s.page] ??= []).addAll(s.boxes);
    }
    // Very short words turn up everywhere and would only cause false alarms.
    final words = {
      for (final s in _spots)
        if (s.words.length > 4 || s.words.contains(RegExp(r'\d{3}'))) s.words,
    };
    final report = await session.redact(Redaction(areas, words: words));
    clear();
    return report;
  }

  void _sessionChanged() {
    if (session.arrangement == _arrangement) return;
    _arrangement = session.arrangement;
    // Pages may have moved, so boxes could now cover the wrong thing.
    if (_spots.isNotEmpty) clear();
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    session.removeListener(_sessionChanged);
    draft.dispose();
    super.dispose();
  }
}
