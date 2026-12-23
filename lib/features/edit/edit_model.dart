import 'dart:async';
import 'dart:math';

import 'package:collection/collection.dart';
import 'package:flutter/widgets.dart' show ChangeNotifier, Offset, Rect, debugPrint;
import 'package:pdfrx/pdfrx.dart' hide PdfPoint, PdfRect;

import '../../engine/engine.dart';
import '../../engine/pictures.dart' show Picture;
import '../document/session.dart';
import '../viewer/page_spot.dart';

/// Something on a page that can be changed: a block of text or a picture.
class EditPart {
  const EditPart(this.page, {this.text, this.picture});
  final int page;
  final TextBlock? text;
  final PagePicture? picture;

  PdfRect get rect => text?.rect ?? picture!.rect;
}

/// Words being typed onto the page, over [block] or somewhere new.
class TypedText {
  TypedText({
    required this.page,
    required this.look,
    required this.at,
    required this.angle,
    required this.width,
    required this.area,
    this.block,
    this.turns = 0,
  }) : text = block?.text ?? '';
  final int page;
  final TextBlock? block;
  String text;
  TextLook look;

  /// Where the first baseline starts, and the direction it runs.
  final PdfPoint at;
  final double angle;

  /// What to bring into view for typing.
  final PdfRect area;

  /// How far a line may run.
  final double width;

  /// Quarter turns new text needs to read upright.
  final int turns;
}

/// Changing the text and pictures that are part of the page. What can be changed is always read from the document.
class EditModel extends ChangeNotifier {
  EditModel(this.session, this.pdf, {required this.onError, required this.onNote}) : _revision = session.revision {
    session.addListener(_sessionChanged);
  }

  final DocumentSession session;
  final PdfViewerController pdf;
  final void Function(Object error) onError;
  final void Function(String note) onNote;
  bool _disposed = false;

  // What is there -----------------------------------------------------------------------------------------------------

  final _parts = <int, PageParts>{}, _loading = <int, Future<PageParts>>{};
  final _stale = <int>{};
  int _revision;

