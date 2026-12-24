import 'dart:async';
import 'dart:math';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:collection/collection.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart' hide PdfPoint, PdfRect;

import '../../core/services.dart';
import '../../core/files.dart';
import '../../core/library.dart';
import '../../core/settings.dart';
import '../../engine/engine.dart';
import '../../ui/feedback.dart';
import '../../ui/sheet.dart';
import '../document/session.dart';
import '../edit/edit_model.dart';
import '../edit/paper_color.dart';
import '../fill/fill_model.dart';
import '../markup/comment_sheet.dart';
import '../library/covers.dart';
import '../markup/markup_model.dart';
import '../markup/text_lines.dart';
import '../markup/tools.dart';
import '../redact/redact_dock.dart';
import '../redact/redact_model.dart';
import '../scan/page_reader.dart';
import 'night.dart' as night;
import 'page_moves.dart';
import 'page_spot.dart';
import 'pick_frame.dart';
import 'search_model.dart';

/// The parts of the contents.
enum ContentsTab {
  chapters('Chapters'),
  pages('Pages'),
  bookmarks('Bookmarks'),
  marks('Marks');

  const ContentsTab(this.label);
  final String label;
}

/// A line in the table of contents: how deep it is, and the page and how far down it leads.
typedef ChapterRow = ({PdfOutlineNode node, int depth, int? page, double down});

String chapterTitle(PdfOutlineNode node) => node.title.trim().isEmpty ? 'Untitled' : node.title.trim();

/// What the dock is offering.
enum ViewerMode { read, markup, fill, edit, redact }

/// What the screen around the page is doing. The document itself lives in [DocumentSession].
class ViewerModel extends ChangeNotifier {
  ViewerModel(this.services, this.session, {required this._start}) {
    session.addListener(_sessionChanged);
    services.settings.addListener(_settingsChanged);
    moves
      ..onRead = _read
      ..inHand = (() => _inHand)
      ..addListener(_moved);
    search.addListener(notifyListeners);
    markup
      ..onCover = _noteCover
      ..addListener(_typingChanged);
    form.addListener(notifyListeners);
    redact.addListener(notifyListeners);
    reader.addListener(notifyListeners);
    edit.addListener(_typingChanged);
    _keepAwake();
    _lookAtPaper();
    _readSoon();
  }

  final Services services;
  final DocumentSession session;
  final PdfViewerController pdf = PdfViewerController();
  final Place _start;
  late final PageMoves moves = PageMoves(
    pdf,
    start: _start.page <= session.pageCount ? _start : const Place(1),
    pageCount: () => session.pageCount,
  );
  late final SearchModel search = SearchModel(pdf, moves);
  late final MarkupModel markup = MarkupModel(session, services.settings, pdf);
  late final FillModel form = FillModel(session, pdf, moves, onError: (e) => markup.onError?.call(e));
  late final PageReader reader = PageReader(services, session);
  late final RedactModel redact = RedactModel(session, markup, pdf, reader, onError: (e) => markup.onError?.call(e));
  late final EditModel edit = EditModel(
    session,
    pdf,
    reader,
    onError: (e) => markup.onError?.call(e),
    onNote: (note) => onNote?.call(note),
  );

  /// On the dock and on the pages, so that whatever is being worked on can keep clear of the dock.
  final dock = GlobalKey(), desk = GlobalKey();
  final lift = Lift();

  /// Tells the reader something worth knowing.
  void Function(String note)? onNote;

  /// Opens another document in place of this one. Asks for one if none is given.
  void Function([DocumentSource? source])? onOpenAnother;

  /// Closes the document, whatever is going on in it.
  VoidCallback? onClose;
  bool _disposed = false;

  Settings get settings => services.settings;

  // Place -------------------------------------------------------------------------------------------------------------

  int get page => moves.page;
  int _noted = 0;

  void _moved() {
    if (_noted != page) {
      _noted = page;
      _placeTimer?.cancel();
      _placeTimer = Timer(const Duration(seconds: 1), rememberPlace);
      _readSoon();
    }
    notifyListeners();
  }

  Timer? _readTimer;
  bool _hasFailedToRead = false;

