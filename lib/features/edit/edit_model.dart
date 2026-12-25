import 'dart:async';
import 'dart:math';

import 'package:collection/collection.dart';
import 'package:flutter/widgets.dart' show ChangeNotifier, Offset, Rect, debugPrint;
import 'package:pdfrx/pdfrx.dart' hide PdfPoint, PdfRect;

import '../../engine/engine.dart';
import '../../engine/pictures.dart' show Picture;
import '../../l10n/l10n.dart';
import '../document/session.dart';
import '../markup/tools.dart' show inkColors;
import '../scan/page_reader.dart';
import '../viewer/page_spot.dart';
import 'edit_part.dart';
import 'reading_order.dart';

export 'edit_part.dart';

/// What a tap found where nothing can be changed.
enum Miss { empty, scan }

/// Changing the text and pictures that are part of the page. What can be changed is always read from the document.
class EditModel extends ChangeNotifier {
  EditModel(this.session, this.pdf, this.reader, {required this.onError, required this.onNote})
    : _revision = session.revision,
      _position = session.position {
    session.addListener(_sessionChanged);
  }

  final DocumentSession session;
  final PdfViewerController pdf;
  final PageReader reader;
  final void Function(Object error) onError;
  final void Function(String note) onNote;
  bool _disposed = false;

  // What is there -----------------------------------------------------------------------------------------------------

  final _parts = <int, PageParts>{}, _loading = <int, Future<PageParts>>{};
  final _stale = <int>{};
  int _revision, _position;

  /// What can be changed on [page]. Null until it has been read. Listeners hear when it is.
  PageParts? partsOn(int page) {
    if (!_parts.containsKey(page) || _stale.contains(page)) unawaited(_load(page));
    return _parts[page];
  }

  /// Makes sure that [partsOn] knows the page.
  Future<void> read(int page) => _load(page);

  Future<PageParts> _load(int page) => _loading[page] ??= () async {
    try {
      while (true) {
        final document = session.document;
        _stale.remove(page);
        PageParts parts;
        try {
          parts = await session.engine.readParts(document, page);
        } catch (e) {
          // A page we can't take apart is still one to look at and add to. The dock says that nothing can be changed.
          debugPrint('Page $page: $e');
          parts = const PageParts([], []);
        }
        if (_disposed) return parts;
        // Another version may have come along meanwhile.
        if (!identical(document, session.document) || _stale.contains(page)) continue;
        _noteInks(page, parts);
        return _parts[page] = parts;
      }
    } finally {
      unawaited(_loading.remove(page));
      notifyListeners();
    }
  }();

  /// The colors the text of each page came with, the most common first. Each keeps its place, whatever changes.
  final _inks = <int, Set<int>>{};

  void _noteInks(int page, PageParts parts) => _inks.putIfAbsent(page, () {
    final uses = <int, int>{};
    for (final t in parts.texts) {
      uses[t.look.color] = (uses[t.look.color] ?? 0) + t.text.length;
    }
    return {for (final e in uses.entries.sortedBy((e) => -e.value)) e.key};
  });

  /// The colors to offer for the text in hand: a few from its page, its own, and the usual ones.
  List<int> get inks {
    final page = _typing?.page ?? _picked.firstOrNull?.page;
    const usual = [0x000000, ...inkColors];
    return [
      ...{...?_inks[page]?.take(4), ?_was?.color}.whereNot(usual.contains),
      ...usual,
    ];
  }

  // What is picked ----------------------------------------------------------------------------------------------------

  List<EditPart> _picked = const [];

  /// Everything that is picked. All of it is on one page.
  List<EditPart> get picks => _picked;

  /// What is picked, if that is one thing.
  EditPart? get picked => _picked.length == 1 ? _picked.single : null;

  /// How the text in hand looked when it was picked, to find the way back to.
  TextLook? get was => _was;
  TextLook? _was;

  /// Whether the next tap puts new text down.
  bool get isPlacing => _placing;
  bool _placing = false;

  /// Whether the style options are open.
  bool get options => _options;
  bool _options = false;
  void toggleOptions() {
    _options = !_options;
    notifyListeners();
  }

