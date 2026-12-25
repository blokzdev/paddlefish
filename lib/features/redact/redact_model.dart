import 'dart:async';
import 'dart:math';

import 'package:collection/collection.dart';
import 'package:flutter/widgets.dart' show ChangeNotifier, Offset, Rect, ValueNotifier, debugPrint;
import 'package:pdfrx/pdfrx.dart' hide PdfPoint, PdfRect;

import '../../engine/engine.dart';
import '../document/session.dart';
import '../markup/markup_model.dart';
import '../markup/text_lines.dart';
import '../scan/page_reader.dart';
import '../viewer/page_spot.dart';
import '../viewer/search_results.dart' show around;
import 'finder.dart';

/// Something waiting to be redacted.
class RedactSpot {
  const RedactSpot(this.page, this.boxes, {this.words = '', this.before = '', this.after = '', this.comment});
  final int page;
  final List<PdfRect> boxes;

  /// What it covers, when that is text, and what stands around it.
  final String words, before, after;

  /// The mark whose comment this is. It goes, but not what it is written about.
  final String? comment;

  /// Drawn by hand, so it can be moved and changed.
  bool get isBox => words.isEmpty && comment == null;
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
  RedactModel(this.session, this._markup, this.pdf, this._reader, {required this._onError})
    : _arrangement = session.arrangement,
      _position = session.position {
    session.addListener(_sessionChanged);
  }

  final DocumentSession session;
  final MarkupModel _markup;
  final PageReader _reader;
  final void Function(Object error) _onError;
  final PdfViewerController pdf;
  final draft = ValueNotifier<RedactSpot?>(null);
  int _arrangement, _position;
  bool _disposed = false;

  List<RedactSpot> _spots = const [];
  List<RedactSpot> get spots => _spots;

  RedactTool _tool = RedactTool.text;
  RedactTool get tool => _tool;
  set tool(RedactTool value) {
    _tool = value;
    pick(null);
  }

  /// The one the reader tapped.
  RedactSpot? _picked;
  RedactSpot? get picked => _picked;
  void pick(RedactSpot? spot) {
    _picked = spot;
    notifyListeners();
  }

  /// Marks these too, and no longer those in [without]. Whatever is covered completely is not marked by itself any more.
  void add(Iterable<RedactSpot> spots, {Iterable<RedactSpot> without = const []}) {
    final next = [..._spots]..removeWhere(without.contains);
    for (final s in spots) {
      if (s.boxes.isEmpty || next.any((known) => _covers(known, s))) continue;
      next
        ..removeWhere((known) => _covers(s, known))
        ..add(s);
    }
    _change(next);
  }

  static bool _covers(RedactSpot a, RedactSpot b) =>
      a.page == b.page &&
      a.comment == b.comment &&
      b.boxes.every(
        (r) => a.boxes.any(
          (k) =>
              k.left <= r.left + 0.5 && k.right >= r.right - 0.5 && k.bottom <= r.bottom + 0.5 && k.top >= r.top - 0.5,
        ),
      );

  /// What already marks [spot], if anything does.
  RedactSpot? markFor(RedactSpot spot) => _spots.firstWhereOrNull((s) => _covers(s, spot));

  /// Like [markFor], but not something larger that covers more than this.
  RedactSpot? ownMarkFor(RedactSpot spot) => _spots.firstWhereOrNull((s) => _covers(s, spot) && _covers(spot, s));

  void remove(RedactSpot spot) => _change([..._spots]..remove(spot));
  void clear() => _change(const []);

  void replace(RedactSpot old, RedactSpot by) {
    if (!_spots.contains(old)) return;
    _change([for (final s in _spots) s == old ? by : s]);
    pick(by);
  }

  // Undoing -----------------------------------------------------------------------------------------------------------

  /// How the boxes were before each change, and which state the document was in. Marking doesn't touch the document, so
  /// it has a history of its own, which only counts while the document is in that state.
  final _past = <(int, List<RedactSpot>)>[], _future = <(int, List<RedactSpot>)>[];