  /// Whether the tool in hand marks words, such as the highlighter.
  bool _marksWords = false;

  /// Reads the page if it is a scan and its words are about to be of use, or sees to it that those it has are in place.
  /// Waits for the reader to stay on it.
  void _readSoon() {
    _readTimer?.cancel();
    final needsWords = _mode == ViewerMode.edit || _mode == ViewerMode.redact || _marksWords;
    _readTimer = Timer(const Duration(milliseconds: 300), () async {
      // Not while there is something in hand, as it would slip out of it.
      final isBusy = _selection.isNotEmpty || markup.draft.value != null || markup.typing != null;
      if (isBusy || form.current != null) return _readSoon();
      try {
        await (needsWords ? reader.read(page) : reader.settle([page]));
      } catch (e) {
        if (!needsWords) return debugPrint('$e');
        if (!_hasFailedToRead) markup.onError?.call(e);
        _hasFailedToRead = true;
      }
    });
  }

  Timer? _placeTimer;
  void rememberPlace() {
    final here = moves.here, count = session.pageCount;
    services.library.update(session.source, (e) => e.copyWith(page: here.page, down: here.at.dy, pageCount: count));
  }

  /// Where the reader was before the document was swapped for another version of itself.
  Matrix4? _resumeAt;
  int _generation = 0;
  int _arrangement = 0;

  /// Done once the version of the document that is being swapped in is the one on the desk.
  Completer<void>? _swap;

  /// Takes a picture of the pages as they look right now, with or without what is drawn over them. Set by the canvas.
  ui.Image? Function({bool overlays})? takeLook;