  /// Whether anything has been picked yet. From then on nobody needs to be told how.
  bool get hasPicked => _hasPicked;
  bool _hasPicked = false;

  /// What the last tap found, if that wasn't anything to pick.
  Miss? get miss => _miss;
  Miss? _miss;

  TypedText? _typing;
  TypedText? get typing => _typing;

  void pick(EditPart? part) => _pickAll([?part]);

  void _pickAll(List<EditPart> parts) {
    unawaited(landNudge());
    if (_restyle != null) unawaited(_applyLook());
    _picked = parts;
    _was = picked?.text?.look;
    _restyle = null;
    _placing = false;
    _miss = null;
    _hasPicked = _hasPicked || parts.isNotEmpty;
    if (_was == null) _options = false;
    notifyListeners();
  }

  /// Adds [part] to what is picked, or takes it away.
  void toggle(EditPart part) {
    if (_picked.contains(part)) return _pickAll([..._picked]..remove(part));
    _pickAll([if (_picked.firstOrNull?.page == part.page) ..._picked, part]);
  }

  /// Picks the part after the picked one, or before it: in the order they are read.
  /// To the next part, or to the first or last on page [from] if none is chosen.
  void step(int by, {required int from}) {
    final part = _picked.firstOrNull, page = part?.page ?? from, parts = partsOn(page);
    if (parts == null) return;
    final all = inReadingOrder(page, parts);
    final next = part == null
        ? (by > 0 ? all.firstOrNull : all.lastOrNull)
        : all.elementAtOrNull(max(0, all.indexOf(part) + by));
    if (next != null) pick(next);
  }

  void place() {
    final placing = !_placing;
    pick(null);
    _placing = placing;
    notifyListeners();
  }

  /// Does what a tap at [at] should: puts text down, picks what is there, or lets go. [opens] goes straight into the
  /// words, with those that are [selected] ready to be typed over. [adds] picks one more. Where the tap was on the frame
  /// of [on] and nothing else, that is what it's for.
  Future<void> tapAt(Offset at, {bool opens = false, bool adds = false, EditPart? on, String? selected}) async {
    // Quick readers tap on while the last change is still being made. Nothing is where it was before that's done.
    if (_nudge != Offset.zero) await landNudge();
    if (_restyle != null) await _applyLook();
    if (_done case final done?) await done;
    if (_disposed) return;
    final spot = PageSpot.under(pdf, at), part = (spot == null ? null : partAt(spot, at, deep: adds)) ?? on;
    if (_placing) {
      if (spot != null) startNew(spot, at);
      return;
    }
    if (_typing case final t?) {
      if (part != null && identical(part.text, t.block)) return;
      if (adds) return await finishTyping() ? tapAt(at, adds: true) : null;
      return _goOn(part, caret: spot?.toPage(at));
    }
    if (part == null) {
      final isMiss = _picked.isEmpty;
      pick(null);
      if (isMiss && spot != null) {
        // On a scan there may be words here once it has been read.
        final here = spot.toPage(at);
        if (await _readScan(spot.number)) {
          final now = _disposed ? null : PageSpot.of(pdf, spot.number)?.box(PdfRect(here.x, here.y, here.x, here.y));
          return now == null ? null : tapAt(now.topLeft, opens: opens, adds: adds);
        }
      }
      if (isMiss) _miss = spot != null && _scanOn(spot) != null && !_hasScanText(spot.number) ? Miss.scan : Miss.empty;
      return notifyListeners();
    }
    if (adds) return toggle(part);
    final again = picked == part;
    if (!again) pick(part);
    if (opens || again) startTyping(at: spot?.toPage(at), selected: selected);
  }

  /// Text comes first, as it often sits on a picture. Of several, the smallest is the one that's hard to hit. A picture of
  /// the whole page is only meant if nothing else could be: with [deep].
  EditPart? partAt(PageSpot spot, Offset at, {bool deep = false}) {
    final parts = partsOn(spot.number);
    // What was there a moment ago may not be there now.
    if (parts == null || _stale.contains(spot.number)) return null;
    double size(PdfRect r) => r.width * r.height;
    final text = parts.texts.where((t) => spot.box(t.rect).inflate(6).contains(at)).sortedBy((t) => size(t.rect));
    if (text.isNotEmpty) return EditPart(spot.number, text: text.first);
    final pictures = parts.pictures
        .where((p) => spot.box(p.rect).contains(at) && (deep || !isPaper(spot, p)))
        .sortedBy((p) => size(p.rect));
    return pictures.isEmpty ? null : EditPart(spot.number, picture: pictures.first);
  }

