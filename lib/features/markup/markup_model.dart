import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart' hide PdfPoint, PdfRect;

import '../../core/settings.dart';
import '../../engine/engine.dart';
import '../document/session.dart';
import '../viewer/page_spot.dart';
import 'text_lines.dart';
import 'tools.dart';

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

  // Tools -------------------------------------------------------------------------------------------------------------

  MarkTool? _tool;
  MarkTool? get tool => _tool;
  bool _options = false;

  /// Whether the options for the tool or mark in hand are showing.
  bool get options => _options;

  final _lastInGroup = <ToolGroup, MarkTool>{};
  MarkTool lastIn(ToolGroup group) => _lastInGroup[group] ?? group.tools.first;

  /// Picks up a tool. Picking up the one already in hand shows or hides its options.
  void take(MarkTool? tool) {
    final again = tool != null && tool == _tool;
    unawaited(finishText());
    _selected = null;
    _options = again ? !_options : tool != null;
    _tool = tool;
    if (tool != null) _lastInGroup[tool.group] = tool;
    notifyListeners();
  }

  void toggleOptions() {
    _options = !_options;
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

  /// Restyles whatever is in hand and remembers the choice for next time.
  Future<void> restyle(ToolStyle style) async {
    final m = typing ?? selected, remember = m == null ? _tool : MarkTool.forType(m.type);
    if (remember != null) settings.saveStyle(remember.name, style.toJson());
    if (typing case final m?) {
      typing = style.applyTo(m);
      notifyListeners();
    } else if (selected case final m?) {
      var next = style.applyTo(m);
      if (m.type == MarkupType.text) next = await fitText(next);
      await _change('Restyle', MarkupChange(remove: [m], add: [next]));
    } else {
      notifyListeners();
    }
  }

  // The picked mark ---------------------------------------------------------------------------------------------------

  String? _selected;
  Markup? get selected => _selected == null ? null : session.mark(_selected!);

  void select(Markup? m) {
    if (_selected == m?.id) return;
    unawaited(finishText());
    _selected = m?.id;
    _tool = null;
    _options = false;
    notifyListeners();
  }

  /// The topmost mark under a tap.
  Markup? markAt(Offset at) {
    final spot = PageSpot.under(pdf, at);
    if (spot == null) return null;
    return session.marksOn(spot.number).reversed.where((m) => touches(m, spot, at)).firstOrNull;
  }

  static bool touches(Markup m, PageSpot spot, Offset at) {
    const slack = 10.0;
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
    if (marks.any((m) => m.id == _selected)) _selected = null;
    final label = marks.length == 1 ? 'Delete ${marks.first.type.label.toLowerCase()}' : 'Erase';
    await _change(label, MarkupChange(remove: marks));
  }

  Future<void> duplicate(Markup m) async {
    final spot = PageSpot.of(pdf, m.page);
    if (spot == null) return;
    final box = spot.keepIn(spot.box(m.rect).shift(Offset(16 * spot.zoom, 16 * spot.zoom)));
    final copy = m.fitInto(spot.boxToPage(box)).copyWith(id: Markup.newId(), modified: DateTime.now());
    await add(copy, label: 'Duplicate', pick: true);
  }

  Future<void> comment(Markup m, String text) => _change(
    'Comment',
    MarkupChange(
      remove: [m],
      add: [m.copyWith(text: text, modified: DateTime.now())],
    ),
  );

  /// Moves or reshapes a mark to where the user dragged it.
  Future<void> reshape(Markup from, Markup to) async =>
      _change('Move', MarkupChange(remove: [from], add: [to.type == MarkupType.text ? await fitText(to) : to]));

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

  Future<void> add(Markup m, {String? label, bool pick = false}) async {
    await _change(label ?? m.type.label, MarkupChange(add: [m]));
    if (pick) select(m);
  }

  Future<void> _change(String label, MarkupChange change) async {
    try {
      await session.changeMarks(label, change);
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
      quads = lineBoxes(text!, run.$1, run.$2);
    } else if ((text == null || text.fullText.trim().isEmpty) && (to - from).distance > 6) {
      quads = [spot.boxToPage(Rect.fromPoints(from, to))];
    }
    return base.copyWith(quads: quads, rect: _around(quads));
  }

  static PdfRect _around(List<PdfRect> quads) => quads.isEmpty ? PdfRect.empty : quads.reduce((a, b) => a.merge(b));

  /// Marks text the reader selected, page by page, as one step.
  Future<void> markSelection(MarkTool tool, List<PdfPageTextRange> ranges) async {
    final marks = <Markup>[];
    for (final r in ranges) {
      final spot = PageSpot.of(pdf, r.pageNumber), quads = lineBoxes(r.pageText, r.start, r.end);
      if (spot != null && quads.isNotEmpty) {
        marks.add(newMark(tool, spot).copyWith(quads: quads, rect: _around(quads)));
      }
    }
    if (marks.isNotEmpty) await _change(tool.type!.label, MarkupChange(add: marks));
  }

  // Text boxes --------------------------------------------------------------------------------------------------------

  /// The text box being typed into.
  Markup? typing;
  Markup? _typingWas;

  void startText(Markup m, {bool existing = false}) {
    typing = m;
    _typingWas = existing ? m : null;
    _selected = null;
    _options = false;
    notifyListeners();
  }

  void typed(String text) => typing = typing?.copyWith(text: text);

  /// Puts the text on the page. Emptying a box removes it.
  Future<void> finishText() async {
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
    await _change(was == null ? 'Text' : 'Edit text', MarkupChange(remove: [?was], add: [fitted]));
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
    if (_selected != null && session.mark(_selected!) == null) _selected = null;
    notifyListeners();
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
