import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart' hide PdfPoint, PdfRect;

import '../../core/services.dart';
import '../../core/settings.dart';
import '../../ui/feedback.dart';
import '../../ui/sheet.dart';
import '../../ui/tokens.dart';
import '../../engine/engine.dart' show FieldType, PdfRect;
import '../document/session.dart';
import '../edit/edit_model.dart';
import '../fill/fill_model.dart';
import '../markup/markup_model.dart';
import '../redact/redact_dock.dart';
import '../redact/redact_model.dart';
import 'page_spot.dart';

/// What the dock is offering.
enum ViewerMode { read, markup, fill, edit, redact }

/// What the screen around the page is doing. The document itself lives in [DocumentSession].
class ViewerModel extends ChangeNotifier {
  ViewerModel(this.services, this.session, {required int startPage})
    : _page = startPage.clamp(1, max(1, session.pageCount)) {
    session.addListener(_sessionChanged);
    services.settings.addListener(_settingsChanged);
    searcher = PdfTextSearcher(pdf)..addListener(notifyListeners);
    markup.addListener(_typingChanged);
    form.addListener(notifyListeners);
    redact.addListener(notifyListeners);
    edit.addListener(_typingChanged);
    _keepAwake();
  }

  final Services services;
  final DocumentSession session;
  final PdfViewerController pdf = PdfViewerController();
  late final PdfTextSearcher searcher;
  late final MarkupModel markup = MarkupModel(session, services.settings, pdf);
  late final FillModel form = FillModel(session, pdf, reveal: reveal, onError: (e) => markup.onError?.call(e));
  late final RedactModel redact = RedactModel(session, markup, pdf);
  late final EditModel edit = EditModel(
    session,
    pdf,
    onError: (e) => markup.onError?.call(e),
    onNote: (note) => onNote?.call(note),
  );

  /// Tells the reader something worth knowing.
  void Function(String note)? onNote;
  bool _disposed = false;

  Settings get settings => services.settings;

  // Place -------------------------------------------------------------------------------------------------------------

  int _page;
  int get page => _page;

  void pageChanged(int? number) {
    if (number == null || number == _page || _disposed) return;
    _page = number;
    _placeTimer?.cancel();
    _placeTimer = Timer(const Duration(seconds: 1), rememberPlace);
    notifyListeners();
  }

  Timer? _placeTimer;
  void rememberPlace() {
    final page = _page, count = session.pageCount;
    services.library.update(session.source, (e) => e.copyWith(page: page, pageCount: count));
  }

  /// Height of the bar the pages scroll beneath. Set by the canvas.
  double topInset = 0;

  void goTo(int page, {bool fit = false, Duration duration = Motion.morph}) {
    if (!pdf.isLaidOut) return;
    final number = page.clamp(1, session.pageCount);
    if (_layout != PageLayout.scroll) {
      pdf.goToPage(pageNumber: number, anchor: fit ? PdfPageAnchor.all : null, duration: duration);
      return;
    }
    final rect = pdf.layout.pageLayouts[number - 1], view = pdf.viewSize;
    final zoom = fit ? min(view.width / pdf.layout.documentSize.width, widestFit) : pdf.currentZoom;
    pdf.goToPosition(
      documentOffset: Offset(rect.center.dx - view.width / 2 / zoom, rect.top - (topInset + Gap.s) / zoom),
      zoom: zoom,
      duration: duration,
    );
  }

  /// Moves by a number of small steps, for the arrow keys. Pages shown whole are turned instead.
  void scroll({int down = 0, int right = 0}) {
    if (!pdf.isLaidOut) return;
    if (_showsWholePages) return goTo(_page + (down + right).sign);
    _shift(Offset(right * 60, down * 60));
  }

  /// Moves by [screens] full screens, keeping a little of the old one in sight.
  void turn(int screens) {
    if (!pdf.isLaidOut) return;
    if (_showsWholePages) return goTo(_page + screens);
    _shift(Offset(0, screens * (pdf.viewSize.height - topInset) * 0.85), duration: Motion.quick);
  }