  /// Whether [picture] is all of the page, as in a scan.
  static bool isPaper(PageSpot spot, PagePicture picture) {
    final box = spot.box(picture.rect).intersect(spot.rect);
    return box.width * box.height > spot.rect.width * spot.rect.height * 0.85;
  }

  PagePicture? _scanOn(PageSpot spot) => _parts[spot.number]?.pictures.where((p) => isPaper(spot, p)).firstOrNull;

  bool _hasScanText(int page) => _parts[page]?.texts.any((t) => t.scan != null) ?? false;

  /// Reads the words on [page] if it is a scan. True if there are any that weren't known before.
  Future<bool> _readScan(int page) async {
    try {
      if (!await reader.read(page) || _disposed) return false;
      await _load(page);
      return true;
    } catch (e) {
      onError(e);
      return false;
    }
  }

  /// The picture that all of the page under [spot] is, if it is one.
  EditPart? paperOf(PageSpot spot) {
    final scan = _scanOn(spot);
    return scan == null ? null : EditPart(spot.number, picture: scan);
  }

  // Typing ------------------------------------------------------------------------------------------------------------

  void startNew(PageSpot spot, Offset at) {
    // New text looks like what is around it.
    double away(TextBlock t) {
      final box = spot.box(t.rect);
      return (Offset(at.dx.clamp(box.left, box.right), at.dy.clamp(box.top, box.bottom)) - at).distance;
    }

    // A footer is no example for what is written above it.
    bool isAtEdge(double y) => ((y - spot.rect.top) / spot.rect.height - 0.5).abs() > 0.42;
    final all = _parts[spot.number]?.texts ?? const <TextBlock>[];
    final body = all.where((t) => isAtEdge(at.dy) || !isAtEdge(spot.box(t.rect).center.dy));
    final near = (body.isEmpty ? all : body).sortedBy(away).firstOrNull;
    final look = near?.look ?? const TextLook();
    // The tap is where the middle of the letters should be.
    final base = at + Offset(0, look.size * 0.32 * spot.zoom), margin = 24 * spot.zoom;
    final left = max(spot.rect.left, min(at.dx, spot.rect.right - margin - 60 * spot.zoom));
    final point = spot.toPage(Offset(left, base.dy)), room = spot.rect.right - margin - left;
    final high = look.size * spot.zoom;
    pick(null);
    _was = look;
    _typing = TypedText(
      page: spot.number,
      look: look,
      at: point,
      angle: spot.turns * pi / 2,
      width: room / spot.zoom,
      area: spot.boxToPage(
        Rect.fromLTRB(left, base.dy - high, left + min(room, 160 * spot.zoom), base.dy + high * 0.3),
      ),
      turns: spot.turns,
    );
    notifyListeners();
  }

  /// Opens the picked text for typing, with the cursor [at] a point of the page or at the end.
  void startTyping({PdfPoint? at, bool takesAll = false, String? selected}) {
    final part = picked, block = part?.text;
    if (block == null || !block.canType || isBusy) return;
    _typing = TypedText(
      page: part!.page,
      block: block,
      look: _restyle ?? block.look,
      at: block.start,
      angle: block.angle,
      width: max(block.rect.width, block.rect.height),
      area: _startOf(block, at),
      caret: at,
      takesAll: takesAll,
      selected: selected,
    );
    _restyleTimer?.cancel();
    _restyle = null;
    notifyListeners();
  }

