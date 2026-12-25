import 'dart:async';
import 'dart:math';

import 'package:collection/collection.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart' hide PdfPoint, PdfRect;

import '../../core/settings.dart';
import '../../engine/engine.dart';
import '../../l10n/l10n.dart';
import '../document/session.dart';
import '../viewer/page_spot.dart';
import 'text_lines.dart';
import 'tools.dart';

/// How far around it the eraser reaches, on the screen.
const eraserSize = 12.0;

/// Where the sign goes that says a mark has a comment: at its top right corner, clear of the words.
Rect commentSignOf(Markup m, PageSpot spot) {
  final first = m.quads.isEmpty ? m.rect : m.quads.first;
  final corner = spot.box(first).topRight, size = (spot.zoom * 10).clamp(11.0, 18.0);
  return Rect.fromLTWH(corner.dx - size * 0.3, corner.dy - size * 0.8, size, size);
}

/// What the reader is doing with marks: the tool in hand, the mark they picked, the one being drawn.
class MarkupModel extends ChangeNotifier {
  MarkupModel(this.session, this.settings, this.pdf) {
    session.addListener(_sessionChanged);
  }

  final DocumentSession session;
  final Settings settings;
  final PdfViewerController pdf;

  /// Set by the screen, which has a place to show it.
  void Function(Object error)? onError;

  /// Told when a filled shape has come to lie over the page.
  void Function(Markup shape)? onCover;

  // Tools -------------------------------------------------------------------------------------------------------------

  MarkTool? _tool;
  MarkTool? get tool => _tool;
  bool _options = false;

  /// Whether the options for the tool or mark in hand are showing.
  bool get options => _options;

  final _lastInGroup = <ToolGroup, MarkTool>{};

  /// The tool a group starts with: the one used last, unless its name wouldn't fit. "Highlight" must highlight, and
  /// "Draw" must not erase.
  MarkTool lastIn(ToolGroup group) => _lastInGroup[group] ?? group.tools.first;

  /// Whether a mark is being drawn or dragged this moment. The layers that do it check this, so that Escape can end it.
  bool isDrawing = false;

  /// Drops what is being drawn. False if nothing was.
  bool stopDrawing() {
    if (!isDrawing) return false;
    isDrawing = false;
    draft.value = null;
    notifyListeners();
    return true;
  }

  /// Picks up a tool, showing its options unless [quietly]. Picking up the one already in hand shows or hides them.
  void take(MarkTool? tool, {bool quietly = false}) {
    final again = tool != null && tool == _tool;
    stopDrawing();
    unawaited(finishText());
    _selected = _aside = null;
    _options = again ? !_options : tool != null && !quietly;
    _tool = tool;
    if (tool != null && tool.group != ToolGroup.words && tool != MarkTool.eraser) _lastInGroup[tool.group] = tool;
    notifyListeners();
  }

  void toggleOptions() {
    _options = !_options;
    notifyListeners();
  }

  void showOptions() {
    _options = true;
    notifyListeners();
  }

  /// Whether the options go into thickness and opacity too. Stays open from one tool to the next.
  bool _isAdjusting = false;
  bool get isAdjusting => _isAdjusting;
  void toggleAdjusting() {
    _isAdjusting = !_isAdjusting;
    notifyListeners();
  }

  void hideOptions() {
    if (!_options) return;
    _options = false;
    notifyListeners();
  }

  ToolStyle styleOf(MarkTool tool) => ToolStyle.load(settings, tool);

  /// The style shown in the options: that of the text being typed, the picked mark, or the tool in hand.
  ToolStyle? get style {
    final m = typing ?? selected;
    if (m != null) return ToolStyle.of(m);
    return _tool == null ? null : styleOf(_tool!);
  }

  MarkupType? get styledType => typing?.type ?? selected?.type ?? _tool?.type;