  bool get canUndo => _past.isNotEmpty && _past.last.$1 == session.position;
  bool get canRedo => _future.isNotEmpty && _future.last.$1 == session.position;

  /// Both say where something changed.
  Spot? undo() => _travel(_past, _future);
  Spot? redo() => _travel(_future, _past);

  Spot? _travel(List<(int, List<RedactSpot>)> from, List<(int, List<RedactSpot>)> to) {
    final before = _spots;
    final (_, now) = from.removeLast();
    to.add((session.position, before));
    _show(now);
    final changed =
        now.firstWhereOrNull((s) => !before.contains(s)) ?? before.firstWhereOrNull((s) => !now.contains(s));
    return changed == null ? null : (page: changed.page, area: changed.boxes.first);
  }

  void _change(List<RedactSpot> next) {
    next = next.sorted((a, b) => a.page != b.page ? a.page - b.page : b.boxes.first.top.compareTo(a.boxes.first.top));
    if (const ListEquality<RedactSpot>().equals(next, _spots)) return;
    _past.add((session.position, _spots));
    _future.clear();
    _show(next);
  }

  void _show(List<RedactSpot> spots) {
    _spots = spots;
    if (!spots.contains(_picked)) _picked = null;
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

  /// The words on [page]. If it is a scan, it is read first.
  Future<PdfPageText> loadText(int page) async {
    try {
      await _reader.read(page);
    } catch (e) {
      _onError(e);
    }
    return _markup.loadText(page);
  }

  /// Whether a swipe from here is about words. Anywhere else it draws a box, whichever tool is out: pictures and scans
  /// have no words to swipe over.
  bool isOnWords(PageSpot spot, Offset at) {
    final text = _markup.textOf(spot.number);
    return text != null && characterNear(text, spot.toPage(at), reach: max(8, 14 / spot.zoom)) != null;
  }

  /// Shows what would be marked between two points.
  void drag(PageSpot spot, Offset from, Offset to) {
    if (_picked != null) pick(null);
    if (_tool == RedactTool.area || !isOnWords(spot, from)) {
      var box = Rect.fromPoints(spot.clamp(from), spot.clamp(to));
      // Swiping along a line of a picture is meant for that line, so the box is never thinner than one.
      final line = 14 * spot.zoom;
      if (_tool == RedactTool.text && box.height < line && box.width > box.height * 2) {
        box = Rect.fromLTRB(
          box.left,
          box.center.dy - line / 2,
          box.right,
          box.center.dy + line / 2,
        ).intersect(spot.rect);
      }
      draft.value = _answerAt(spot, from) ?? RedactSpot(spot.number, [spot.boxToPage(box)]);
      return;
    }
    final text = _markup.textOf(spot.number)!;
    final run = wordsBetween(text, spot.toPage(from), spot.toPage(to));
    // Whole words, or the first letter of a name would be left standing.
    final (start, end) = run == null ? (0, 0) : wholeWords(text, run.$1, run.$2);
    draft.value = run == null ? null : _textSpot(text, start, end);
  }

  /// Marks what lies between two points. Waits for the page's text, which a quick first swipe can outrun.
  Future<RedactSpot?> drop(PageSpot at, Offset from, Offset to) async {
    if (_tool == RedactTool.text) await loadText(at.number);
    if (_disposed) return null;
    drag(at, from, to);
    final spot = draft.value;
    draft.value = null;
    // Too small to have been meant.
    final least = 6 / at.zoom;
    if (spot == null || spot.isBox && spot.boxes.single.width < least && spot.boxes.single.height < least) return null;
    // Down past the words, thinner than a letter: someone tried to scroll.
    if (_tool == RedactTool.text && spot.isBox && (_markup.textOf(at.number)?.fullText.isNotEmpty ?? false)) {
      if (spot.boxes.single case final box when box.width < 14 && box.height > box.width * 2) return null;
    }
    add([spot]);
    return spot;
  }

  /// Marks the word or number at a point, or the answer in a form. Null if there is neither.
  Future<RedactSpot?> markWord(PageSpot at, Offset where) async {
    var spot = _answerAt(at, where);
    if (spot == null && _tool == RedactTool.text) {
      final text = await loadText(at.number), i = characterNear(text, at.toPage(where), reach: 6 / at.zoom);
      if (i == null || _disposed) return null;
      final (from, to) = wholeWords(text, i, i + 1);
      final (start, end) = wholeDetail(text.fullText, from, to);
      spot = _textSpot(text, start, end);
    }
    if (spot != null) add([spot]);
    return spot;
  }

  RedactSpot? _answerAt(PageSpot spot, Offset at) {
    if (_tool != RedactTool.text) return null;
    final field = session.fields.firstWhereOrNull(
      (f) => f.page == spot.number && f.value.isNotEmpty && spot.box(f.rect).contains(at),
    );
    return field == null ? null : RedactSpot(field.page, [field.rect], words: field.value);
  }

  void addSelection(List<PdfPageTextRange> ranges) =>
      add([for (final r in ranges) _textSpot(r.pageText, r.start, r.end)]);

  /// [spot] made to cover [box] instead.
  RedactSpot reshaped(RedactSpot spot, PageSpot on, Rect box) => RedactSpot(spot.page, [on.boxToPage(box)]);

  /// The box that covers a page completely.
  static RedactSpot _whole(PdfPage page) =>
      RedactSpot(page.pageNumber, [(Offset.zero & page.size).toPdfRect(page: page, scaledPageSize: page.size)]);

  RedactSpot? wholePage(int number) => markFor(_whole(pdf.pages[number - 1]));

  /// Marks a page from edge to edge, or takes that off.
  void toggleWhole(int number) {
    final there = wholePage(number);
    there == null ? add([_whole(pdf.pages[number - 1])]) : remove(there);
  }

  /// Marks the same place on all other pages. On pages of another size that is the same distance from the nearest edges.
  void onEveryPage(RedactSpot spot) {
    final home = pdf.pages[spot.page - 1], box = spot.boxes.single.toRect(page: home);
    add([
      for (final p in pdf.pages)
        if (p.pageNumber != spot.page)
          if (box
                  .shift(
                    Offset(
                      box.center.dx > home.width / 2 ? p.width - home.width : 0,
                      box.center.dy > home.height / 2 ? p.height - home.height : 0,
                    ),
                  )
                  .intersect(Offset.zero & p.size)
              case final there when !there.isEmpty)
            RedactSpot(p.pageNumber, [there.toPdfRect(page: p, scaledPageSize: p.size)]),
    ]);
  }

  /// What a box covers, if that is text.
  String wordsUnderBox(RedactSpot spot) {
    final text = _markup.textOf(spot.page);
    return text == null ? '' : wordsUnder(text, spot.boxes);
  }

  /// How much of what is around the words helps to tell one place from another.
  static const _reach = 28;

  static RedactSpot _textSpot(PdfPageText text, int start, int end) {
    final (before, words, after) = around(text.fullText, max(0, start), min(end, text.fullText.length), reach: _reach);
    return RedactSpot(
      text.pageNumber,
      // Boxes hug the letters. A little height above and below hides tails and accents too.
      [
        for (final r in lineBoxes(text, start, end))
          PdfRect(r.left, r.top + r.height * 0.16, r.right, r.bottom - r.height * 0.16),
      ],
      words: words.trim(),
      before: before,
      after: after,
    );
  }

  /// The form fields that go with what is marked, whole even if a box covers only part of one.
  Iterable<(int page, PdfRect rect)> get caught sync* {
    final all = [..._spots, ?draft.value];
    if (all.isEmpty) return;
    for (final f in session.fields) {
      if (all.any((s) => s.page == f.page && s.comment == null && s.boxes.any((box) => isOn(box, f.rect)))) {
        yield (f.page, f.rect);
      }
    }
  }

  // Finding -----------------------------------------------------------------------------------------------------------

  /// Everywhere text can be on a page: the page itself, form answers and marks.
  Stream<(int page, String text, RedactSpot Function(int start, int end) spot)> _reading() async* {
    for (var n = 1; n <= session.pageCount; n++) {
      // What is found has to be covered where it is seen. A few pages at a time, as each time writes the document anew.
      if (n % 10 == 1) {
        try {
          await _reader.settle([for (var i = n; i < n + 10 && i <= session.pageCount; i++) i]);
        } catch (e) {
          _onError(e);
        }
      }
      if (_disposed) return;
      final text = await _markup.loadText(n);
      yield (n, text.fullText, (start, end) => _textSpot(text, start, end));
      for (final m in await session.loadMarks(n)) {
        if (m.text.isEmpty) continue;
        // What was typed onto the page is painted over. A comment just goes.
        final comment = m.type == MarkupType.text || m.type.isPicture ? null : m.id;
        yield (n, m.text, (start, end) => _spokenSpot(n, m.rect, m.text, start, end, comment: comment));
      }
    }
    for (final f in await session.engine.readFields(session.document)) {
      if (f.value.isEmpty) continue;
      yield (f.page, f.value, (start, end) => _spokenSpot(f.page, f.rect, f.value, start, end));
    }
  }

  static RedactSpot _spokenSpot(int page, PdfRect box, String text, int start, int end, {String? comment}) {
    final (before, words, after) = around(text, start, end, reach: _reach);
    return RedactSpot(page, [box], words: words, before: before, after: after, comment: comment);
  }

  /// Whether the reader has been through what Find suggests. From then on, what isn't marked was left out on purpose.
  bool hasChosen = false;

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

  /// Every place [words] are. If they are nowhere together, commas part several things to look for.
  Future<List<RedactSpot>> findEvery(String words) async {
    Future<List<RedactSpot>> look(List<String> all) async => [
      await for (final (_, text, spot) in _reading())
        for (final some in all)
          for (final (start, end) in findWords(text, some))
            if (spot(start, end) case final s when s.boxes.isNotEmpty) s,
    ];

    final found = await look([words]), parts = words.split(RegExp('[,;]')).map((w) => w.trim()).where((w) => w != '');
    return found.isEmpty && parts.length > 1 ? look(parts.toList()) : found;
  }

  /// Where else the words of [spot] are, leaving out what is marked already.
  Future<List<RedactSpot>> othersLike(RedactSpot spot) async => [
    for (final s in await findEvery(spot.words))
      if (markFor(s) == null) s,
  ];

  // Applying ----------------------------------------------------------------------------------------------------------

  /// Removes everything marked, for good, from the open document. The file on the device changes only when it is saved.
  Future<RedactionReport> apply() async {
    final areas = <int, List<PdfRect>>{}, marks = <int, Set<String>>{};
    for (final s in _spots) {
      s.comment == null ? (areas[s.page] ??= []).addAll(s.boxes) : (marks[s.page] ??= {}).add(s.comment!);
    }
    final words = {
      for (final s in _spots)
        if (s.words.length <= 60) s.words,
    }..remove('');
    try {
      // Words beside where they are seen would not be under the boxes.
      await _reader.settle(areas.keys);
    } catch (e) {
      // The engine turns such a page into a picture.
      debugPrint('$e');
    }
    _isApplying = true;
    try {
      return await session.redact(Redaction(areas, marks: marks, words: words));
    } finally {
      _isApplying = false;
    }
  }

  bool _isApplying = false;

  /// The boxes that belong to states of the document that aren't shown now, for coming back to them.
  final _left = <int, List<RedactSpot>>{};

  void _sessionChanged() {
    final now = session.position;
    if (now == _position) return;
    // Once redacted there is nothing left to mark. And when pages move, boxes could cover the wrong thing.
    final isFresh = _isApplying || session.arrangement != _arrangement, back = _left.remove(now);
    if (isFresh || back != null) {
      _left[_position] = _spots;
      _show(back ?? const []);
    }
    _position = now;
    _arrangement = session.arrangement;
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