  /// The part of [block] where typing starts at [caret], small enough that a phone can show it at a size that's easy to
  /// read.
  static PdfRect _startOf(TextBlock block, PdfPoint? caret) {
    final r = block.rect;
    if (block.angle.abs() > 0.01) return r;
    final line = caret == null
        ? block.lines.last
        : block.lines.sortedBy((l) => ((l.top + l.bottom) / 2 - caret.y).abs()).first;
    final width = min(r.width, block.look.size * 16);
    final left = switch (block.align) {
      MarkupAlign.left => r.left,
      MarkupAlign.center => (r.left + r.right - width) / 2,
      MarkupAlign.right => r.right - width,
    };
    return PdfRect(left, line.top, left + width, line.bottom);
  }

  /// Hears every letter. Only the first makes a difference to anyone else: from then on there is something to save.
  void typed(String text) {
    final t = _typing;
    if (t == null) return;
    final before = t.isChanged;
    t.text = text;
    if (t.isChanged != before) notifyListeners();
  }

  /// Whether something is half typed that isn't in the document yet.
  bool get hasTyped => _typing?.isChanged ?? false;

  void cancelTyping() {
    _typing = null;
    notifyListeners();
  }

  /// Puts what was typed into the document. What was typed stays on screen if that fails, and then this is false.
  Future<bool> finishTyping() async {
    await landNudge();
    if (_restyle != null) await _applyLook();
    if (_done case final done?) {
      await done;
      return _typing == null;
    }
    final t = _typing;
    if (t == null) return true;
    if (!t.isChanged) {
      cancelTyping();
      return true;
    }
    final block = t.block, text = t.text.trimRight();
    final ok = await _apply(
      block == null ? l10n.addText : (text.isEmpty ? l10n.deleteText : l10n.editText),
      block == null
          ? AddText(t.page, text, t.look, t.at, width: t.width, turns: t.turns)
          : text.isEmpty
          ? RemoveText(t.page, block)
          : ChangeText(t.page, block, text: text, look: t.look),
    );
    if (ok) cancelTyping();
    return ok;
  }

  /// Whether one text is being finished to go on with another, so nothing should settle down in between.
  bool get isGoingOn => _goingOn;
  bool _goingOn = false;

  /// Finishes what is being typed and goes on with [next], wherever that is by then.
  Future<void> _goOn(EditPart? next, {PdfPoint? caret, bool takesAll = false}) async {
    _goingOn = true;
    final ok = await finishTyping();
    if (_disposed) return;
    if (ok) {
      final part = next == null ? null : _find(next);
      pick(part);
      // Making room may have moved it along, and the cursor with it.
      final dx = (part?.rect.left ?? 0) - (next?.rect.left ?? 0), dy = (part?.rect.top ?? 0) - (next?.rect.top ?? 0);
      startTyping(at: caret == null ? null : PdfPoint(caret.x + dx, caret.y + dy), takesAll: takesAll);
    }
    _goingOn = false;
    notifyListeners();
  }

  /// What [old] is called now that the page has been read again.
  EditPart? _find(EditPart old) {
    final parts = _parts[old.page], text = old.text;
    if (parts == null) return null;
    double off(PdfRect r) => _off(r, old.rect);
    if (text != null) {
      final same = parts.texts.where((t) => identical(t, text) || t.text == text.text).sortedBy((t) => off(t.rect));
      return same.isEmpty ? null : EditPart(old.page, text: same.first);
    }
    final near = parts.pictures.sortedBy((p) => off(p.rect)).firstOrNull;
    return near == null ? null : EditPart(old.page, picture: near);
  }

  static double _off(PdfRect a, PdfRect b) =>
      (a.left - b.left).abs() + (a.right - b.right).abs() + (a.top - b.top).abs() + (a.bottom - b.bottom).abs();

  /// Goes from the text being typed to the one after it, or before it, as in a table.
  Future<void> tab(int by) async {
    final block = _typing?.block, page = _typing?.page, parts = _parts[page];
    if (block == null || page == null || parts == null) {
      await finishTyping();
      return;
    }
    final texts = inReadingOrder(page, parts).where((p) => p.text?.canType ?? false).toList();
    final at = texts.indexWhere((p) => identical(p.text, block)), next = texts.elementAtOrNull(max(0, at + by));
    next == null || next.text == block ? await finishTyping() : await _goOn(next, takesAll: true);
  }

  // Changing ----------------------------------------------------------------------------------------------------------