  /// Restyles whatever is in hand. For something new the choice is kept for next time. Changing a mark that is already
  /// on the page is about that mark alone.
  Future<void> restyle(ToolStyle style) async {
    final remember = typing != null ? MarkTool.text : _tool;
    if (remember != null) settings.saveStyle(remember.name, style.toJson());
    if (typing case final m?) {
      typing = style.applyTo(m);
      notifyListeners();
    } else if (selected case final m?) {
      var next = style.applyTo(m);
      if (m.type == MarkupType.text) next = await fitText(next);
      await _change(l10n.changeStyle, MarkupChange(remove: [m], add: [next]));
    } else {
      notifyListeners();
    }
  }

  // The picked mark ---------------------------------------------------------------------------------------------------

  String? _selected;

  /// As it looks right now, which may be a nudge ahead of the PDF.
  Markup? get selected => _nudged ?? (_selected == null ? null : session.mark(_selected!));

  /// The tool to go back to when the picked mark is let go of.
  MarkTool? _aside;

  void select(Markup? m) {
    if (_selected == m?.id) return;
    stopDrawing();
    unawaited(finishText());
    if (m == null) {
      _letGo();
    } else {
      _aside = _tool ?? _aside;
      _tool = null;
      _selected = m.id;
    }
    _options = false;
    notifyListeners();
  }

  void _letGo() {
    _selected = null;
    _tool = _aside;
    _aside = null;
  }

  Markup? _nudged;
  Timer? _nudging;

  /// Moves the picked mark a little, for the arrow keys. False if there is none that can move. The PDF hears of it once
  /// the keys rest, so a long press is one step to undo.
  bool nudge(Offset by) {
    final m = selected, spot = m == null ? null : PageSpot.of(pdf, m.page);
    if (m == null || spot == null || !m.type.canMove) return false;
    final box = spot.keepIn(spot.box(m.rect).shift(by * spot.zoom));
    _nudged = draft.value = m.fitInto(spot.boxToPage(box));
    _nudging?.cancel();
    _nudging = Timer(const Duration(milliseconds: 400), landNudge);
    notifyListeners();
    return true;
  }

  /// Puts a mark that is being nudged where it is now, without waiting for the keys to rest.
  Future<void> landNudge() async {
    _nudging?.cancel();
    final to = _nudged, from = to == null ? null : session.mark(to.id);
    if (from != null) await reshape(from, to!);
    if (!identical(_nudged, to)) return;
    _nudged = null;
    notifyListeners();
  }

  /// The topmost mark under a tap.
  Markup? markAt(Offset at) {
    final spot = PageSpot.under(pdf, at);
    if (spot == null) return null;
    final marks = session.marksOn(spot.number).reversed;
    // One that is right there goes before one that is only close, such as a circle around it.
    return marks.where((m) => touches(m, spot, at, slack: 0)).firstOrNull ??
        marks.where((m) => touches(m, spot, at)).firstOrNull;
  }

  static bool touches(Markup m, PageSpot spot, Offset at, {double slack = 10}) {
    if (m.hasComment && m.type != MarkupType.note && commentSignOf(m, spot).inflate(6).contains(at)) return true;
    if (m.type.isTextMark) return m.quads.any((q) => spot.box(q).inflate(2).contains(at));
    if (!spot.box(m.rect).inflate(slack).contains(at)) return false;
    if (m.type.isInk || m.type.isLine) {
      final reach = slack + m.width * spot.zoom / 2;
      return m.strokes.any((s) => _distance([for (final p in s) spot.point(p)], at) <= reach);
    }
    if (m.type.isShape && m.fill == null) {
      final box = spot.box(m.rect), inner = box.deflate(slack + m.width * spot.zoom / 2);
      return inner.isEmpty || !inner.contains(at);
    }
    return true;
  }

