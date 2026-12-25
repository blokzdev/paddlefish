import 'dart:async';
import 'dart:math';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:pdfrx/pdfrx.dart' hide PdfPoint, PdfRect;

import '../../engine/engine.dart' show PdfPoint, PdfRect;
import '../../ui/keys.dart';
import '../../ui/tokens.dart';
import 'page_spot.dart';

/// A place in the document that can be returned to.
@immutable
class Place {
  const Place(this.page, {this.at = Offset.zero, this.zoom});
  final int page;

  /// What sits at the top left of the screen, as a fraction of the page.
  final Offset at;
  final double? zoom;
}

enum _Fit { none, wide, tall, whole }

/// What a reader has in front of them, in terms that hold for a view of any size.
@immutable
class Look {
  const Look._(this.page, this._at, this._zoom, this._fit, {required this._isClose});
  final int page;

  /// The spot on the page, as a fraction of it, that is in the middle if they look closely, and else at the top.
  final Offset _at;
  final double _zoom;
  final _Fit _fit;
  final bool _isClose;
}

/// Something on a page that someone is busy with. With a [fontSize] they are typing there.
@immutable
class InHand {
  const InHand(this.page, this.area, {this.fontSize = 0, this.toLeft = false, this.of});
  final int page;
  final PdfRect area;
  final double fontSize;

  /// Whether it belongs at the left edge of the screen, to leave room for lines to grow.
  final bool toLeft;

  /// What larger thing [area] is a line of. That is shown from its top as long as the line stays in reach.
  final PdfRect? of;
}

/// Gets around the pages: where the reader is, how to go somewhere else, and the way back.
class PageMoves extends ChangeNotifier {
  PageMoves(this.pdf, {required Place start, required this.pageCount}) : _here = start, _page = start.page {
    pdf.addListener(_moved);
  }

  final PdfViewerController pdf;
  final int Function() pageCount;

  /// Told when the reader has gone a little way on or back by hand. Not for jumps.
  void Function({required bool onward})? onRead;

  /// Pages stop growing with the window past this zoom.
  static const widestFit = 1.6;

  // Set by the canvas ---------------------------------------------------------------------------------------------------

  /// One page, or pair of pages, at a time.
  bool paged = false;

  /// What the bars cover, on the screen.
  EdgeInsets bars = EdgeInsets.zero;

  /// What the bars and the keyboard cover.
  EdgeInsets covered = EdgeInsets.zero;

  /// What someone is busy with, to be kept in sight when the size changes. Set by the owner.
  InHand? Function()? inHand;

  // Where we are --------------------------------------------------------------------------------------------------------

  int _page;
  Place _here;

  int get page => _page;

  /// [page] and the one beside it, if there is one.
  List<int> pair(int page) {
    if (!pdf.isLaidOut || page > pdf.layout.pageLayouts.length) return [page];
    return pdf.layout.spreads[pdf.layout.spreadIndexOf(page)].pageNumbers.toList();
  }

  /// The page that takes up most of what can be seen, which need not be the one being read.
  int get largest {
    if (!pdf.isLaidOut) return _page;
    final seen = pdf.visibleRect, zoom = pdf.currentZoom;
    final clear = Rect.fromLTRB(
      seen.left,
      seen.top + covered.top / zoom,
      seen.right,
      seen.bottom - covered.bottom / zoom,
    );
    var most = 0.0, page = _page;
    for (final (i, sheet) in pdf.layout.pageLayouts.indexed) {
      final part = sheet.intersect(clear), size = part.isEmpty ? 0.0 : part.width * part.height;
      if (size > most) (most, page) = (size, i + 1);
    }
    return page;
  }

  Place get here => _here;

  /// The page we were asked to show, and where the view came to rest on it. It counts as the page being read until the
  /// reader moves on, however many other pages are in sight.
  int? _target;
  double? _targetDown;
  Rect? _landed;
  int _trip = 0;

  /// How far down the page we were asked to show, for as long as that counts. The view can't always go there: the end of
  /// the document may be in sight already, or the whole page.
  double? get aim => _target == _page ? _targetDown : null;