  Future<void>? _done;

  /// Whether the document is being changed right now.
  bool get isBusy => _done != null;

  Future<bool> _apply(String label, PageEdit edit) async {
    if (isBusy) return false;
    final done = Completer<void>(), before = _picked;
    _done = done.future;
    notifyListeners();
    try {
      final report = await session.editPage(label, edit), parts = await _load(edit.page);
      // If something else was picked meanwhile, that is still what the reader wants.
      _picked = identical(_picked, before) ? _partsAt(edit, report.areas, parts) : _picked.map(_find).nonNulls.toList();
      _note(report);
      return true;
    } catch (e) {
      onError(e);
      return false;
    } finally {
      _done = null;
      done.complete();
      notifyListeners();
    }
  }

  /// What [edit] left on the page, at [areas]: one for each change that didn't remove something.
  static List<EditPart> _partsAt(PageEdit edit, List<PdfRect> areas, PageParts parts) {
    final edits = edit is Several ? edit.edits : [edit];
    final left = edits.where((e) => e is! RemoveText && e is! RemovePicture);
    return {
      for (final (e, area) in IterableZip<Object>([left, areas]).map((z) => (z[0] as PageEdit, z[1] as PdfRect)))
        if (e is ChangeText || e is AddText)
          EditPart(edit.page, text: parts.texts.sortedBy((t) => _off(t.rect, area)).firstOrNull)
        else
          EditPart(edit.page, picture: parts.pictures.sortedBy((p) => _off(p.rect, area)).firstOrNull),
    }.where((p) => p.text != null || p.picture != null).toList();
  }

  bool _hasToldOfRoom = false;

  void _note(EditReport report) {
    if (report.runsInto) {
      onNote(l10n.theTextOverlapsOtherContent);
    } else if (report.otherFont) {
      onNote(l10n.aSimilarFontUsedBecause);
    } else if (report.madeRoom && !_hasToldOfRoom) {
      _hasToldOfRoom = true;
      onNote(l10n.theContentBelowMovedDown);
    }
  }

  TextLook? _restyle;
  Timer? _restyleTimer;

  /// The look to show in the style options.
  TextLook? get look => _typing?.look ?? _restyle ?? picked?.text?.look;

  /// Changes how the text in hand looks. Quick taps in a row count as one change.
  void restyle(TextLook look) {
    final t = _typing;
    if (t != null) {
      t.look = look;
      return notifyListeners();
    }
    if (picked?.text == null) return;
    _restyle = look;
    _restyleTimer?.cancel();
    _restyleTimer = Timer(const Duration(milliseconds: 500), () => unawaited(_applyLook()));
    notifyListeners();
  }

  Future<void> _applyLook() async {
    _restyleTimer?.cancel();
    final look = _restyle, before = picked;
    if (_done case final done?) await done;
    final part = picked ?? before, block = part?.text;
    if (look == null || block == null) return;
    if (look != block.look) await _apply(l10n.styleText, ChangeText(part!.page, block, look: look));
    if (_restyle == look) _restyle = null;
    notifyListeners();
  }

  /// How far what is picked has been nudged and not landed yet, in points as seen on the screen.
  Offset get nudged => _nudge;
  Offset _nudge = Offset.zero;
  Timer? _nudging;

  /// Moves what is picked a little, for the arrow keys. False if nothing is. The PDF hears of it once the keys rest, so a
  /// long press is one step to undo.
  bool nudge(Offset by) {
    final spot = _picked.isEmpty ? null : PageSpot.of(pdf, _picked.first.page);
    if (spot == null) return false;
    if (isBusy) return true;
    final box = [for (final p in _picked) spot.box(p.rect)].reduce((a, b) => a.expandToInclude(b));
    final to = spot.keepIn(box.shift((_nudge + by) * spot.zoom));
    _nudge = (to.topLeft - box.topLeft) / spot.zoom;
    _nudging?.cancel();
    _nudging = Timer(const Duration(milliseconds: 500), landNudge);
    notifyListeners();
    return true;
  }