  static double _distance(List<Offset> line, Offset at) {
    if (line.length == 1) return (line.first - at).distance;
    var least = double.infinity;
    for (var i = 0; i < line.length - 1; i++) {
      final a = line[i], d = line[i + 1] - a, len = d.distanceSquared;
      final t = len == 0 ? 0.0 : (((at - a).dx * d.dx + (at - a).dy * d.dy) / len).clamp(0.0, 1.0);
      least = min(least, (at - a - d * t).distance);
    }
    return least;
  }

  Future<void> delete(List<Markup> marks) async {
    if (marks.isEmpty) return;
    if (marks.any((m) => m.id == _selected)) {
      _nudging?.cancel();
      _nudged = null;
      _letGo();
    }
    final label = marks.length == 1 ? l10n.deleteStep(inSentence(marks.first.type.label)) : l10n.erase;
    await _change(label, MarkupChange(remove: marks));
  }

  Future<void> duplicate(Markup m) async {
    final spot = PageSpot.of(pdf, m.page);
    if (spot == null) return;
    final box = spot.keepIn(spot.box(m.rect).shift(Offset(16 * spot.zoom, 16 * spot.zoom)));
    final copy = m.fitInto(spot.boxToPage(box)).copyWith(id: Markup.newId(), modified: DateTime.now());
    await add(copy, label: l10n.duplicate, pick: true);
  }

  Markup? _copied;

  void copy(Markup m) => _copied = m.isRebuildable && m.type.canMove ? m : null;

  /// Puts what was copied on [page]: at the same place, or beside it if it is there already.
  Future<void> paste(int page) async {
    final m = _copied;
    if (m == null) return;
    if (m.page == page) {
      await duplicate(m);
    } else {
      await add(
        m.copyWith(id: Markup.newId(), page: page, modified: DateTime.now()),
        label: l10n.paste,
        pick: true,
      );
    }
    // The next one goes beside this one.
    _copied = selected;
  }

  /// Puts words to a mark. A note without words is no use, so emptying one removes it.
  Future<void> comment(Markup m, String text) => text.isEmpty && m.type == MarkupType.note
      ? delete([m])
      : _change(
          l10n.comment,
          MarkupChange(
            remove: [m],
            add: [m.copyWith(text: text, modified: DateTime.now())],
          ),
        );

  /// Moves or reshapes a mark to where the user dragged it.
  Future<void> reshape(Markup from, Markup to) async =>
      _change(l10n.move, MarkupChange(remove: [from], add: [to.type == MarkupType.text ? await fitText(to) : to]));

  // Making marks ------------------------------------------------------------------------------------------------------

  /// The mark being drawn or dragged, shown over the page until the PDF itself has it.
  final draft = ValueNotifier<Markup?>(null);

  Markup newMark(MarkTool tool, PageSpot spot, {List<List<PdfPoint>> strokes = const []}) => styleOf(tool).applyTo(
    Markup(
      id: Markup.newId(),
      type: tool.type!,
      page: spot.number,
      rect: PdfRect.empty,
      strokes: strokes,
      author: settings.author,
      modified: DateTime.now(),
      turns: spot.turns,
    ),
  );

  /// Puts [m] on its page, [instead] of another if given.
  Future<void> add(Markup m, {String? label, bool pick = false, Markup? instead}) async {
    await _change(label ?? m.type.label, MarkupChange(remove: [?instead], add: [m]));
    if (pick) select(m);
  }

  String? _inkId;
  DateTime _inkLifted = DateTime(0);
  Future<void> _ink = Future.value();

  /// Adds a pen stroke. Strokes made in one go, near each other, become one mark: a written word is moved, restyled or
  /// commented on as a whole. Each stroke can still be undone or erased by itself.
  Future<void> addInk(Markup stroke, {required DateTime began}) {
    final goesOn = began.difference(_inkLifted) < const Duration(milliseconds: 1200);
    _inkLifted = DateTime.now();
    // In turn, because the next stroke often ends before the last one has landed.
    return _ink = _ink.then((_) async {
      final before = goesOn && _inkId != null ? session.mark(_inkId!) : null;
      if (before != null && _belongs(before, stroke)) {
        final both = before.copyWith(
          strokes: [...before.strokes, ...stroke.strokes],
          rect: before.rect.merge(stroke.rect),
          modified: stroke.modified,
        );
        await _change(stroke.type.label, MarkupChange(remove: [before], add: [both]));
      } else {
        _inkId = stroke.id;
        await _change(stroke.type.label, MarkupChange(add: [stroke]));
      }
    });
  }