  /// For [PdfViewerParams.calculateCurrentPageNumber].
  int pageIn(Rect seen, List<Rect> pages) {
    if (pages.isEmpty) return 1;
    final zoom = pdf.viewSize.width / seen.width, landed = _landed;
    if (_target case final target? when target <= pages.length) {
      if (landed == null || (seen.topLeft - landed.topLeft).distance * zoom < 12) return target;
      _target = _landed = null;
    }
    final layout = pdf.layout;
    if (paged) {
      final middle = _along(seen.center);
      final spread = lowerBoundOf(layout.spreadSlots, (slot) => _along(slot.bottomRight) > middle);
      return layout.spreads[min(spread, layout.spreads.length - 1)].firstPageNumber;
    }
    final top = seen.top + covered.top / zoom;
    if (top <= pages.first.top) return 1;
    if (seen.bottom >= pages.last.bottom) return pages.length;
    // Not the very top: a page that has all but gone is no longer being read.
    final first = pages[min(lowerBoundOf(pages, (p) => p.bottom > top), pages.length - 1)];
    final line = top + min((seen.bottom - top) * 0.4, first.height / 2);
    return min(lowerBoundOf(pages, (p) => p.bottom > line) + 1, pages.length);
  }

  /// Index of the first of [all] that [test] holds for, given that it holds for all after it.
  static int lowerBoundOf<T>(List<T> all, bool Function(T) test) {
    var low = 0, high = all.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      test(all[middle]) ? high = middle : low = middle + 1;
    }
    return low;
  }

  void pageChanged(int? number) {
    if (number == null || number == _page) return;
    _page = number;
    notifyListeners();
  }

  /// Starts over in a changed document.
  void startAt(int page) {
    _here = Place(_page = page);
    _hasStarted = false;
  }

  /// Until we have gone where we should start, the view being somewhere else means nothing.
  bool _hasStarted = false;

  /// The document is being swapped for another version of itself, which starts at its top until it is put back.
  void pause() {
    _hasStarted = false;
    _before = null;
    _run = 0;
  }

  /// Puts the view back where it was before [pause].
  void resume(Matrix4 at) {
    _hasStarted = true;
    pdf.value = at;
  }

  /// The pages may be fewer now.
  void keepWithin(int count) {
    if (_page > count) startAt(max(1, count));
    _trail.removeWhere((p) => p.page > count);
  }

  Rect? _before;
  double _run = 0;

  void _moved() {
    if (!_hasStarted || !pdf.isLaidOut || _isResizing) return;
    if (_held case (_, final rest) when (pdf.visibleRect.topLeft - rest.topLeft).distance * pdf.currentZoom > 2) {
      _held = null;
    }
    final seen = pdf.visibleRect, zoom = pdf.currentZoom, before = _before;
    _before = seen;
    final sheets = pdf.layout.pageLayouts;
    if (_page <= sheets.length) {
      final sheet = sheets[_page - 1], corner = seen.topLeft + Offset(0, covered.top / zoom) - sheet.topLeft;
      _here = Place(_page, at: Offset(corner.dx / sheet.width, corner.dy / sheet.height), zoom: zoom);
    }
    if (_target != null && _landed == null) return;
    if (_jumpedTo case final start? when (seen.center - start).distance * zoom > pdf.viewSize.height * 1.5) {
      _jumpedTo = null;
      _tell();
    }
    // The bars never cover pages shown whole, so there they can stay.
    if (before == null || (before.width - seen.width).abs() > 0.5 || _isWhole) return;
    final step = (_along(seen.topLeft) - _along(before.topLeft)) * zoom;
    if (step.abs() < 0.1) return;
    _run = _run * step < 0 ? step : _run + step;
    if (_run.abs() > 24) onRead?.call(onward: _run > 0 && _along(seen.bottomRight) < _along(sheets.last.bottomRight));
  }

  /// Keeps the pages in sight, with room at their ends for what the bars cover. The viewer's own margins are part of the
  /// page and shrink along with it, which would leave its top under the bar.
  Matrix4 keepInSight(Matrix4 to, Size view, PdfPageLayout layout, PdfViewerController? _) {
    final seen = to.calcVisibleRect(view), zoom = to.zoom, pages = layout.documentSize;
    double within(double from, double length, double whole, double before, double after) {
      final spare = length - before - after - whole;
      return spare >= 0 ? -before - spare / 2 : from.clamp(-before, whole + after - length);
    }

    final left = within(seen.left, seen.width, pages.width, 0, 0);
    final top = within(seen.top, seen.height, pages.height, covered.top / zoom, covered.bottom / zoom);
    if ((left - seen.left).abs() * zoom < 0.01 && (top - seen.top).abs() * zoom < 0.01) return to;
    return to.clone()..translateByDouble(seen.left - left, seen.top - top, 0, 1);
  }

  // Another size --------------------------------------------------------------------------------------------------------

  Size? _size;
  bool _isResizing = false;

  /// What the reader had in front of them before the size changed, and where the view came to rest since. It is kept until
  /// they move on, so that folding a phone and unfolding it again leads back to the very same spot.
  (Look, Rect)? _held;

  /// Told by the canvas before pages are laid out in a view of another [size], as when a phone unfolds or turns. By itself
  /// the viewer would keep the middle of the old view, which takes away the lines that were being read. [paged] and
  /// [bars] must still be those of the old size.
  void resize(Size size) {
    if (size == _size) return;
    final old = _size;
    _size = size;
    if (old == null || !_hasStarted || !pdf.isLaidOut || _isResizing || size.isEmpty) return;
    final look = _held?.$1 ?? this.look(), hand = inHand?.call();
    final keeps = hand != null && (hand.fontSize > 0 || sees(hand.page, hand.area));
    _isResizing = true;
    // The viewer puts its own idea of the new place into a microtask while it lays out. This comes right after it.
    WidgetsBinding.instance.addPostFrameCallback((_) => scheduleMicrotask(() => _lookAgain(look, keeps: keeps)));
  }

  /// What is before the reader now. The keyboard is left out of it, for that comes and goes.
  Look look() {
    final seen = pdf.visibleRect, zoom = pdf.currentZoom, sheet = pdf.layout.pageLayouts[_page - 1];
    final fit = _isWhole
        ? _Fit.whole
        : (zoom / _widest - 1).abs() < 0.01
        ? _Fit.wide
        : !paged && (zoom / _tall(sheet) - 1).abs() < 0.01
        ? _Fit.tall
        : _Fit.none;
    // Zoomed in, they look at what is in the middle. Otherwise they read on from the top.
    final isClose = fit == _Fit.none && zoom > _widest;
    final clear = bars.deflateRect(Offset.zero & pdf.viewSize);
    final at = seen.topLeft + (isClose ? clear.center : clear.topCenter) / zoom - sheet.topLeft;
    return Look._(_page, Offset(at.dx / sheet.width, at.dy / sheet.height), zoom, fit, isClose: isClose);
  }

  /// How to have the same before them again, whatever size the view has by now.
  Matrix4 _seeing(Look look) {
    if (look._fit == _Fit.whole && paged) return _whole(look.page);
    final sheet = pdf.layout.pageLayouts[look.page - 1], view = pdf.viewSize;
    final zoom = switch (look._fit) {
      _Fit.wide || _Fit.whole => _widest,
      _Fit.tall => _tall(sheet),
      _Fit.none => look._isClose ? max(look._zoom, _widest) : min(look._zoom, _widest),
    };
    final clear = bars.deflateRect(Offset.zero & view);
    final spot = sheet.topLeft + Offset(look._at.dx * sheet.width, look._at.dy * sheet.height);
    final corner = spot - (look._isClose ? clear.center : clear.topCenter) / zoom;
    final left = sheet.width * zoom <= view.width ? sheet.center.dx - view.width / 2 / zoom : corner.dx;
    return _matrix(Offset(left, corner.dy), zoom);
  }

  /// Goes back to an earlier look at the pages.
  void lookBack(Look look) {
    if (!pdf.isLaidOut || look.page > pdf.layout.pageLayouts.length) return;
    unawaited(_travel(_seeing(look), look.page, Motion.morph));
  }

  /// The zoom at which the widest page fills the view. Together the pages are as wide as that one.
  double get _widest => paged
      ? _wide(pdf.layout.pageLayouts[_page - 1])
      : min(pdf.viewSize.width / pdf.layout.documentSize.width, widestFit);

  void _lookAgain(Look look, {required bool keeps}) {
    _isResizing = false;
    if (_disposed || !pdf.isLaidOut || look.page > pdf.layout.pageLayouts.length) return;
    _isResizing = true;
    _trip++;
    _target = look.page;
    _landed = null;
    pageChanged(look.page);
    void put(Matrix4 to) => pdf.value = pdf.makeMatrixInSafeRange(to, forceClamp: true);
    look._fit == _Fit.whole && paged ? pdf.value = _whole(look.page) : put(_seeing(look));
    // What someone is busy with matters more than the lines around it.
    if (inHand?.call() case final hand? when keeps && hand.page <= pdf.layout.pageLayouts.length) {
      final to = hand.fontSize > 0 ? _toType(hand) : _toShow(hand.page, hand.area);
      if (to != null) {
        put(to);
        pageChanged(_target = hand.page);
      }
    }
    _isResizing = false;
    final rest = _landed = pdf.visibleRect;
    _held = (look, rest);
    if (_jumpedTo != null) _jumpedTo = rest.center;
    // Nobody scrolled, so the bars stay as they are.
    _before = null;
    _run = 0;
    _moved();
  }

  double _along(Offset at) => _sideways ? at.dx : at.dy;
  bool get _sideways => paged && pdf.layout.effectivePrimaryAxis == Axis.horizontal;

  /// The view can move while widgets are being laid out, when nothing may be told to rebuild.
  void _tell() {
    if (SchedulerBinding.instance.schedulerPhase != SchedulerPhase.persistentCallbacks) return notifyListeners();
    WidgetsBinding.instance.addPostFrameCallback((_) => _disposed ? null : notifyListeners());
  }

  // Going somewhere -----------------------------------------------------------------------------------------------------

  /// Whether whole pages are shown, with nothing left to scroll to.
  bool get _isWhole => paged && pdf.currentZoom < pdf.coverScale * 1.01;

  /// The zoom at which [sheet] is as wide as the screen, within reason.
  double _wide(Rect sheet) => paged
      ? min(pdf.viewSize.width / (sheet.width + 2 * pdf.layout.margin), pdf.maxScale)
      : min(pdf.viewSize.width / (sheet.width + 2 * pdf.layout.margin), widestFit);

  /// The zoom at which all of [sheet] shows between the bars.
  double _tall(Rect sheet) =>
      min(_wide(sheet), (pdf.viewSize.height - covered.vertical) / (sheet.height + pdf.layout.margin));

  /// Shows the top of [page], or as far [down] it as asked. Keeps the zoom unless [fit].
  void goTo(int page, {double down = 0, bool fit = false, Duration duration = Motion.morph}) {
    if (!pdf.isLaidOut) return;
    final number = page.clamp(1, pageCount());
    if (paged && (fit || _isWhole)) return unawaited(_travel(_whole(number), number, duration, down: down));
    final sheet = pdf.layout.pageLayouts[number - 1];
    // Together the pages are as wide as the widest, so opening one doesn't make the others stick out.
    final zoom = fit ? min(pdf.viewSize.width / pdf.layout.documentSize.width, widestFit) : pdf.currentZoom;
    final corner = Offset(_left(sheet, zoom), sheet.top + down * sheet.height - (covered.top + Gap.s) / zoom);
    unawaited(_travel(_matrix(corner, zoom), number, duration, down: down));
  }

  /// In the middle if the page fits, else as far along the page as the reader is on this one.
  double _left(Rect sheet, double zoom) {
    final width = pdf.viewSize.width / zoom;
    if (sheet.width <= width || (zoom - (_here.zoom ?? 0)).abs() > 0.01) return sheet.center.dx - width / 2;
    return sheet.left + _here.at.dx * sheet.width;
  }

  Matrix4 _whole(int page) {
    // Not the middle of the slot: that ends halfway to its neighbors, and they can be narrower.
    final pages = pdf.layout.spreadBounds[pdf.layout.spreadIndexOf(page)];
    return pdf.calcMatrixFor(pages.center, zoom: pdf.coverScale);
  }

  Matrix4 _matrix(Offset corner, double zoom) =>
      pdf.calcMatrixFor(corner + pdf.viewSize.center(Offset.zero) / zoom, zoom: zoom);

  Future<void> _travel(Matrix4 to, int page, Duration duration, {double? down}) async {
    final trip = ++_trip;
    _hasStarted = true;
    _held = null;
    _target = page;
    _targetDown = down;
    _landed = null;
    _run = 0;
    _bound = to.calcPosition(pdf.viewSize);
    pageChanged(page);
    await pdf.goTo(pdf.makeMatrixInSafeRange(to, forceClamp: true), duration: duration);
    if (trip != _trip || _disposed || !pdf.isLaidOut) return;
    final rest = _landed = pdf.visibleRect, jumped = _jumpedTo != null;
    if (jumped) _jumpedTo = rest.center;
    _moved(); // It may be another page without the view having moved, as with the right one of two.
    if (jumped) notifyListeners();
  }

  /// On to the next page, or pair of pages, or [by] of them.
  void step(int by, {bool toEnd = false}) {
    if (!pdf.isLaidOut) return;
    final layout = pdf.layout, to = layout.spreadIndexOf(_page) + by;
    if (to < 0 || to >= layout.spreads.length) return;
    _jumpedTo = null; // They are reading on from here.
    final page = layout.spreads[to].firstPageNumber;
    final shown = (pdf.viewSize.height - covered.top) / pdf.currentZoom / layout.pageLayouts[page - 1].height;
    goTo(page, down: toEnd && !_isWhole ? max(0, 1 - shown) : 0, duration: Motion.quick);
  }

  /// Moves by a small step, for the arrow keys. Turns the page where there is nothing to scroll.
  void nudge(Offset by) {
    if (!pdf.isLaidOut) return;
    final sheet = pdf.layout.pageLayouts[_page - 1], wide = sheet.width * pdf.currentZoom > pdf.viewSize.width + 1;
    if (_isWhole || (by.dx != 0 && !wide)) return step((by.dx + by.dy).sign.toInt());
    if (by.dx == 0 && _isAtEnd(by.dy)) return step(by.dy.sign.toInt(), toEnd: by.dy < 0);
    _shift(by * 60);
  }

  /// Moves by [screens] full screens, keeping a little of the old one in sight.
  void turn(int screens) {
    if (!pdf.isLaidOut) return;
    if (_isWhole || _isAtEnd(screens)) return step(screens, toEnd: screens < 0);
    _shift(Offset(0, screens * (pdf.viewSize.height - covered.top) * 0.85), duration: Motion.quick);
  }

  /// Whether a page that is shown on its own has no more to show in this direction.
  bool _isAtEnd(num way) {
    if (!paged) return false;
    final sheet = pdf.layout.pageLayouts[_page - 1], seen = pdf.visibleRect, near = 2 / pdf.currentZoom;
    return way > 0 ? seen.bottom >= sheet.bottom - near : seen.top <= sheet.top + near;
  }

  /// Puts the pages higher by [height], or as far as they go. Returns how far that is.
  double rise(double height) => pdf.isLaidOut ? _shift(Offset(0, height)) : 0;

  double _shift(Offset by, {Duration duration = Duration.zero}) {
    final from = pdf.value.yZoomed;
    final to = pdf.makeMatrixInSafeRange(
      pdf.value.clone()
        ..xZoomed -= by.dx
        ..yZoomed -= by.dy,
      forceClamp: true,
    );
    pdf.goTo(to, duration: duration);
    return from - to.yZoomed;
  }

  /// Brings part of a page to where it can be read. With a [fontSize], to where it can be typed into: above a keyboard,
  /// zooming in if the text is tiny and out if it is too large to fit.
  void reveal(int page, PdfRect area, {double fontSize = 0}) => bring(InHand(page, area, fontSize: fontSize));

  /// Like [reveal], for what someone starts to be busy with.
  void bring(InHand hand) => _goIfAny(hand.page, () => _toType(hand));

  /// Brings words into the clear part of the screen, moving no more than that takes and zooming in only if they are too
  /// small to read. [area] is one line of them, or part of one.
  void show(int page, PdfRect area) => _goIfAny(page, () => _toShow(page, area));

  void _goIfAny(int page, Matrix4? Function() where) {
    if (!pdf.isLaidOut || page > pdf.layout.pageLayouts.length) return;
    if (where() case final to?) unawaited(_travel(to, page, Motion.morph));
  }

  /// Where the pages have to go for [bring], if they aren't there already.
  Matrix4? _toType(InHand hand) {
    final InHand(:page, :area, :fontSize, :toLeft, :of) = hand;
    // With a real keyboard nothing will cover the page. Then whatever can be read is best left where it is.
    if (fontSize > 0 && hasKeyboard) return _toShow(page, area, barely: true);
    final sheet = pdf.layout.pageLayouts[page - 1], view = pdf.viewSize;
    final box = area.toRectInDocument(page: pdf.pages[page - 1], pageRect: sheet);
    var zoom = pdf.currentZoom;
    if (fontSize > 0) {
      // Big enough to read and clear of the keyboard already? Then leave the page be.
      final clear = Rect.fromLTRB(0, covered.top, view.width, view.height * 0.5);
      final fits = (view.width - Gap.l * 2) / max(box.width, 1);
      // Letters may be a little smaller where the whole line fits that way.
      final least = max(12 / fontSize, min(14 / fontSize, fits)), most = fits >= least ? fits : 20 / fontSize;
      if (zoom >= least * 0.99 && zoom <= most * 1.01 && _shows(clear, box)) return null;
      zoom = min(zoom, most);
      // Leave room for what is printed beside it, but not at the price of text too small to read.
      final easy = min(17 / fontSize, view.width * 0.62 / max(box.width, 1));
      zoom = max(zoom, min(max(easy, least), 3));
    }
    // Labels usually sit to the left, so show the area at the right edge of the screen when that fits.
    final left = sheet.width * zoom <= view.width
        ? sheet.center.dx - view.width / 2 / zoom
        : toLeft
        ? min(box.left - Gap.l / zoom, sheet.right - (view.width - Gap.s) / zoom)
        : min(box.left - Gap.l / zoom, max(sheet.left - Gap.s / zoom, box.right - (view.width - Gap.xl) / zoom));
    final start = of?.toRectInDocument(page: pdf.pages[page - 1], pageRect: sheet).top ?? box.top;
    final top = (box.bottom - start) * zoom < view.height * 0.5 - covered.top - 56 ? start : box.top;
    return _matrix(Offset(left, top - (covered.top + 56) / zoom), zoom);
  }

  /// Where the pages have to go for [show], if they aren't there already. [barely] moves them no further than it takes.
  Matrix4? _toShow(int page, PdfRect area, {bool barely = false}) {
    final sheet = pdf.layout.pageLayouts[page - 1], view = pdf.viewSize;
    final box = area.toRectInDocument(page: pdf.pages[page - 1], pageRect: sheet);
    final now = pdf.currentZoom;
    final needed = min(11 / max(box.height, 0.1), view.width * 0.8 / max(box.width, 1));
    final zoom = box.height * now >= 5.5 ? now : max(now, min(needed, 4)).toDouble();
    final clear = covered.deflateRect(Offset.zero & view).deflate(Gap.l);
    if (zoom == now && _shows(clear, box)) return null;
    if (zoom == now && _isWhole) return _whole(page);
    final left = sheet.width * zoom <= view.width
        ? sheet.center.dx - view.width / 2 / zoom
        : (box.center.dx - view.width / 2 / zoom).clamp(
            sheet.left - Gap.s / zoom,
            sheet.right - (view.width - Gap.s) / zoom,
          );
    if (barely && zoom == now && box.height * zoom < clear.height - Gap.xxl * 2) {
      final seen = pdf.visibleRect, up = seen.top + (clear.top + Gap.xxl) / zoom;
      final down = seen.top + (clear.bottom - Gap.xxl) / zoom;
      final by = box.top < up ? box.top - up : max(0.0, box.bottom - down);
      return _matrix(Offset(sheet.width * zoom <= view.width ? seen.left : left, seen.top + by), zoom);
    }
    final top = box.center.dy - (clear.top + clear.height / 3) / zoom;
    return _matrix(Offset(left, top), zoom);
  }

  /// Follows a cursor that runs off the screen while someone types. [caret] is where it is in the viewer.
  void keepUp(Rect caret) {
    // On the way somewhere already, or about to be put where it belongs in a view of another size.
    if (!pdf.isLaidOut || _landed == null || _isResizing) return;
    final clear = covered.deflateRect(Offset.zero & pdf.viewSize).deflate(Gap.s);
    final by = Offset(
      // Far enough for a few more words, or every letter would move the page.
      caret.right > clear.right
          ? caret.right - clear.left - clear.width * 0.6
          : caret.left < clear.left
          ? caret.left - clear.left - clear.width * 0.15
          : 0,
      caret.bottom > clear.bottom
          ? caret.bottom - clear.bottom
          : caret.top < clear.top
          ? caret.top - clear.top
          : 0,
    );
    if (by != Offset.zero) _shift(by, duration: Motion.quick);
  }

  /// Whether any of [area] is in the clear part of the screen.
  bool sees(int page, PdfRect area) {
    if (!pdf.isLaidOut || page > pdf.layout.pageLayouts.length) return true;
    final box = area.toRectInDocument(page: pdf.pages[page - 1], pageRect: pdf.layout.pageLayouts[page - 1]);
    final spot = Rect.fromPoints(pdf.documentToLocal(box.topLeft), pdf.documentToLocal(box.bottomRight));
    return covered.deflateRect(Offset.zero & pdf.viewSize).overlaps(spot);
  }

  bool _shows(Rect clear, Rect box) =>
      clear.contains(pdf.documentToLocal(box.topLeft)) && clear.contains(pdf.documentToLocal(box.bottomRight));

  // Zoom ----------------------------------------------------------------------------------------------------------------

  /// The size of the page on the screen, where 1 is about as large as on paper.
  double get scale {
    if (!pdf.isLaidOut || _page > pdf.pages.length) return 1;
    return pdf.layout.pageLayouts[_page - 1].width * pdf.currentZoom / pdf.pages[_page - 1].width * 72 / 96;
  }

  /// Stops on the way in and out, the same as in browsers.
  static const _stops = [.25, .33, .5, .67, .75, .8, .9, 1.0, 1.1, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0, 4.0, 5.0, 6.0, 8.0];

  /// One step in or out around the middle of the view.
  void zoom(int step) {
    if (!pdf.isLaidOut) return;
    final now = scale;
    final next = step > 0
        ? _stops.firstWhere((s) => s > now * 1.02, orElse: () => now)
        : _stops.lastWhere((s) => s < now * 0.98, orElse: () => now);
    if (next != now) unawaited(pdf.setZoom(pdf.centerPosition, pdf.currentZoom * next / now));
  }

  /// Makes the page as wide as the screen, or shows [whole] pages. Stays at the same spot in the text.
  void fit({bool whole = false}) {
    if (!pdf.isLaidOut) return;
    if (paged && whole) return goTo(_page, fit: true);
    final sheet = pdf.layout.pageLayouts[_page - 1];
    _zoomTo(whole ? _tall(sheet) : _wide(sheet), whole: whole);
  }

  /// Shows the page as large as it is on paper.
  void actualSize() {
    if (pdf.isLaidOut) _zoomTo(pdf.currentZoom / scale);
  }

  void _zoomTo(double zoom, {bool whole = false}) {
    final sheet = pdf.layout.pageLayouts[_page - 1];
    final top = whole ? sheet.top : sheet.top + _here.at.dy * sheet.height;
    final corner = Offset(sheet.center.dx - pdf.viewSize.width / 2 / zoom, top - covered.top / zoom);
    unawaited(_travel(_matrix(corner, zoom), _page, Motion.morph));
  }

  /// Zooms in on the column of text at [at], in the document's own layout, or back out again.
  Future<void> zoomAt(Offset at) async {
    if (!pdf.isLaidOut) return;
    final page = pdf.layout.pageLayouts.indexWhere((r) => r.contains(at)) + 1;
    if (page == 0) return;
    final sheet = pdf.layout.pageLayouts[page - 1], view = pdf.viewSize, now = pdf.currentZoom;
    final home = paged ? pdf.coverScale : _wide(sheet);
    if (now > home * 1.1) {
      if (paged) return goTo(page, fit: true);
      final top = at.dy - (pdf.documentToLocal(at).dy) / home;
      return unawaited(
        _travel(_matrix(Offset(sheet.center.dx - view.width / 2 / home, top), home), page, Motion.morph),
      );
    }
    final text = await pdf.pages[page - 1].loadStructuredText();
    if (_disposed || !pdf.isLaidOut) return;
    final scale = sheet.width / pdf.pages[page - 1].width;
    final point = (at - sheet.topLeft).toPdfPoint(page: pdf.pages[page - 1], scaledPageSize: sheet.size);
    final column = columnAt(text.fragments.map((f) => f.bounds), point);
    final box = column?.toRectInDocument(page: pdf.pages[page - 1], pageRect: sheet);
    var zoom = box == null ? 0.0 : (view.width - 2 * Gap.l) / box.width;
    // Nothing to gain from a column as wide as the page: go to where two steps in would.
    if (zoom < now * 1.2) zoom = now * 2;
    zoom = min(zoom, 4 / scale);
    final middle = box != null && box.width * zoom <= view.width ? box.center.dx : at.dx;
    final corner = Offset(middle - view.width / 2 / zoom, at.dy - view.height / 2 / zoom);
    unawaited(_travel(_matrix(corner, zoom), page, Motion.morph));
  }

  // The way back --------------------------------------------------------------------------------------------------------

  final _trail = <Look>[];

  /// The middle of the view after the last jump, in the document, for as long as the reader stays near it.
  Offset? _jumpedTo;

  /// Where the latest trip leads: the middle of the view when it is over.
  Offset _bound = Offset.zero;

  bool get canGoBack => _trail.isNotEmpty;

  /// Where the reader jumped from, for as long as they are still looking at where they landed.
  Look? get cameFrom => _jumpedTo == null ? null : _trail.lastOrNull;

  /// Goes somewhere and remembers how to get back. False if that turned out to be about where they were.
  bool jump(VoidCallback go) {
    if (!pdf.isLaidOut) return false;
    final from = look(), trip = _trip, start = pdf.visibleRect.center;
    go();
    if (trip == _trip || (_bound - start).distance * pdf.currentZoom < pdf.viewSize.height / 2) return false;
    _leave(from, _bound);
    return true;
  }

  /// Remembers [from] after a trip that wasn't one jump, such as dragging the page number.
  void leftFrom(Look from) {
    if (!pdf.isLaidOut || from.page == _page) return;
    _leave(from, pdf.visibleRect.center);
    notifyListeners();
  }

  void _leave(Look from, Offset landing) {
    _jumpedTo = landing;
    _trail.add(from);
    if (_trail.length > 50) _trail.removeAt(0);
  }

  /// The reader has settled where they are, so the way back need not be offered any longer.
  void settle() => _jumpedTo = null;

  /// Pages moved, so the way back leads nowhere now.
  void forget() {
    _trail.clear();
    settle();
  }

  void goBack() {
    if (_trail.isEmpty || !pdf.isLaidOut) return;
    final to = _trail.removeLast();
    _jumpedTo = null;
    // Back to what they were doing, for which they need the bars.
    onRead?.call(onward: false);
    _isWhole ? goTo(to.page) : lookBack(to);
    notifyListeners();
  }

  /// Where a link or a chapter leads.
  void follow(PdfDest? dest) {
    if (dest == null || dest.pageNumber < 1 || dest.pageNumber > pageCount()) return;
    jump(() => goTo(dest.pageNumber, down: downOf(dest, pdf.pages[dest.pageNumber - 1])));
  }

  /// How far down its page [dest] points, from 0 to 1.
  static double downOf(PdfDest dest, PdfPage page) {
    final p = dest.params ?? const [];
    double? at(int i) => i < p.length ? p[i] : null;
    final top = switch (dest.command) {
      PdfDestCommand.xyz => at(1),
      PdfDestCommand.fitH || PdfDestCommand.fitBH => at(0),
      PdfDestCommand.fitR => at(3),
      _ => null,
    };
    if (top == null) return 0;
    final left = dest.command == PdfDestCommand.xyz ? at(0) ?? 0 : 0.0;
    final spot = PdfPoint(left, top).toOffsetInDocument(page: page, pageRect: Offset.zero & page.size);
    // Some documents write a huge number to mean the top.
    return (spot.dy / page.height).clamp(0, 1).toDouble();
  }

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    pdf.removeListener(_moved);
    super.dispose();
  }
}