  /// Zooms in or out one step around the middle of the view.
  void zoom(int step) {
    if (pdf.isLaidOut) step > 0 ? pdf.zoomUp() : pdf.zoomDown();
  }

  bool get _showsWholePages => _layout != PageLayout.scroll && pdf.currentZoom < pdf.minScale * 1.01;

  void _shift(Offset by, {Duration duration = Duration.zero}) {
    final to = pdf.value.clone()
      ..xZoomed -= by.dx
      ..yZoomed -= by.dy;
    pdf.goTo(pdf.makeMatrixInSafeRange(to, forceClamp: true), duration: duration);
  }

  /// Brings part of a page to where it can be read and typed into above a keyboard, zooming in if the text is tiny.
  /// With [toLeft] the area goes to the left edge of the screen, to leave room for lines to grow.
  void reveal(int page, PdfRect area, {double fontSize = 0, bool toLeft = false}) {
    if (!pdf.isLaidOut || page > pdf.layout.pageLayouts.length) return;
    final sheet = pdf.layout.pageLayouts[page - 1], view = pdf.viewSize;
    final box = area.toRectInDocument(page: pdf.pages[page - 1], pageRect: sheet);
    var zoom = pdf.currentZoom;
    if (fontSize > 0) {
      // Big enough to read and clear of the keyboard already? Then leave the page be.
      final now = Rect.fromPoints(pdf.documentToLocal(box.topLeft), pdf.documentToLocal(box.bottomRight));
      final clear = Rect.fromLTRB(0, topInset, view.width, view.height * 0.5);
      if (fontSize * zoom >= 11 && clear.contains(now.topLeft) && clear.contains(now.bottomRight)) return;
      final readable = min(15 / fontSize, view.width * 0.7 / max(box.width, 1));
      zoom = max(zoom, min(readable, 3));
    }
    final top = _layout == PageLayout.scroll ? topInset : 0;
    // Labels usually sit to the left, so show the area at the right edge of the screen when that fits.
    final left = sheet.width * zoom <= view.width
        ? sheet.center.dx - view.width / 2 / zoom
        : toLeft
        ? min(box.left - Gap.l / zoom, sheet.right - (view.width - Gap.s) / zoom)
        : min(box.left - Gap.l / zoom, max(sheet.left - Gap.s / zoom, box.right - (view.width - Gap.xl) / zoom));
    pdf.goToPosition(documentOffset: Offset(left, box.top - (top + 56) / zoom), zoom: zoom, duration: Motion.morph);
  }

  /// Pages stop growing with the window past this zoom.
  static const widestFit = 1.6;

  /// Where the reader was before the document was swapped for another version of itself.
  Matrix4? _resumeAt;
  int _generation = 0;

  /// Takes a picture of the pages as they look right now, with or without what is drawn over them. Set by the canvas.
  ui.Image? Function({bool overlays})? takeLook;

  /// How things looked just before the document was swapped, to cover the moment the new one takes to draw.
  final veil = ValueNotifier<ui.Image?>(null);
  Timer? _veilTimer;

  void _setVeil(ui.Image? look) {
    final old = veil.value;
    veil.value = look;
    // It is still fading away for a moment.
    if (old != null) Timer(const Duration(milliseconds: 600), old.dispose);
  }

  /// Shows the new version once it has been drawn, or has taken too long.
  void _liftVeil({bool late = false}) {
    if (!late &&
        const {PdfVisibleRenderState.pending, PdfVisibleRenderState.detached}.contains(pdf.visibleRenderState.value)) {
      return;
    }
    pdf.visibleRenderState.removeListener(_liftVeil);
    _veilTimer?.cancel();
    _setVeil(null);
    if (_returnTo case final before? when pdf.isLaidOut) unawaited(pdf.goTo(before, duration: Motion.morph));
    _returnTo = null;
  }

  /// Shows [page], fitted, once the version of the document that just replaced the old one is ready.
  void startAfreshAt(int page) {
    _resumeAt = null;
    _setVeil(null);
    _page = page.clamp(1, session.pageCount);
  }