  static bool _belongs(Markup word, Markup stroke) {
    // Big letters stand further apart than small ones.
    final a = word.rect, b = stroke.rect, near = max(a.height, b.height).clamp(24, 72);
    return word.type == stroke.type &&
        word.page == stroke.page &&
        word.color == stroke.color &&
        word.width == stroke.width &&
        word.opacity == stroke.opacity &&
        word.strokes.length < 200 &&
        b.left < a.right + near &&
        b.right > a.left - near &&
        b.bottom < a.top + near &&
        b.top > a.bottom - near;
  }

  final _rubbed = <(Offset, Object)>[];
  bool _isRubbing = false;

  /// Rubs out the pen strokes between two points. Other marks stay: they are picked and deleted, never brushed away by
  /// accident. All that goes in one [swipe] comes back in one step.
  Future<void> rub(Offset from, Offset to, {required Object swipe}) async {
    final steps = max(1, ((to - from).distance / 6).ceil());
    for (var i = 1; i <= steps; i++) {
      _rubbed.add((Offset.lerp(from, to, i / steps)!, swipe));
    }
    if (_isRubbing) return;
    _isRubbing = true;
    try {
      while (_rubbed.isNotEmpty) {
        final (at, swipe) = _rubbed.removeAt(0);
        if (_strokeAt(at) case (final m, final stroke)) {
          final left = _isTick(m) ? const <List<PdfPoint>>[] : ([...m.strokes]..remove(stroke));
          final rest = left.isEmpty
              ? null
              : m.copyWith(strokes: left, rect: boundsOf(left.expand((s) => s)), modified: DateTime.now());
          await _change(
            l10n.erase,
            MarkupChange(remove: [m], add: [?rest]),
            during: swipe,
          );
        }
      }
    } finally {
      _isRubbing = false;
    }
  }

  /// The pen stroke nearest to the eraser, if it touches one.
  (Markup, List<PdfPoint>)? _strokeAt(Offset at) {
    final spot = PageSpot.under(pdf, at);
    if (spot == null) return null;
    (Markup, List<PdfPoint>)? nearest;
    var least = eraserSize;
    for (final m in session.marksOn(spot.number).where((m) => m.type.isInk)) {
      for (final s in m.strokes) {
        final d = _distance([for (final p in s) spot.point(p)], at) - m.width * spot.zoom / 2;
        if (d < least) (least, nearest) = (d, (m, s));
      }
    }
    return nearest;
  }

  // Ticks ---------------------------------------------------------------------------------------------------------------

  /// Ticks and crosses are drawn with the pen but are one thing to anyone looking.
  static bool _isTick(Markup m) => tickIn(m) != null;

  /// Which kind of tick [m] is. Null for any other drawing.
  static MarkTool? tickIn(Markup m) {
    if (m.type != MarkupType.pen || max(m.rect.width, m.rect.height) > 60) return null;
    return switch (m.strokes) {
      [[_]] => MarkTool.dot,
      [[_, final corner], [final again, _]] =>
        (corner.x - again.x).abs() + (corner.y - again.y).abs() < 0.5 ? MarkTool.tick : MarkTool.cross,
      _ => null,
    };
  }