  /// What can be changed on [page]. Null until it has been read. Listeners hear when it is.
  PageParts? partsOn(int page) {
    if (!_parts.containsKey(page) || _stale.contains(page)) unawaited(_load(page));
    return _parts[page];
  }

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
        return _parts[page] = parts;
      }
    } finally {
      unawaited(_loading.remove(page));
      notifyListeners();
    }
  }();

  // What is picked ----------------------------------------------------------------------------------------------------

  EditPart? _picked;
  EditPart? get picked => _picked;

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

  TypedText? _typing;
  TypedText? get typing => _typing;

  void pick(EditPart? part) {
    _picked = part;
    _restyle = null;
    _placing = false;
    if (part == null) _options = false;
    notifyListeners();
  }

  void place() {
    _picked = null;
    _options = false;
    _placing = !_placing;
    notifyListeners();
  }

  /// Does what a tap at [at] should: puts text down, lets go, or picks what is there.
  void tapAt(Offset at) {
    if (isBusy) return;
    if (_typing != null) return unawaited(finishTyping());
    final spot = PageSpot.under(pdf, at);
    if (_placing) {
      if (spot != null) _startNew(spot, at);
      return;
    }
    if (_picked != null) return pick(null);
    final part = spot == null ? null : partAt(spot, at);
    if (part != null) pick(part);
  }

  /// Text comes first, as it often sits on a picture. Of several, the smallest is the one that's hard to hit.
  EditPart? partAt(PageSpot spot, Offset at) {
    final parts = partsOn(spot.number);
    // What was there a moment ago may not be there now.
    if (parts == null || _stale.contains(spot.number)) return null;
    double size(PdfRect r) => r.width * r.height;
    final text = parts.texts.where((t) => spot.box(t.rect).inflate(6).contains(at)).sortedBy((t) => size(t.rect));
    if (text.isNotEmpty) return EditPart(spot.number, text: text.first);
    final pictures = parts.pictures.where((p) => spot.box(p.rect).contains(at)).sortedBy((p) => size(p.rect));
    return pictures.isEmpty ? null : EditPart(spot.number, picture: pictures.first);
  }

  // Typing ------------------------------------------------------------------------------------------------------------

  void _startNew(PageSpot spot, Offset at) {
    // New text looks like what is around it.
    double away(TextBlock t) {
      final box = spot.box(t.rect);
      return (Offset(at.dx.clamp(box.left, box.right), at.dy.clamp(box.top, box.bottom)) - at).distance;
    }

    final near = (_parts[spot.number]?.texts ?? const <TextBlock>[]).sortedBy(away).firstOrNull;
    final look = near?.look ?? const TextLook();
    // The tap is where the middle of the letters should be.
    final base = at + Offset(0, look.size * 0.32 * spot.zoom), margin = 24 * spot.zoom;
    final left = max(spot.rect.left, min(at.dx, spot.rect.right - margin - 60 * spot.zoom));
    final point = spot.toPage(Offset(left, base.dy)), room = spot.rect.right - margin - left;
    final high = look.size * spot.zoom;
    _placing = false;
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

  /// Opens the picked text for typing.
  void startTyping() {
    final part = _picked, block = part?.text;
    if (block == null || !block.canType || isBusy) return;
    _typing = TypedText(
      page: part!.page,
      block: block,
      look: block.look,
      at: block.start,
      angle: block.angle,
      width: max(block.rect.width, block.rect.height),
      area: _startOf(block),
    );
    notifyListeners();
  }

  /// The part of [block] where typing starts, small enough that a phone can show it at a size that's easy to read.
  static PdfRect _startOf(TextBlock block) {
    final r = block.rect, width = block.look.size * 16;
    if (block.angle.abs() > 0.01 || r.width <= width) return r;
    final left = switch (block.align) {
      MarkupAlign.left => r.left,
      MarkupAlign.center => (r.left + r.right - width) / 2,
      MarkupAlign.right => r.right - width,
    };
    return PdfRect(left, r.top, left + width, r.bottom);
  }

  void cancelTyping() {
    _typing = null;
    notifyListeners();
  }

  /// Puts what was typed into the document. What was typed stays on screen if that fails.
  Future<void> finishTyping() async {
    final t = _typing;
    if (_restyle != null) await _applyLook();
    if (t == null || isBusy) return _done;
    final block = t.block, text = t.text.trimRight();
    if (block == null ? text.isEmpty : text == block.text && t.look == block.look) return cancelTyping();
    final ok = await _apply(
      block == null ? 'Add text' : (text.isEmpty ? 'Delete text' : 'Edit text'),
      block == null
          ? AddText(t.page, text, t.look, t.at, width: t.width, turns: t.turns)
          : text.isEmpty
          ? RemoveText(t.page, block)
          : ChangeText(t.page, block, text: text, look: t.look),
    );
    if (ok) cancelTyping();
  }

  // Changing ----------------------------------------------------------------------------------------------------------

  Future<void>? _done;

  /// Whether the document is being changed right now.
  bool get isBusy => _done != null;

  Future<bool> _apply(String label, PageEdit edit) async {
    if (isBusy) return false;
    final done = Completer<void>();
    _done = done.future;
    notifyListeners();
    try {
      final report = await session.editPage(label, edit);
      final area = report.areas.firstOrNull;
      if (area == null) {
        _picked = null;
      } else {
        final parts = await _load(edit.page);
        final isText = edit is ChangeText || edit is AddText;
        double off(PdfRect r) =>
            (r.left - area.left).abs() +
            (r.right - area.right).abs() +
            (r.top - area.top).abs() +
            (r.bottom - area.bottom).abs();
        final text = isText ? parts.texts.sortedBy((t) => off(t.rect)).firstOrNull : null;
        final picture = isText ? null : parts.pictures.sortedBy((p) => off(p.rect)).firstOrNull;
        _picked = text == null && picture == null ? null : EditPart(edit.page, text: text, picture: picture);
      }
      if (report.otherFont) onNote("This document's font lacks some letters, so a close match was used.");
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

  TextLook? _restyle;
  Timer? _restyleTimer;

  /// The look to show in the style options.
  TextLook? get look => _typing?.look ?? _restyle ?? _picked?.text?.look;

  /// Changes how the text in hand looks. Quick taps in a row count as one change.
  void restyle(TextLook look) {
    final t = _typing;
    if (t != null) {
      t.look = look;
      return notifyListeners();
    }
    if (_picked?.text == null) return;
    _restyle = look;
    _restyleTimer?.cancel();
    _restyleTimer = Timer(const Duration(milliseconds: 500), () => unawaited(_applyLook()));
    notifyListeners();
  }

  Future<void> _applyLook() async {
    _restyleTimer?.cancel();
    await _done;
    final look = _restyle, part = _picked, block = part?.text;
    if (look == null || block == null) return;
    if (look != block.look) await _apply('Style text', ChangeText(part!.page, block, look: look));
    if (_restyle == look) _restyle = null;
    notifyListeners();
  }

  /// Moves what is picked, by points on its page.
  Future<void> move(double dx, double dy) async {
    final part = _picked;
    if (part == null || dx.abs() + dy.abs() < 0.2) return;
    final r = part.rect;
    if (part.text case final block?) {
      await _apply('Move text', ChangeText(part.page, block, dx: dx, dy: dy));
    } else {
      final to = PdfRect(r.left + dx, r.top + dy, r.right + dx, r.bottom + dy);
      await _apply('Move picture', ChangePicture(part.page, part.picture!, to: to));
    }
  }

  Future<void> setWidth(double width) async {
    final part = _picked, block = part?.text;
    if (block != null) await _apply('Change width', ChangeText(part!.page, block, width: width));
  }

  Future<void> resize(PdfRect to) async {
    final part = _picked, picture = part?.picture;
    if (picture != null) await _apply('Resize picture', ChangePicture(part!.page, picture, to: to));
  }

  Future<void> turn() async {
    final part = _picked, picture = part?.picture;
    if (picture != null) await _apply('Rotate picture', ChangePicture(part!.page, picture, turn: true));
  }

  Future<void> swap(Picture by, {required int turns}) async {
    final part = _picked, picture = part?.picture;
    if (picture != null) await _apply('Replace picture', SwapPicture(part!.page, picture, by, turns: turns));
  }

  Future<void> addPicture(int page, Picture picture, PdfRect to, {required int turns}) =>
      _apply('Add picture', AddPicture(page, picture, to, turns: turns));

  Future<void> delete() async {
    final part = _picked;
    if (part == null) return;
    if (part.text case final block?) {
      await _apply('Delete text', RemoveText(part.page, block));
    } else {
      await _apply('Delete picture', RemovePicture(part.page, part.picture!));
    }
  }

  // Coming and going --------------------------------------------------------------------------------------------------

  /// Puts down the most recent thing. False if there was nothing.
  bool stepBack() {
    if (_typing != null) {
      unawaited(finishTyping());
    } else if (_picked != null) {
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
    if (isBusy) {
      _typing = null; // It is in the document now.
    } else {
      _picked = null; // Undone, or changed from elsewhere, so it may be gone.
    }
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
    session.removeListener(_sessionChanged);
    super.dispose();
  }
}