  void ready() {
    final at = _resumeAt;
    _resumeAt = null;
    at != null ? pdf.value = at : goTo(_page, fit: true, duration: Duration.zero);
    pdf.visibleRenderState.addListener(_liftVeil);
    _veilTimer?.cancel();
    _veilTimer = Timer(const Duration(seconds: 2), () => _liftVeil(late: true));
    if (session.document.pages.isNotEmpty) unawaited(_makeCover());
    // A search goes on in the new document. Without the reset, the same words would not be looked for again.
    if (searcher.pattern case final words? when _searching) {
      searcher
        ..resetTextSearch()
        ..startTextSearch(words, startPageNumber: _page);
    }
  }

  late PageLayout _layout = settings.layout;
  void _settingsChanged() {
    _keepAwake();
    if (settings.layout == _layout) return;
    _layout = settings.layout;
    final page = _page;
    // The viewer lays pages out on the next frame; fit the page to its new surroundings after that.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_disposed) goTo(page, fit: true, duration: Duration.zero);
      }),
    );
    WidgetsBinding.instance.scheduleFrame();
  }

  (Matrix4 before, Object id)? _typingView;

  /// Where to go back to once the document that is being swapped in has been drawn.
  Matrix4? _returnTo;

  /// Leans in while text is typed onto the page, then goes back to how things were.
  void _typingChanged() {
    final mark = markup.typing, words = edit.typing;
    final Object? id = mark?.id ?? words;
    if (id != null && _typingView?.$2 != id && pdf.isLaidOut) {
      _typingView = (_typingView?.$1 ?? pdf.value.clone(), id);
      if (mark != null) reveal(mark.page, mark.rect, fontSize: mark.fontSize);
      if (words != null) reveal(words.page, words.area, fontSize: words.look.size, toLeft: true);
    } else if (id == null && _typingView != null) {
      final before = _typingView!.$1;
      _typingView = null;
      if (_resumeAt != null) {
        _returnTo = before;
      } else if (pdf.isLaidOut) {
        unawaited(pdf.goTo(before, duration: Motion.morph));
      }
    }
    notifyListeners();
  }

  void _sessionChanged() {
    if (session.generation != _generation) {
      _generation = session.generation;
      if (pdf.isLaidOut) {
        _resumeAt = pdf.value.clone();
        _setVeil(takeLook?.call(overlays: true));
      }
      _selection = const [];
      if (_page > session.pageCount) _page = session.pageCount;
    }
    notifyListeners();
  }

  // Bars and panels ---------------------------------------------------------------------------------------------------

  bool _chrome = true;

  /// Whether the bars are showing.
  bool get chrome => _chrome || !isAtRest;

  void toggleChrome() {
    _chrome = !_chrome;
    notifyListeners();
  }

  ViewerMode _mode = ViewerMode.read;
  ViewerMode get mode => _mode;

  void enter(ViewerMode mode) {
    markup.take(null);
    form.leave();
    if (_mode == ViewerMode.edit && mode != ViewerMode.edit) edit.leave();
    unawaited(clearSelection());
    if (_searching) endSearch();
    _mode = mode;
    notifyListeners();
  }

  bool _searching = false;
  bool get searching => _searching;

  void startSearch() {
    _searching = true;
    notifyListeners();
  }

  void endSearch() {
    _searching = false;
    searcher.resetTextSearch();
    notifyListeners();
  }

  bool _panel = false;

  /// The side panel on wide screens.
  bool get panel => _panel;
  void togglePanel() {
    _panel = !_panel;
    notifyListeners();
  }

  /// True when back should leave the document rather than close something.
  bool get isAtRest =>
      !_searching && _selection.isEmpty && markup.isIdle && form.current == null && _mode == ViewerMode.read;

  /// Whether keys belong to a text field right now.
  bool get isTyping =>
      _searching || markup.typing != null || edit.typing != null || form.current?.type == FieldType.text;

  /// Closes the most recent thing. False if there was nothing to close.
  bool stepBack() {
    if (_selection.isNotEmpty) {
      clearSelection();
      return true;
    }
    if (_searching) {
      endSearch();
      return true;
    }
    if (form.current != null) {
      form.leave();
      return true;
    }
    if (markup.stepBack() || edit.stepBack()) return true;
    if (_mode != ViewerMode.read) {
      enter(ViewerMode.read);
      return true;
    }
    return false;
  }

  // Selected text -----------------------------------------------------------------------------------------------------

  List<PdfPageTextRange> _selection = const [];
  List<PdfPageTextRange> get selection => _selection;

  Future<void> selectionChanged(PdfTextSelection selection) async {
    final ranges = selection.hasSelectedText ? await selection.getSelectedTextRanges() : const <PdfPageTextRange>[];
    if (_disposed || (ranges.isEmpty && _selection.isEmpty)) return;
    _selection = [
      for (final r in ranges)
        if (r.end > r.start) r,
    ];
    notifyListeners();
  }

  String get selectedText => _selection.map((r) => r.text).join('\n');

  Future<void> copySelection(BuildContext context) async {
    await Clipboard.setData(ClipboardData(text: selectedText));
    await clearSelection();
    if (context.mounted) say(context, 'Copied');
  }

  Future<void> clearSelection() async {
    _selection = const [];
    notifyListeners();
    if (pdf.isLaidOut) await pdf.textSelectionDelegate.clearTextSelection();
  }

  // Bookmarks ---------------------------------------------------------------------------------------------------------

  List<int> get bookmarks => services.library.find(session.source)?.bookmarks ?? const [];
  bool get isBookmarked => bookmarks.contains(_page);

  void toggleBookmark([int? page]) {
    final p = page ?? _page;
    services.library.update(
      session.source,
      (e) => e.copyWith(
        bookmarks: e.bookmarks.contains(p) ? ([...e.bookmarks]..remove(p)) : ([...e.bookmarks, p]..sort()),
      ),
    );
    notifyListeners();
  }

  // Saving and sending ------------------------------------------------------------------------------------------------

  /// Turns marks and form answers into plain page content that can't be changed.
  Future<void> flatten(BuildContext context) async {
    if (!await finishTyping() || !context.mounted) return;
    markup.select(null);
    final done = await attemptSlowly(context, 'Flattening', () async {
      await session.edit('Flatten', session.engine.flatten);
      return true;
    });
    if (done != null && context.mounted) say(context, 'Flattened. Undo brings everything back.');
  }

  /// Puts down anything half typed, so it counts as part of the document. False if that didn't work, in which case it
  /// is still on screen and the reader has been told why.
  Future<bool> finishTyping() async {
    await markup.finishText();
    await form.commit();
    await edit.finishTyping();
    return edit.typing == null;
  }

  /// Call before the document goes anywhere. Finishes what's half done, and makes sure nobody mistakes boxes that were
  /// only marked for text that is gone. False means stop.
  Future<bool> _readyToSend(BuildContext context) async {
    if (!await finishTyping() || !context.mounted) return false;
    final boxes = redact.spots.length;
    if (boxes == 0) return true;
    final now = await showChoices<bool>(
      context,
      title: boxes == 1 ? 'One box is not redacted yet' : '$boxes boxes are not redacted yet',
      choices: const [
        SheetChoice(true, Icons.verified_outlined, 'Redact first', detail: 'Removes what is under them for good'),
        SheetChoice(
          false,
          Icons.warning_amber_rounded,
          'Carry on without redacting',
          detail: 'Everything under the boxes stays in the file',
        ),
      ],
    );
    if (now == null || !context.mounted) return false;
    if (!now) return true;
    // Stop there: the result has things to read, and offers to save.
    await applyRedactions(context, this);
    return false;
  }

  /// Saves over the original, or asks where to if we can't. False if nothing was saved.
  Future<bool> save(BuildContext context) async {
    if (!await _readyToSend(context) || !context.mounted) return false;
    if (!session.source.canWrite) return _saveElsewhere(context);
    final ok = await attemptSlowly(context, 'Saving', () async {
      await session.save();
      return true;
    });
    if (ok == null) return false;
    _noteLock();
    if (context.mounted) say(context, 'Saved');
    return true;
  }

  /// Undoes the last thing done, counting whatever is half typed as done.
  Future<void> undo() async {
    if (await finishTyping()) await session.undo();
  }

  Future<bool> saveCopy(BuildContext context) async =>
      await _readyToSend(context) && context.mounted && await _saveElsewhere(context);

  Future<bool> _saveElsewhere(BuildContext context) async {
    final before = services.library.find(session.source);
    final ok = await attempt(context, session.saveAs);
    if (ok != true) return false;
    if (before != null) {
      services.library.put(before.copyWith(source: session.source, openedAt: DateTime.now(), page: _page));
    }
    _noteLock();
    if (context.mounted) say(context, 'Saved as "${session.source.name}"');
    notifyListeners();
    return true;
  }

  Future<void> share(BuildContext context) async {
    if (!await _readyToSend(context) || !context.mounted) return;
    final path = await attemptSlowly(context, 'Getting it ready', session.export);
    if (path != null && context.mounted) {
      await attempt(context, () => services.files.share(path, name: _pdfName));
    }
  }

  Future<void> print(BuildContext context) async {
    if (!await _readyToSend(context) || !context.mounted) return;
    final path = await attemptSlowly(context, 'Getting it ready', () => session.export(unlocked: true));
    if (path != null && context.mounted) {
      await attempt(context, () => services.files.print(path, name: _pdfName));
    }
  }

  String get _pdfName =>
      session.source.name.toLowerCase().endsWith('.pdf') ? session.source.name : '${session.source.name}.pdf';

  // Housekeeping ------------------------------------------------------------------------------------------------------

  void _keepAwake() {
    if (Platform.isAndroid) {
      const MethodChannel('app.paddlefish/files').invokeMethod<void>('keepAwake', !_disposed && settings.keepAwake);
    }
  }

  /// Tells the library whether the file as just saved needs a password, and draws its new cover if not.
  void _noteLock() {
    final library = services.library, entry = library.find(session.source);
    if (entry != null && entry.locked != session.isLocked) {
      library.put(entry.copyWith(locked: session.isLocked));
      final cover = library.cover(entry);
      if (session.isLocked && cover.existsSync()) cover.deleteSync();
    }
    unawaited(_makeCover(fresh: true));
  }

  /// Draws the first page for the library. Locked documents never get one.
  Future<void> _makeCover({bool fresh = false}) async {
    final library = services.library, entry = library.find(session.source);
    if (entry == null || entry.locked || (!fresh && library.cover(entry).existsSync())) return;
    final page = session.document.pages.first;
    const width = 420.0;
    final image = await page.render(
      fullWidth: width,
      fullHeight: width * page.height / page.width,
      backgroundColor: 0xFFFFFFFF,
    );
    if (image == null) return;
    final picture = await image.createImage();
    image.dispose();
    final png = await picture.toByteData(format: ui.ImageByteFormat.png);
    picture.dispose();
    if (png != null) library.saveCover(entry, png.buffer.asUint8List());
  }

  @override
  void dispose() {
    _disposed = true;
    _placeTimer?.cancel();
    final library = services.library, source = session.source, page = _page, count = session.pageCount;
    // The library page listens to this, and nothing may rebuild while widgets are being taken down.
    scheduleMicrotask(() => library.update(source, (e) => e.copyWith(page: page, pageCount: count)));
    session.removeListener(_sessionChanged);
    settings.removeListener(_settingsChanged);
    _keepAwake();
    searcher.dispose();
    markup.dispose();
    form.dispose();
    redact.dispose();
    edit.dispose();
    _veilTimer?.cancel();
    _setVeil(null);
    veil.dispose();
    session.dispose();
    super.dispose();
  }
}

class ViewerScope extends InheritedNotifier<ViewerModel> {
  const ViewerScope({super.key, required ViewerModel viewer, required super.child}) : super(notifier: viewer);
}

extension ViewerOf on BuildContext {
  /// The open document's viewer. Rebuilds the caller when it changes.
  ViewerModel get viewer => dependOnInheritedWidgetOfExactType<ViewerScope>()!.notifier!;
}