  /// Ticks are drawn with the pen, so they stay sharp and can be recolored. [size] is in points.
  Markup newTick(MarkTool tool, PageSpot spot, Offset at, {double size = 6}) {
    final r = size * spot.zoom;
    List<PdfPoint> line(List<(double, double)> points) => [
      for (final (x, y) in points) spot.toPage(at + Offset(x * r, y * r)),
    ];
    final strokes = switch (tool) {
      // Two strokes that share a corner, or smoothing would round it off.
      MarkTool.tick => [
        line([(-0.9, 0.05), (-0.25, 0.75)]),
        line([(-0.25, 0.75), (1, -0.85)]),
      ],
      MarkTool.cross => [
        line([(-0.8, -0.8), (0.8, 0.8)]),
        line([(0.8, -0.8), (-0.8, 0.8)]),
      ],
      _ => [
        line([(0, 0)]),
      ],
    };
    return newMark(tool, spot, strokes: strokes).copyWith(rect: boundsOf(strokes.expand((s) => s)));
  }

  /// Puts a tick where the reader tapped. On top of another it takes that one's place, for two would only be a mess.
  Future<void> tick(MarkTool tool, PageSpot spot, Offset at) async {
    final there = session
        .marksOn(spot.number)
        .where((m) => _isTick(m) && spot.box(m.rect).inflate(6).contains(at))
        .lastOrNull;
    if (there == null) return add(newTick(tool, spot, at), label: tool.label);
    if (tickIn(there) != tool) await turnTick(there, tool);
  }

  /// Makes a tick into a cross, or the other way round.
  Future<void> turnTick(Markup m, MarkTool tool) async {
    final spot = PageSpot.of(pdf, m.page);
    if (spot == null) return;
    // A dot has no size to go by.
    final size = max(m.rect.width, m.rect.height) < 4 ? 6.0 : max(m.rect.width, m.rect.height) / 1.9;
    final next = newTick(tool, spot, spot.box(m.rect).center, size: size);
    await _change(
      tool.label,
      MarkupChange(
        remove: [m],
        add: [next.copyWith(id: m.id, color: m.color)],
      ),
    );
  }

  Future<void> _change(String label, MarkupChange change, {Object? during}) async {
    try {
      await session.changeMarks(label, change, during: during);
      final cover = change.add.firstWhereOrNull((m) => m.type.isShape && m.fill != null);
      if (cover != null && !change.remove.any((m) => m.fill != null)) onCover?.call(cover);
    } catch (e) {
      onError?.call(e);
    }
    // The page takes a moment to redraw. Hold the preview until then so the mark doesn't blink.
    final shown = draft.value;
    if (shown == null) return;
    await Future<void>.delayed(const Duration(milliseconds: 220));
    if (!_disposed && identical(draft.value, shown)) draft.value = null;
  }

  // Words on the page -------------------------------------------------------------------------------------------------

  final _text = <int, PdfPageText>{};
  int _textGeneration = 0;

  void _forgetStaleText() {
    if (_textGeneration == session.generation) return;
    _text.clear();
    _textGeneration = session.generation;
  }

  /// The page's text, if it has been read already. Asks for it if not.
  PdfPageText? textOf(int page) {
    _forgetStaleText();
    final known = _text[page];
    if (known == null) unawaited(loadText(page));
    return known;
  }

  Future<PdfPageText> loadText(int page) async {
    _forgetStaleText();
    return _text[page] ??= await session.document.pages[page - 1].loadStructuredText();
  }

  /// Marks the words between two points, or the plain box between them where the page is a picture.
  Markup markWords(MarkTool tool, PageSpot spot, Offset from, Offset to) {
    final base = newMark(tool, spot), text = textOf(spot.number);
    final run = text == null ? null : wordsBetween(text, spot.toPage(from), spot.toPage(to));
    var quads = const <PdfRect>[];
    if (run != null) {
      final (start, end) = wholeWords(text!, run.$1, run.$2);
      quads = lineBoxes(text, start, end);
    } else if ((to - from).distance > 24) {
      // Swiping along a line of a picture is meant for that line, so the box is never thinner than one.
      final box = Rect.fromPoints(from, to), line = 13 * spot.zoom;
      final tall = box.height >= line
          ? box
          : Rect.fromLTRB(box.left, from.dy - line / 2, box.right, from.dy + line / 2);
      quads = [spot.boxToPage(tall.intersect(spot.rect))];
    }
    return base.copyWith(quads: quads, rect: _around(quads));
  }