  Future<void> landNudge() async {
    _nudging?.cancel();
    final by = _nudge, spot = _picked.isEmpty ? null : PageSpot.of(pdf, _picked.first.page);
    if (by == Offset.zero) return;
    if (spot != null) {
      final a = spot.toPage(spot.rect.topLeft), b = spot.toPage(spot.rect.topLeft + by * spot.zoom);
      await move(b.x - a.x, b.y - a.y);
    }
    _nudge = Offset.zero;
    notifyListeners();
  }

  /// Moves what is picked, by points on its page.
  Future<void> move(double dx, double dy) async {
    if (_picked.isEmpty || dx.abs() + dy.abs() < 0.2) return;
    await _change((text: l10n.moveText, picture: l10n.movePicture, parts: l10n.moveParts), (part) {
      final r = part.rect;
      return part.text != null
          ? ChangeText(part.page, part.text!, dx: dx, dy: dy)
          : ChangePicture(part.page, part.picture!, to: PdfRect(r.left + dx, r.top + dy, r.right + dx, r.bottom + dy));
    });
  }

  Future<void> delete() async {
    await landNudge();
    if (_picked.isEmpty) return;
    await _change((
      text: l10n.deleteText,
      picture: l10n.deletePicture,
      parts: l10n.deleteParts,
    ), (part) => part.text != null ? RemoveText(part.page, part.text!) : RemovePicture(part.page, part.picture!));
  }

  /// Does the same to everything that is picked, as one step.
  Future<void> _change(
    ({String text, String picture, String Function(int count) parts}) name,
    PageEdit Function(EditPart) edit,
  ) => _picked.length == 1
      ? _apply(_picked.single.text == null ? name.picture : name.text, edit(_picked.single))
      : _apply(name.parts(_picked.length), Several(_picked.first.page, _picked.map(edit).toList()));

  Future<void> setWidth(double width) async {
    final part = picked, block = part?.text;
    if (block != null) await _apply(l10n.changeWidth, ChangeText(part!.page, block, width: width));
  }

  Future<void> resize(PdfRect to) async {
    final part = picked, picture = part?.picture;
    if (picture != null) await _apply(l10n.resizePicture, ChangePicture(part!.page, picture, to: to));
  }

  Future<void> turn() async {
    await landNudge();
    final part = picked, picture = part?.picture;
    if (picture != null) await _apply(l10n.rotatePicture, ChangePicture(part!.page, picture, turn: true));
  }

  Future<void> swap(Picture by, {required int turns}) async {
    final part = picked, picture = part?.picture;
    if (picture != null) await _apply(l10n.replacePicture, SwapPicture(part!.page, picture, by, turns: turns));
  }

  Future<void> addPicture(int page, Picture picture, PdfRect to, {required int turns}) =>
      _apply(l10n.addPicture, AddPicture(page, picture, to, turns: turns));

  // Coming and going --------------------------------------------------------------------------------------------------

  /// Puts down the most recent thing. False if there was nothing.
  bool stepBack() {
    if (_typing != null) {
      unawaited(finishTyping());
    } else if (_picked.isNotEmpty) {
      pick(null);
    } else if (_placing) {
      place();
    } else {
      return false;
    }
    return true;
  }

  /// Finishes up on the way out of editing.
  void leave() {
    unawaited(finishTyping().then((_) => pick(null)));
  }

  void _sessionChanged() {
    if (session.revision == _revision) return;
    _revision = session.revision;
    _stale.addAll(_parts.keys);
    final onlyRead = session.position == _position;
    _position = session.position;
    if (isBusy) {
      _typing = null; // It is in the document now.
    } else if (onlyRead) {
      final before = _picked;
      if (before.isNotEmpty) unawaited(_load(before.first.page).then((_) => _keep(before)));
    } else {
      _picked = const []; // Undone, or changed from elsewhere, so it may be gone.
      _nudge = Offset.zero;
    }
    notifyListeners();
  }

  /// Goes on with what was picked, after its page has been read again.
  void _keep(List<EditPart> before) {
    if (!identical(_picked, before)) return;
    _picked = before.map(_find).nonNulls.toList();
    notifyListeners();
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _restyleTimer?.cancel();
    _nudging?.cancel();
    session.removeListener(_sessionChanged);
    super.dispose();
  }
}