  /// Hands the turn of a wheel to the pages from something that lies over them.
  void Function(PointerEvent event) passOn = (_) {};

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
    if (_returnTo case final before?) moves.lookBack(before);
    _returnTo = null;
  }

  /// Shows [page], fitted, once the version of the document that just replaced the old one is ready.
  void startAfreshAt(int page) {
    _resumeAt = null;
    _setVeil(null);
    moves.startAt(page.clamp(1, session.pageCount));
  }

  void ready() {
    final at = _resumeAt;
    _resumeAt = null;
    if (at != null) {
      moves.resume(at);
    } else {
      moves.goTo(page, down: moves.here.at.dy.clamp(0, 1), fit: true, duration: Duration.zero);
    }
    pdf.visibleRenderState.addListener(_liftVeil);
    _veilTimer?.cancel();
    _veilTimer = Timer(const Duration(seconds: 2), () => _liftVeil(late: true));
    if (session.document.pages.isNotEmpty) unawaited(_makeCover());
    search.lookAgain();
    unawaited(_readChapters());
    _swap?.complete();
    _swap = null;
  }

  /// Whether the pages are pictures of paper, which take another way to darken. Unknown until Night asks for it.
  bool? isPaperPictured;

  Future<void> _lookAtPaper() async {
    if (settings.tone != PageTone.night) return;
    var pictured = false;
    try {
      pictured = await night.isPaperPictured(session.document);
    } on Object {
      // The viewer itself says so when a page can't be drawn.
    }
    if (_disposed || pictured == isPaperPictured) return;
    isPaperPictured = pictured;
    notifyListeners();
  }

  late PageLayout _layout = settings.layout;
  void _settingsChanged() {
    _keepAwake();
    if (isPaperPictured == null) _lookAtPaper();
    if (settings.layout == _layout) return;
    _layout = settings.layout;
    final here = moves.here;
    // The viewer lays pages out on the next frame; fit the page to its new surroundings after that.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_disposed) moves.goTo(here.page, down: here.at.dy.clamp(0, 1), fit: true, duration: Duration.zero);
      }),
    );
    WidgetsBinding.instance.scheduleFrame();
  }

  /// What the reader is busy with on the pages.
  InHand? get _inHand {
    if (edit.typing case final t?) {
      return InHand(t.page, t.area, fontSize: t.look.size, toLeft: true, of: t.block?.rect);
    }
    if (markup.typing case final t?) return InHand(t.page, t.rect, fontSize: t.fontSize);
    if (form.current case final f?) return InHand(f.page, f.rect, fontSize: form.isTyping ? FillModel.sizeOf(f) : 0);
    if (markup.selected case final m?) return InHand(m.page, m.rect);
    if (redact.picked case final s?) return InHand(s.page, s.boxes.first);
    if (edit.picks.firstOrNull case final p?) return InHand(p.page, p.rect);
    if (selection.firstOrNull case final s?) return InHand(s.pageNumber, SearchModel.firstLineOf(s));
    return search.place;
  }

  (Look before, Object id)? _typingView;

  /// Where to go back to once the document that is being swapped in has been drawn.
  Look? _returnTo;

  /// Leans in while text is typed onto the page, then goes back to how things were.
  void _typingChanged() {
    final marksWords = markup.tool?.group == ToolGroup.words;
    if (marksWords != _marksWords) {
      _marksWords = marksWords;
      if (marksWords) _readSoon();
    }
    final mark = markup.typing, words = edit.typing;
    final Object? id = mark?.id ?? words;
    if (id != null && _typingView?.$2 != id && pdf.isLaidOut) {
      _typingView = (_typingView?.$1 ?? moves.look(), id);
      if (words != null) unawaited(_findPaper(words));
      if (_inHand case final hand?) moves.bring(hand);
    } else if (id == null && _typingView != null && !edit.isGoingOn) {
      final before = _typingView!.$1;
      _typingView = null;
      if (_resumeAt != null) {
        _returnTo = before;
      } else {
        moves.lookBack(before);
      }
    }
    notifyListeners();
  }

  /// Looks what color the page has under [words], before it moves.
  Future<void> _findPaper(TypedText words) async {
    final spot = PageSpot.of(pdf, words.page), look = takeLook?.call();
    if (spot == null || look == null) return look?.dispose();
    final box = spot.box(words.block?.rect ?? words.area), ratio = look.width / pdf.viewSize.width;
    final color = await commonColor(look, Rect.fromPoints(box.topLeft * ratio, box.bottomRight * ratio));
    look.dispose();
    if (_disposed || color == null) return;
    words.paper = color;
    notifyListeners();
  }

  void _sessionChanged() {
    if (session.generation != _generation) {
      _generation = session.generation;
      _swap ??= Completer();
      // Where pages moved or changed size, the same spot on the desk is another place in the document.
      final sameDesk = session.arrangement == _arrangement;
      _arrangement = session.arrangement;
      if (!sameDesk) moves.forget();
      if (pdf.isLaidOut) {
        _resumeAt = sameDesk ? pdf.value.clone() : null;
        _setVeil(takeLook?.call(overlays: true));
      }
      moves.pause();
      _selection = const [];
      moves.keepWithin(session.pageCount);
      _lookAtPaper();
    }
    notifyListeners();
  }

  // Bars and panels ---------------------------------------------------------------------------------------------------

  bool _bare = false, _tucked = false;

  /// Whether the reader has cleared everything but the page away.
  bool get bare => _bare && isAtRest;

  /// Whether the bars are out of the way, because the reader is reading on or has cleared them away.
  bool get tucked => (_bare || _tucked) && isAtRest;

  /// Bars never leave by themselves when a screen reader is on. Set by the screen.
  bool barsStay = false;

  /// Reading on puts the bars away. Going back a little, or reaching the end, brings them out.
  void _read({required bool onward}) {
    if (_tucked != (onward && !barsStay)) tuck(!_tucked);
  }

  void tuck(bool away) {
    if (_tucked == away) return;
    _tucked = away;
    // This can come from the middle of laying out the pages.
    if (SchedulerBinding.instance.schedulerPhase != SchedulerPhase.persistentCallbacks) return notifyListeners();
    WidgetsBinding.instance.addPostFrameCallback((_) => _disposed ? null : notifyListeners());
  }

  /// Clears everything but the page away, or brings it back.
  void toggleBars() {
    // While something else is going on they stay, and must not turn out to be gone afterwards.
    if (!isAtRest) return;
    _bare = !tucked;
    _tucked = false;
    notifyListeners();
  }

  ViewerMode _mode = ViewerMode.read;
  ViewerMode get mode => _mode;

  /// Whether filling in began with a tap on a field. Being done with the field is then being done.
  bool _onlyField = false;

  /// Makes ready to fill in a field that was tapped.
  void fillField() {
    if (_mode == ViewerMode.fill) return;
    enter(ViewerMode.fill);
    _onlyField = true;
  }

  void leaveField() {
    form.leave();
    if (_onlyField) enter(ViewerMode.read);
  }

  void enter(ViewerMode mode) {
    _onlyField = false;
    markup.take(null);
    form.leave();
    if (_mode == ViewerMode.edit && mode != ViewerMode.edit) edit.leave();
    if (redact.picked != null) redact.pick(null);
    unawaited(clearSelection());
    if (search.isOpen) search.close();
    moves.settle();
    _mode = mode;
    _readSoon();
    _bare = _tucked = false;
    notifyListeners();
  }

  bool _panel = false;

  /// The side panel on wide screens.
  bool get panel => _panel;
  void togglePanel() {
    // While it lists what was found, the button swaps to the contents.
    if (search.listed) {
      search.listed = false;
      _panel = false;
    }
    _panel = !_panel;
    notifyListeners();
  }

  /// Lists what was found, or puts the list away.
  void toggleMatches() {
    search.listed = !search.listed;
    notifyListeners();
  }

  ContentsTab? _tab;

  /// The part of the contents that was open last. Null until one is chosen.
  ContentsTab? get contentsTab => _tab;
  void showTab(ContentsTab tab) {
    _tab = tab;
    notifyListeners();
  }

  /// The document's own table of contents. Empty when it has none, null until we know.
  List<PdfOutlineNode>? get chapters => _chapters;
  List<PdfOutlineNode>? _chapters;

  /// The chapters under each other, leaving out what is inside those in [without].
  List<ChapterRow> chapterRows({Set<PdfOutlineNode> without = const {}}) {
    final rows = <ChapterRow>[], pages = session.document.pages;
    void add(List<PdfOutlineNode> nodes, int depth) {
      for (final n in nodes) {
        final page = switch (n.dest?.pageNumber) {
          final p? when p >= 1 && p <= pages.length => p,
          _ => null,
        };
        final down = page == null ? 0.0 : PageMoves.downOf(n.dest!, pages[page - 1]);
        rows.add((node: n, depth: depth, page: page, down: down));
        if (!without.contains(n)) add(n.children, depth + 1);
      }
    }

    add(chapters ?? const [], 0);
    return rows;
  }

  /// Which of [rows] is being read. They may not be in page order, so this looks for the nearest one behind us.
  int? chapterAt(List<ChapterRow> rows) {
    final here = moves.page, aim = moves.aim ?? 0;
    // The first heading of a page is seldom at its very top.
    final down = aim > 0 ? aim + 0.001 : max(0.15, moves.here.at.dy + 0.04);
    int? best;
    for (final (i, r) in rows.indexed) {
      final page = r.page, nearest = best == null ? null : rows[best];
      if (page == null || page > here || (page == here && r.down > down)) continue;
      if (nearest == null || page > nearest.page! || (page == nearest.page && r.down >= nearest.down)) best = i;
    }
    return best;
  }

  Future<void> _readChapters() async {
    final document = session.document;
    final found = await services.engine.readChapters(document);
    if (_disposed || document != session.document) return;
    _chapters = found;
    notifyListeners();
  }

  /// True when back should leave the document rather than close something.
  bool get isAtRest =>
      !search.isOpen && _selection.isEmpty && markup.isIdle && form.current == null && _mode == ViewerMode.read;

  /// Whether keys belong to a text field right now.
  bool get isTyping =>
      (search.isOpen && search.focus.hasFocus) || markup.typing != null || edit.typing != null || form.isTyping;

  /// Closes the most recent thing. False if there was nothing to close.
  bool stepBack() {
    if (_selection.isNotEmpty) {
      clearSelection();
      return true;
    }
    if (search.isOpen) {
      search.close();
      return true;
    }
    if (form.current != null) {
      leaveField();
      return true;
    }
    if (edit.typing?.selected != null) {
      unawaited(finishWords());
      return true;
    }
    if (markup.stepBack() || edit.stepBack()) return true;
    if (redact.picked != null) {
      redact.pick(null);
      return true;
    }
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

  /// Selects the word at [at], a place on the desk where no words are known yet. If that's on a scan, it is read first.
  Future<void> selectOnScan(BuildContext context, Offset at) async {
    final spot = PageSpot.under(pdf, at);
    if (spot == null || !await session.engine.looksScanned(session.document, spot.number) || !context.mounted) return;
    unawaited(HapticFeedback.selectionClick());
    final n = spot.number, here = spot.toPage(at);
    if (!reader.isBlank(n)) {
      final reading = reader.read(n);
      say(context, 'Reading the words on this page', on: reader, isStale: () => !reader.isReading(n));
      if (await attempt(context, () => reading) == null || _disposed || !context.mounted) return;
    }
    if (reader.isBlank(n)) return say(context, 'No words could be made out on this page.');
    await _swap?.future;
    if (_disposed || !pdf.isLaidOut) return;
    // The word has to be hit exactly, and a finger rarely does.
    final text = await pdf.pages[n - 1].loadStructuredText();
    double off(PdfPageTextFragment w) =>
        max(max(w.bounds.left - here.x, here.x - w.bounds.right), max(w.bounds.bottom - here.y, here.y - w.bounds.top));
    final word = text.fragments.where((w) => w.text.trim().isNotEmpty && off(w) < 16).sortedBy(off).firstOrNull;
    final spotNow = _disposed ? null : PageSpot.of(pdf, n);
    if (word == null || spotNow == null || !isAtRest) return;
    await pdf.textSelectionDelegate.selectWord(pdf.localToDocument(spotNow.box(word.bounds).center));
  }

  Future<void> copySelection(BuildContext context) async {
    await Clipboard.setData(ClipboardData(text: selectedText));
    await clearSelection();
    if (context.mounted) say(context, 'Copied');
  }

  Future<void> markSelection(MarkTool tool) async {
    await markup.markSelection(tool, _selection);
    await clearSelection();
  }

  /// Highlights the selected words with something to say about them.
  Future<void> commentSelection(BuildContext context) async {
    final words = _selection, text = await askComment(context);
    if (text.isEmpty) return;
    await markup.markSelection(MarkTool.highlight, words, comment: text);
    await clearSelection();
  }

  /// Told, once for each document, that a shape hides something that is still in the file, with a way to put that right.
  void Function(VoidCallback redact)? onCover;
  bool _hasNotedCover = false;

  Future<void> _noteCover(Markup shape) async {
    if (_hasNotedCover) return;
    final text = await markup.loadText(shape.page);
    // A page without text may well be a scan of some.
    if (_disposed || text.fullText.trim().isNotEmpty && wordsUnder(text, [shape.rect]).isEmpty) return;
    _hasNotedCover = true;
    onCover?.call(() async {
      final now = session.mark(shape.id);
      if (now == null || _disposed) return;
      await markup.delete([now]);
      redact.add([
        RedactSpot(now.page, [now.rect]),
      ]);
      enter(ViewerMode.redact);
    });
  }

  /// Opens the text that the selected words are in, to change it.
  Future<void> editSelection() async {
    final words = _selection.firstOrNull, text = words?.text.trim();
    enter(ViewerMode.edit);
    final spot = words == null ? null : PageSpot.of(pdf, words.pageNumber);
    if (spot == null) return;
    await edit.read(spot.number);
    final at = PageSpot.of(pdf, spot.number)?.box(words!.bounds);
    if (at != null) await edit.tapAt(at.centerLeft + const Offset(1, 0), opens: true, selected: text);
  }

  /// Puts what is being typed into the page. If those words are all that editing was for, it is over.
  Future<void> finishWords() async {
    final wasAll = edit.typing?.selected != null, wasThere = edit.typing?.block != null;
    if (!await edit.finishTyping() || _disposed || _mode != ViewerMode.edit) return;
    if (wasAll) return enter(ViewerMode.read);
    // What was just added may still have to be moved into place. A correction is done.
    if (wasThere) edit.pick(null);
  }

  void cancelWords() {
    final wasAll = edit.typing?.selected != null;
    edit.cancelTyping();
    if (wasAll) enter(ViewerMode.read);
  }

  /// Whether there is anything to save, counting what is half typed.
  bool get canSave => session.isDirty || edit.hasTyped || form.hasTyped;

  /// Whether the top bar shows ways to undo and save, which on a phone leaves no room for others.
  bool get hasChanges => canSave || canUndo;

  /// Marks the selected words to be redacted, and goes on to the rest of redacting.
  void redactSelection() {
    redact.addSelection(_selection);
    enter(ViewerMode.redact);
  }

  Future<void> clearSelection() async {
    _selection = const [];
    notifyListeners();
    if (pdf.isLaidOut) await pdf.textSelectionDelegate.clearTextSelection();
  }

  // Bookmarks ---------------------------------------------------------------------------------------------------------

  List<int> get bookmarks => services.library.find(session.source)?.bookmarks ?? const [];
  bool get isBookmarked => bookmarks.contains(page);

  /// Bookmarks are kept with the place where a document is, and one that was just made has none.
  bool get canBookmark => !session.source.isNew;

  void toggleBookmark([int? page]) {
    final p = page ?? this.page;
    services.library.update(
      session.source,
      (e) => e.copyWith(
        bookmarks: e.bookmarks.contains(p) ? ([...e.bookmarks]..remove(p)) : ([...e.bookmarks, p]..sort()),
      ),
    );
    notifyListeners();
  }

  // Saving and sending ------------------------------------------------------------------------------------------------

  /// Says what was just done to the document and offers to undo it, for as long as it is the last thing that was done.
  void sayDone(BuildContext context, String message) {
    final at = session.position;
    say(context, message, action: 'Undo', onAction: undo, on: session, isStale: () => session.position != at);
  }

  /// Turns marks and form answers into plain page content that can't be changed.
  Future<void> flatten(BuildContext context) async {
    if (!await finishTyping() || !context.mounted) return;
    markup.select(null);
    form.leave();
    final done = await attemptSlowly(context, 'Making it final', () async {
      if (session.fields.isEmpty && !await session.hasLooseParts(patient: true)) return false;
      await session.edit('Make final', session.engine.flatten);
      return true;
    });
    if (done == null || !context.mounted) return;
    if (!done) return say(context, 'Nothing to do. There are no answers, signatures or marks here.');
    sayDone(context, 'Made final. Nobody can change it once you save.');
  }

  /// Empties the form.
  Future<void> clearForm(BuildContext context) async {
    form.leave();
    await attempt(context, session.clearFields);
    if (context.mounted) sayDone(context, 'Form cleared');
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

  /// Saves over the original, or asks where to if we can't. Once something is redacted the original is all that still has
  /// it, so that asks first, unless the reader has already said that [replacing] it is fine. False if nothing was saved.
  Future<bool> save(BuildContext context, {bool leaving = false, bool replacing = false}) async {
    if (!await _readyToSend(context) || !context.mounted) return false;
    if (!session.source.canWrite) {
      final name = session.isRedacted && !session.source.isNew ? _redactedName : null;
      return _saveElsewhere(context, name: name, leaving: leaving);
    }
    if (session.isChangedElsewhere) {
      final copy = await showChoices<bool>(
        context,
        title: 'This file was changed elsewhere',
        note: '"${session.source.name}" was saved in another window or app after you opened it here.',
        choices: const [
          SheetChoice(true, Icons.save_as_outlined, 'Save a copy', detail: 'Keeps both'),
          SheetChoice(false, Icons.save_outlined, 'Replace it', detail: 'What was changed there is lost'),
        ],
      );
      if (copy == null || !context.mounted) return false;
      if (copy) return _saveCopy(context, leaving: leaving);
    }
    if (session.isSigned && !session.isRedacted && !replacing) {
      final copy = await showChoices<bool>(
        context,
        title: 'This document has a digital signature',
        note: 'Whoever signed it did so for the file as it was. A changed one no longer counts as signed.',
        choices: [
          SheetChoice(
            true,
            Icons.save_as_outlined,
            'Save a copy',
            detail: '"${session.source.name}" stays as it was signed',
          ),
          const SheetChoice(false, Icons.save_outlined, 'Replace it', detail: 'The signature no longer holds'),
        ],
      );
      if (copy == null || !context.mounted) return false;
      if (copy) return _saveCopy(context, leaving: leaving);
    }
    if (session.isRedacted && !replacing) {
      final copy = await showChoices<bool>(
        context,
        title: 'Keep the original?',
        choices: [
          SheetChoice(
            true,
            Icons.save_as_outlined,
            'Save a redacted copy',
            detail: '"${session.source.name}" stays as it was',
          ),
          const SheetChoice(
            false,
            Icons.save_outlined,
            'Replace the original',
            detail: 'What you redacted can never be brought back',
          ),
        ],
      );
      if (copy == null || !context.mounted) return false;
      if (copy) return _saveElsewhere(context, name: _redactedName, leaving: leaving);
    }
    final isFirst = session.original == null;
    final ok = await attemptSlowly(context, 'Saving', () async {
      await session.save();
      return true;
    });
    if (ok == null) return false;
    _noteLock();
    if (!context.mounted) return true;
    final missing = form.isUsed ? form.missing.length : 0, replaced = isFirst && session.original != null;
    // The first time, it may come as a surprise that there is no other version any more.
    final saved = replaced && !leaving ? 'Saved over the original' : 'Saved';
    if (missing > 0) {
      final note = '$saved. ${count(missing, 'required field is', 'required fields are')} still empty.';
      leaving ? say(context, note) : say(context, note, action: 'Show', onAction: _showMissing);
    } else if (replaced && !leaving) {
      _offerOriginal(context, saved);
    } else {
      say(context, saved);
    }
    return true;
  }

  /// Says that something was [saved], and offers to save the file as it was before under another name. That still works
  /// when the document has been closed in the meantime, which is when many people think of it.
  void _offerOriginal(BuildContext context, String saved) {
    final path = session.original!, name = '${copyName(session.source.title, as: 'original')}.pdf';
    final app = Navigator.of(context, rootNavigator: true).context, files = services.files, done = Completer<void>();
    Future<void> keeping = Future.value();
    Future<void> keep() async {
      final kept = await attempt(app, () => files.saveAs(path, name: name));
      if (kept != null && app.mounted) say(app, 'The original is now in "${kept.name}"');
    }

    session.holdOriginal(done.future);
    say(
      context,
      saved,
      action: 'Keep both',
      onAction: () => keeping = keep(),
      outlives: true,
      onGone: () => done.complete(keeping),
    );
  }

  void _showMissing() {
    if (_disposed) return;
    if (_mode != ViewerMode.fill) enter(ViewerMode.fill);
    form.goToMissing();
  }

  // Boxes for redacting aren't part of the document yet, but they are undone like everything else.
  bool get canUndo => redact.canUndo || session.canUndo;
  bool get canRedo => redact.canRedo || session.canRedo;
  String? get undoLabel => redact.canUndo ? 'Marking' : session.undoLabel;
  String? get redoLabel => redact.canRedo ? 'Marking' : session.redoLabel;

  /// Undoes the last thing done, counting whatever is half typed as done.
  Future<void> undo() async {
    if (await finishTyping()) _showChange(redact.canUndo ? redact.undo() : await session.undo());
  }

  Future<void> redo() async => _showChange(redact.canRedo ? redact.redo() : await session.redo());

  /// A change nobody sees might as well not have happened.
  void _showChange(Spot? at) {
    if (at == null || _disposed || moves.sees(at.page, at.area)) return;
    moves.jump(() => moves.reveal(at.page, at.area));
  }

  Future<bool> saveCopy(BuildContext context, {bool leaving = false}) async =>
      await _readyToSend(context) && context.mounted && await _saveCopy(context, leaving: leaving);

  Future<bool> _saveCopy(BuildContext context, {required bool leaving}) => _saveElsewhere(
    context,
    name: session.source.isNew
        ? null
        : session.isRedacted
        ? _redactedName
        : '${copyName(session.source.title, as: 'copy')}.pdf',
    leaving: leaving,
  );

  String get _redactedName => '${copyName(session.source.title, as: 'redacted')}.pdf';

  Future<bool> _saveElsewhere(BuildContext context, {String? name, required bool leaving}) async {
    final before = services.library.find(session.source), isNew = session.source.isNew, now = DateTime.now();
    final ok = await attempt(context, () => session.saveAs(name: name));
    if (ok != true) return false;
    services.library.put(
      (before ?? LibraryEntry(source: session.source, openedAt: now)).copyWith(
        source: session.source,
        openedAt: now,
        page: page,
        pageCount: session.pageCount,
      ),
    );
    _noteLock();
    if (context.mounted) {
      final name = session.source.name;
      final stays = !leaving && !isNew;
      say(context, stays ? 'Saved. You are now working in "$name".' : 'Saved as "$name"', outlives: !stays);
    }
    notifyListeners();
    return true;
  }

  /// "Report" becomes "Report (copy)", and that becomes "Report (copy 2)".
  static String copyName(String title, {required String as}) {
    final before = RegExp('^(.+) \\($as(?: (\\d+))?\\)\$').firstMatch(title);
    return before == null ? '$title ($as)' : '${before[1]} ($as ${int.parse(before[2] ?? '1') + 1})';
  }

  Future<void> share(BuildContext context) async {
    if (!await _readyToSend(context) || !context.mounted) return;
    var fixed = false;
    if (await session.hasLooseParts()) {
      if (!context.mounted) return;
      final choice = await showChoices<bool>(
        context,
        title: 'Share',
        choices: const [
          SheetChoice(
            true,
            Icons.verified_outlined,
            'A final copy',
            detail: 'Nobody can change what is filled in, signed or marked',
          ),
          SheetChoice(false, Icons.edit_document, 'As it is', detail: 'Others can still fill it in and change marks'),
        ],
      );
      if (choice == null) return;
      fixed = choice;
    }
    if (!context.mounted) return;
    final path = await attemptSlowly(context, 'Getting it ready', () => session.export(fixed: fixed));
    if (path != null && context.mounted) {
      await attempt(context, () => services.files.share([(name: session.source.pdfName, path: path)]));
    }
  }

  Future<void> print(BuildContext context) async {
    if (!await _readyToSend(context) || !context.mounted) return;
    final path = await attemptSlowly(context, 'Getting it ready', session.printout);
    if (path != null && context.mounted) {
      await attempt(context, () => services.files.print(path, name: session.source.pdfName, page: page));
    }
  }

  // Housekeeping ------------------------------------------------------------------------------------------------------

  void _keepAwake() {
    if (Platform.isAndroid) {
      const MethodChannel('app.paddlefish/files').invokeMethod<void>('keepAwake', !_disposed && settings.keepAwake);
    }
  }

  /// Tells the library whether the file as just saved needs a password, and draws its new cover if not.
  void _noteLock() {
    final library = services.library, entry = library.find(session.source);
    if (entry != null && entry.locked != session.needsPassword) {
      library.put(entry.copyWith(locked: session.needsPassword));
      final cover = library.cover(entry);
      if (session.needsPassword && cover.existsSync()) cover.deleteSync();
    }
    unawaited(_makeCover(fresh: true));
  }

  /// Draws the first page for the library, unless it has it already.
  Future<void> _makeCover({bool fresh = false}) async {
    final library = services.library, entry = library.find(session.source);
    if (entry == null || (!fresh && library.cover(entry).existsSync())) return;
    await drawCover(library, entry, session.document);
  }

  @override
  void dispose() {
    _disposed = true;
    _placeTimer?.cancel();
    _readTimer?.cancel();
    final library = services.library, source = session.source, here = moves.here, count = session.pageCount;
    // The library page listens to this, and nothing may rebuild while widgets are being taken down.
    scheduleMicrotask(
      () => library.update(source, (e) => e.copyWith(page: here.page, down: here.at.dy, pageCount: count)),
    );
    session.removeListener(_sessionChanged);
    settings.removeListener(_settingsChanged);
    _keepAwake();
    search.dispose();
    moves.dispose();
    markup.dispose();
    form.dispose();
    redact.dispose();
    edit.dispose();
    reader.dispose();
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