  /// Marks the word under a tap. Null if there is none.
  Future<Markup?> markWordAt(MarkTool tool, PageSpot spot, Offset at) async {
    final text = await loadText(spot.number), i = characterNear(text, spot.toPage(at), reach: 6 / spot.zoom);
    if (i == null) return null;
    final (start, end) = wholeWords(text, i, i + 1);
    final quads = lineBoxes(text, start, end);
    return quads.isEmpty ? null : newMark(tool, spot).copyWith(quads: quads, rect: _around(quads));
  }

  static PdfRect _around(List<PdfRect> quads) => quads.isEmpty ? PdfRect.empty : quads.reduce((a, b) => a.merge(b));

  /// Marks text the reader selected, page by page, as one step. A [comment] goes with the first page's mark.
  Future<void> markSelection(MarkTool tool, List<PdfPageTextRange> ranges, {String comment = ''}) async {
    final marks = <Markup>[];
    for (final r in ranges) {
      final spot = PageSpot.of(pdf, r.pageNumber), quads = lineBoxes(r.pageText, r.start, r.end);
      if (spot != null && quads.isNotEmpty) {
        final words = marks.isEmpty ? comment : '';
        marks.add(newMark(tool, spot).copyWith(quads: quads, rect: _around(quads), text: words));
      }
    }
    if (marks.isNotEmpty) await _change(comment.isEmpty ? tool.type!.label : l10n.comment, MarkupChange(add: marks));
  }

  // Text boxes --------------------------------------------------------------------------------------------------------

  /// The text box being typed into.
  Markup? typing;
  Markup? _typingWas;

  void startText(Markup m, {bool existing = false}) {
    typing = m;
    _typingWas = existing ? m : null;
    if (_selected != null) _letGo();
    _options = false;
    notifyListeners();
  }

  void typed(String text) => typing = typing?.copyWith(text: text);

  /// Puts the text on the page. Emptying a box removes it.
  Future<void> finishText() async {
    if (_nudged != null) await landNudge();
    final m = typing, was = _typingWas;
    if (m == null) return;
    typing = _typingWas = null;
    notifyListeners();
    if (m.text.trim().isEmpty) {
      if (was != null) await delete([was]);
      return;
    }
    final fitted = await fitText(m);
    if (was != null && was.text == fitted.text && was.extras == fitted.extras) return;
    draft.value = fitted;
    await _change(was == null ? l10n.text : l10n.editText, MarkupChange(remove: [?was], add: [fitted]));
  }

  /// Grows or shrinks a text box to exactly hold its words, keeping its top left corner where the reader sees it.
  Future<Markup> fitText(Markup m) async {
    final spot = PageSpot.of(pdf, m.page);
    if (spot == null) return m;
    final box = spot.box(m.rect);
    final height = await session.engine.textHeight(m, box.width / spot.zoom);
    return m.copyWith(rect: spot.boxToPage(box.topLeft & Size(box.width, height * spot.zoom)));
  }

  // Housekeeping ------------------------------------------------------------------------------------------------------

  bool _disposed = false;

  /// True when there is nothing in hand to put down.
  bool get isIdle => _tool == null && _selected == null && typing == null;

  /// Puts down the most recent thing. False if there was nothing.
  bool stepBack() {
    if (stopDrawing()) return true;
    if (typing != null) {
      unawaited(finishText());
    } else if (selected != null) {
      select(null);
    } else if (_tool != null) {
      take(null);
    } else {
      return false;
    }
    return true;
  }

  void _sessionChanged() {
    if (_selected != null && session.mark(_selected!) == null) _letGo();
    notifyListeners();
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _nudging?.cancel();
    session.removeListener(_sessionChanged);
    draft.dispose();
    super.dispose();
  }
}