/// The column of text that [at] is in or next to: the line there, and those above and below that line up with it.
/// [words] come in the order they are read.
PdfRect? columnAt(Iterable<PdfRect> words, PdfPoint at) {
  final lines = <PdfRect>[];
  for (final r in words) {
    if (r.width <= 0 || r.height <= 0) continue;
    final last = lines.lastOrNull;
    final goesOn =
        last != null &&
        min(r.top, last.top) - max(r.bottom, last.bottom) > min(r.height, last.height) * 0.5 &&
        r.left - last.right < max(r.height, last.height) * 1.2 &&
        r.right > last.right;
    goesOn ? lines.last = last.merge(r) : lines.add(r);
  }
  lines.sort((a, b) => b.top.compareTo(a.top));
  double away(PdfRect r) =>
      max(0, max(r.left - at.x, at.x - r.right)) + 2 * max(0, max(r.bottom - at.y, at.y - r.top)).toDouble();
  if (lines.isEmpty) return null;
  final start = lines.reduce((a, b) => away(b) < away(a) ? b : a);
  if (away(start) > 60) return null;
  var column = start;
  bool joins(PdfRect r) =>
      min(r.right, column.right) - max(r.left, column.left) > min(r.width, column.width) * 0.5 &&
      r.bottom - column.top < start.height * 2 &&
      column.bottom - r.top < start.height * 2;
  for (var grew = true; grew;) {
    grew = false;
    lines.removeWhere((r) {
      if (!joins(r)) return false;
      column = column.merge(r);
      return grew = true;
    });
  }
  return column;
}
