import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show max;
import 'dart:ui' show Rect;

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart' hide PdfPoint, PdfRect;

import '../../core/files.dart';
import '../../core/folders.dart';
import '../../engine/engine.dart';
import '../../l10n/l10n.dart';

/// Asks for a password. [wrong] is true when the last one didn't work. Null means the user gave up.
typedef AskPassword = Future<String?> Function({required bool wrong});

class PasswordNeeded implements Exception {
  const PasswordNeeded();
}

/// Part of a page.
typedef Spot = ({int page, PdfRect area});

/// One open document: the live PDF, its undo history, and where it is saved.
///
/// The PDF held by PDFium is the only copy of the truth. Edits go straight into it, and what we show is read back.
class DocumentSession extends ChangeNotifier {
  DocumentSession._(
    this._files,
    this._folders,
    this.engine,
    this.source,
    this._document,
    this._password,
    this._path,
    this._isTight,
  ) : _size = File(_path).lengthSync();

  static Future<DocumentSession> open(
    DocumentSource source, {
    required Files files,
    required Folders folders,
    required Engine engine,
    required AskPassword askPassword,
    String? recovered,
  }) async {
    final path = folders.workFile(), stamp = files.stampOf(source);
    final PdfDocument document;
    final String? password;
    try {
      if (recovered != null) {
        await File(recovered).copy(path);
      } else {
        await files.fetch(source, path);
      }
      (document, password) = await openPdf(path, askPassword);
    } catch (_) {
      // Also when the user has no password for it.
      dropFile(path);
      rethrow;
    }
    // What we made ourselves is ours to pack. Anything else stays the kind of file it was.
    final tight = source.isNew || recovered != null || isTight(path);
    final session = DocumentSession._(files, folders, engine, source, document, password, path, tight).._stamp = stamp;
    if (recovered != null) session._savedAt = -1;
    session
      .._isSigned = await engine.isSigned(document)
      .._listen();
    // A document that was just made is nowhere else yet.
    if (source.isNew) unawaited(session.keepForRecovery());
    return session;
  }

  /// Opens the file at [path], asking for its password if it has one. Gives back the password that worked.
  static Future<(PdfDocument, String?)> openPdf(String path, AskPassword? askPassword, [String? password]) async {
    var attempts = 0;
    String? used = password;
    try {
      final doc = await PdfDocument.openFile(
        path,
        firstAttemptByEmptyPassword: password == null,
        passwordProvider: () async {
          if (password != null) return attempts++ == 0 ? password : null;
          if (askPassword == null) return null;
          return used = await askPassword(wrong: attempts++ > 0);
        },
      );
      if (doc.pages.isEmpty) {
        await doc.dispose();
        throw EngineException(l10n.thisPdfNoPagesMay);
      }
      return (doc, used);
    } on PdfPasswordException {
      throw const PasswordNeeded();
    } on PdfException {
      throw EngineException(l10n.thisFileDamagedNotPdf);
    }
  }

  final Files _files;
  final Folders _folders;
  final Engine engine;
  DocumentSource source;
  PdfDocument _document;

  /// The password the live document was opened with.
  final String? _password;
  String _path;
  StreamSubscription<PdfDocumentEvent>? _events;

  PdfDocument get document => _document;

  /// How large the file was when it was last written, in bytes.
  int get size => _size;
  int _size;

  /// Whether finished files are to be packed. See [finishPdf].
  final bool _isTight;
  int get pageCount => _document.pages.length;

  /// A password chosen here, or its removal. It takes effect in what we write; the live document stays as it was.
  ({String? password})? _newLock;

  bool get needsPassword => _newLock == null ? _password?.isNotEmpty ?? false : _newLock!.password != null;

  /// Whether it is locked in any way. Some can be read by anyone but not, officially, changed.
  bool get isLocked => _newLock == null ? _password != null || _document.isEncrypted : _newLock!.password != null;

  /// Goes up whenever [document] is replaced by another instance, so the viewer knows to start afresh.
  int get generation => _generation;
  int _generation = 0;

  /// Goes up whenever pages may have moved, turned or changed size, so that places on them no longer mean the same.
  int get arrangement => _arrangement;
  int _arrangement = 0;

  /// Goes up on every change to the document.
  int get revision => _revision;
  int _revision = 0;

  void _listen() => _events = _document.events.listen((_) => _notify());

  // Marks -------------------------------------------------------------------------------------------------------------

  final _marks = <int, List<Markup>>{};
  final _loading = <int>{};

  /// Marks on [page], or an empty list while they load. Listeners hear when they arrive.
  List<Markup> marksOn(int page) {
    final known = _marks[page];
    if (known != null) return known;
    if (_loading.add(page)) {
      // A page that can't be read is an empty sheet, and asking again wouldn't help.
      unawaited(_readMarks(page).catchError((_) => _marks[page] = const [], test: (e) => e is EngineException));
    }
    return const [];
  }

  Future<List<Markup>> loadMarks(int page) async => _marks[page] ?? await _readMarks(page);

  Future<List<Markup>> _readMarks(int page) async {
    try {
      final fresh = await engine.readMarkup(_document, page);
      // Pictures come back without their bytes. Keep the ones we still have.
      final before = {for (final m in _marks[page] ?? _pictures.values) m.id: m};
      return _marks[page] = [
        for (final m in fresh) m.type.isPicture && m.image == null ? _withImage(m, before[m.id] ?? _pictures[m.id]) : m,
      ];
    } finally {
      _loading.remove(page);
      _notify();
    }
  }

  /// Pictures placed in this session, by id, so undo can bring them back.
  final _pictures = <String, Markup>{};
  static Markup _withImage(Markup m, Markup? known) => known == null ? m : known.fitInto(m.rect).copyWith(text: m.text);

  Markup? mark(String id) => _marks.values.flattened.firstWhereOrNull((m) => m.id == id);

  // Form fields -------------------------------------------------------------------------------------------------------

  List<PdfField> _fields = const [];
  bool _fieldsStale = true;
  int _fieldsRead = 0;
  bool _readingAllFields = false;

  /// The form's fields. While they are being read again this is how they last were, so nothing on screen flickers.
  /// Listeners hear when fresh ones arrive.
  List<PdfField> get fields {
    if (_fieldsStale) unawaited(_readFields());
    return _fields;
  }

  Future<void> _readFields([Set<int>? pages]) async {
    _fieldsStale = false;
    // A read of a few pages can't replace one of them all that is still under way.
    if (_readingAllFields) pages = null;
    final some = pages;
    _readingAllFields = some == null;
    final turn = ++_fieldsRead;
    List<PdfField> fresh;
    try {
      fresh = await engine.readFields(_document, pages: some);
      if (some != null) {
        fresh = [...fresh, ..._fields.where((f) => !some.contains(f.page))].sortedBy<num>((f) => f.page);
      }
    } on EngineException {
      fresh = const []; // A broken form still leaves a readable document.
    }
    if (turn != _fieldsRead) return; // Something changed meanwhile, and a later read has it.
    _readingAllFields = false;
    _fields = fresh;
    _notify();
  }

  /// Fills [field], and whatever the form works out from it.
  Future<void> fill(PdfField field, FieldChange change) => _fillAll(l10n.fillField(field.label), () {
    return [(field, change), ..._totalsAfter(field, change)];
  });

  /// Empties every field that can be filled in.
  Future<void> clearFields() => _fillAll(l10n.clearForm, () {
    final done = <String>{}, clear = <FieldFill>[];
    for (final f in fields) {
      if (f.isEmpty || !(f.isFillable || f.rules.total != null)) continue;
      switch (f.type) {
        case FieldType.text:
          if (done.add(f.name)) clear.add((f, const FieldChange.text('')));
        case FieldType.checkbox || FieldType.radio:
          clear.add((f, const FieldChange.checked(false)));
        case FieldType.list:
          for (final o in f.selected) {
            clear.add((f, FieldChange.option(o, checked: false)));
          }
        case FieldType.dropdown:
          // Without an empty choice, the first is where such a list starts out, and often says "Choose one".
          final start = max(0, f.options.indexWhere((o) => o.trim().isEmpty));
          if (f.options.isNotEmpty && f.selected.firstOrNull != start) clear.add((f, FieldChange.option(start)));
        case FieldType.button || FieldType.signature:
          break;
      }
    }
    return clear;
  });

  Future<void> _fillAll(String label, List<FieldFill> Function() fills) => _serial(() async {
    final done = fills(), undo = <FieldFill>[], pages = {for (final (field, _) in done) ..._pagesShowing(field)};
    if (done.isEmpty) return;
    for (final (field, change) in done.reversed) {
      final back = _undoOf(field, change);
      if (back == null) {
        await _snapshotEdit(label, () => engine.fillFields(_document, done, pages: pages), pages);
        return _readFields();
      }
      undo.add(back);
    }
    await _applyFills(done);
    _push(_FieldStep(label, done, undo));
  });

  Future<void> _applyFills(List<FieldFill> fills) async {
    final pages = {for (final (field, _) in fills) ..._pagesShowing(field)};
    await engine.fillFields(_document, fills, pages: pages);
    await _refresh(pages);
    await _readFields(pages);
  }

  /// What the form's totals become once [field] holds [change]. One total can feed another.
  List<FieldFill> _totalsAfter(PdfField field, FieldChange change) {
    final typed = change.text, totals = fields.where((f) => f.rules.total != null).toList();
    if (typed == null || totals.isEmpty) return const [];
    final values = {
      for (final f in fields)
        if (f.type == FieldType.text || f.type == FieldType.dropdown) f.name: f.value,
      field.name: typed,
    };
    final moved = {field.name}, after = <String, FieldFill>{};
    for (var pass = 0; pass < totals.length; pass++) {
      var settled = true;
      for (final f in totals) {
        final total = f.rules.total!;
        if (f.name == field.name || !moved.any(total.uses)) continue;
        final answer = total.from([
          for (final MapEntry(:key, :value) in values.entries)
            if (total.uses(key)) value,
        ]);
        // "1,234.50" is as good as "1234.5".
        if (answer == values[f.name] || (numberIn(answer) ?? 0) == (numberIn(values[f.name]!) ?? 0)) continue;
        values[f.name] = answer;
        after[f.name] = (f, FieldChange.text(answer));
        moved.add(f.name);
        settled = false;
      }
      if (settled) break;
    }
    return [...after.values];
  }

  /// A field can appear on several pages under one name.
  Set<int> _pagesShowing(PdfField field) => {
    field.page,
    for (final f in fields)
      if (f.name == field.name) f.page,
  };

  /// The fill that reverses [change], or null when only a copy of the document can.
  FieldFill? _undoOf(PdfField field, FieldChange change) {
    switch (field.type) {
      case FieldType.text:
        return (field, FieldChange.text(field.value));
      case FieldType.checkbox:
        return (field, FieldChange.checked(field.checked));
      case FieldType.radio:
        final before = fields.firstWhereOrNull((f) => f.name == field.name && f.checked);
        return before == null ? (field, const FieldChange.checked(false)) : (before, const FieldChange.checked(true));
      case FieldType.dropdown:
        return field.selected.isEmpty ? null : (field, FieldChange.option(field.selected.first));
      case FieldType.list:
        // Choosing one item can clear others, so remember the lot.
        return null;
      case FieldType.button || FieldType.signature:
        return null;
    }
  }

  // Editing -----------------------------------------------------------------------------------------------------------

  final _undo = <_Step>[], _redo = <_Step>[];
  int _savedAt = 0, _position = 0, _nextPosition = 1;
  Future<void> _queue = Future.value();
  bool _disposed = false;

  bool get canUndo => _undo.isNotEmpty && !identical(_undo.last, _sealing);
  bool get canRedo => _redo.isNotEmpty;
  bool get isDirty => _position != _savedAt;

  /// Which state of the document this is. Undoing goes back to the number it had before.
  int get position => _position;

  /// Whether something was redacted since the document was opened or last saved.
  bool get isRedacted => _isRedactedForGood || _undo.any((s) => s.redacts);

  /// Set when the way back from a redaction has been dropped, while the file on the device still has everything.
  bool _isRedactedForGood = false;

  /// The redaction being saved right now. Undo stops there: see [_store].
  _Step? _sealing;
  String? get undoLabel => _undo.lastOrNull?.label;
  String? get redoLabel => _redo.lastOrNull?.label;

  /// Edits run one at a time, in order, however fast the user taps.
  Future<T> _serial<T>(Future<T> Function() body) {
    final result = _queue.then((_) => body());
    _queue = result.then((_) {}, onError: (_) {});
    return result;
  }

  /// Adds, changes or removes marks. Cheap, and undone without touching anything else.
  ///
  /// Changes made [during] the same thing, such as one swipe of the eraser, are undone together.
  Future<void> changeMarks(String label, MarkupChange change, {Object? during}) => _serial(() async {
    // A mark we can't rebuild needs a snapshot to come back after deletion.
    final gone = change.remove.where((m) => !change.add.any((a) => a.id == m.id));
    if (gone.any((m) => !m.isRebuildable)) {
      await _snapshotEdit(label, () => _applyMarks(change), change.pages);
      return;
    }
    if (await _changeOverFields(label, change)) return;
    await _applyMarks(change);
    if (_undo.lastOrNull case final _MarkStep last when during != null && last.during == during && _redo.isEmpty) {
      _undo.last = _MarkStep(label, last.change.then(change), during)..from = last.from;
      _position = _nextPosition++;
      return _changed();
    }
    _push(_MarkStep(label, change, during));
  });

  /// Makes [change] if it puts marks on painted fields, which would hide them. The paint goes in the same step.
  Future<bool> _changeOverFields(String label, MarkupChange change) async {
    final marks = <int, List<PdfRect>>{};
    for (final m in change.add) {
      if (m.type.isTextMark || m.type == MarkupType.note || m.type == MarkupType.other) continue;
      (marks[m.page] ??= []).add(m.rect);
    }
    if (marks.isEmpty) return false;
    final painted = await engine.paintedUnder(_document, marks);
    if (painted.isEmpty) return false;
    final before = _folders.workFile(), after = _folders.workFile();
    await engine.save(_document, before);
    try {
      await engine.clearPaint(from: before, password: _password, boxes: painted, to: after);
    } catch (_) {
      dropFile(before);
      dropFile(after);
      rethrow;
    }
    // See [_remake].
    if (_password != null) _newLock ??= (password: _password);
    await _reopen(after, pagesStay: true);
    try {
      await _applyMarks(change);
    } catch (_) {
      await _reopen(before, pagesStay: true);
      rethrow;
    }
    _push(_SnapshotStep(label, before, pagesStay: true));
    return true;
  }

  Future<void> _applyMarks(MarkupChange change) async {
    for (final m in change.add) {
      if (m.type.isPicture && m.image != null) _pictures[m.id] = m;
    }
    await engine.applyMarkup(_document, change);
    for (final page in change.pages) {
      await _readMarks(page);
    }
    await _refresh(change.pages);
  }

  /// Any other edit. We keep a copy of the document from before, so it can always be undone.
  ///
  /// [pages] are the 1-based pages that look different afterwards; null means all of them.
  Future<void> edit(String label, Future<void> Function(PdfDocument document) body, {Set<int>? pages}) =>
      _serial(() => _snapshotEdit(label, () => body(_document), pages));

  Future<void> _snapshotEdit(String label, Future<void> Function() body, Set<int>? pages) async {
    final before = _folders.workFile();
    await engine.save(_document, before);
    try {
      await body();
    } catch (_) {
      // Half-done edits must never survive.
      await _reopen(before);
      rethrow;
    }
    if (pages == null) {
      _marks.clear();
    } else {
      pages.forEach(_marks.remove);
    }
    _fieldsStale = true;
    await _refresh(pages);
    _push(_SnapshotStep(label, before));
  }

  /// Puts the pages in a new order, with some added or left out.
  Future<void> rearrange(String label, List<PageSlot> plan) => _serial(() async {
    final before = _folders.workFile(), after = _folders.workFile();
    await engine.save(_document, before);
    try {
      await engine.arrange(from: before, password: _password, plan: plan, to: after);
    } catch (_) {
      dropFile(before);
      rethrow;
    }
    await _reopen(after);
    _push(_SnapshotStep(label, before));
  });

  /// Swaps the document for one that [work] writes from it, as one step. If [work] fails, or [changed] says it made no
  /// difference, everything stays as it was.
  Future<T> _remake<T>(
    String label,
    Future<T> Function(String from, String to) work, {
    bool pagesStay = false,
    bool redacts = false,
    bool Function(T result)? changed,
  }) => _serial(() async {
    final before = _folders.workFile(), after = _folders.workFile();
    await engine.save(_document, before);
    final T result;
    try {
      result = await work(before, after);
    } catch (_) {
      dropFile(before);
      rethrow;
    }
    if (changed != null && !changed(result)) {
      dropFile(before);
      dropFile(after);
      return result;
    }
    // The new version comes back without its password, so put it on again when saving.
    if (_password != null) _newLock ??= (password: _password);
    await _reopen(after, pagesStay: pagesStay);
    _push(_SnapshotStep(label, before, pagesStay: pagesStay, redacts: redacts));
    return result;
  });

  /// Takes [what] out for good, along with the document's hidden details. See [Engine.redactFile]. Without [what], those
  /// are all that goes.
  Future<RedactionReport> redact(Redaction? what) => _remake(
    what == null ? l10n.removeHiddenData : l10n.redact,
    (from, to) => engine.redactFile(from: from, password: _password, what: what ?? const Redaction({}), to: to),
    pagesStay: true,
    redacts: what != null,
  );

  /// Changes the text or a picture of a page. See [Engine.editPage].
  Future<EditReport> editPage(String label, PageEdit edit) => _remake(
    label,
    (from, to) => engine.editPage(from: from, password: _password, edit: edit, to: to),
    pagesStay: true,
  );

  /// Prints [words] on the pages, in place of what was printed as [kind] before. See [Engine.print].
  Future<void> print(String label, PrintKind kind, Map<int, PrintedWords> words) => _remake(
    label,
    (from, to) => engine.print(from: from, password: _password, kind: kind, words: words, to: to),
    pagesStay: true,
  );

  /// Puts text behind scanned pages. Returns how much of it was not there before. See [Engine.addReadings].
  Future<Added> addReadings(List<PageReading> readings) => _remake(
    l10n.recognizeText,
    (from, to) => engine.addReadings(from: from, password: _password, readings: readings, to: to),
    pagesStay: readings.every((r) => r.turns == _document.pages[r.page - 1].rotation.index),
    changed: (added) => added.words > 0,
  );

  /// Like [addReadings], but not as a step of its own: nothing looks any different, so there is nothing to undo, nor
  /// anything to save. Null if the document has changed since it was read [at] that revision. What was read then may be
  /// gone for good reason, and must not come back.
  Future<int?> learn(PageReading reading, {required int at}) => _quietly(
    at,
    (from, to) async => (await engine.addReadings(
      from: from,
      password: _password,
      readings: [reading],
      turnsPages: false,
      to: to,
    )).words,
  );

  /// Puts the unseen text of scanned [pages] under the words it stands for, just as quietly. See [Engine.settleScans].
  Future<int?> settle(List<int> pages, {required int at}) =>
      _quietly(at, (from, to) => engine.settleScans(from: from, password: _password, pages: pages, to: to));

  /// Swaps the document for one that [work] writes, unless that changed no words. Null if it isn't the one [at] that
  /// revision any more.
  Future<int?> _quietly(int at, Future<int> Function(String from, String to) work) => _serial(() async {
    if (at != _revision || _disposed) return null;
    final before = _folders.workFile(), after = _folders.workFile();
    try {
      await engine.save(_document, before);
      final words = await work(before, after);
      if (words == 0) {
        dropFile(after);
        return 0;
      }
      if (_password != null) _newLock ??= (password: _password);
      await _reopen(after, pagesStay: true);
      _changed();
      return words;
    } finally {
      dropFile(before);
    }
  });

  /// Opens a copy of [page] with nothing cropped off, and says which part of it shows now. The caller closes it.
  Future<(PdfDocument, Rect)> openWhole(int page) => _serial(() async {
    final from = _folders.workFile(), to = _folders.workFile();
    try {
      await engine.save(_document, from);
      final part = await engine.wholePage(from: from, password: _password, page: page, to: to);
      return (await PdfDocument.openFile(to), part);
    } finally {
      dropFile(from);
    }
  });

  /// Where any of [pages] has something on it, as an area for [Engine.crop]. Null if there is nothing, or if [goOn],
  /// which hears which page is next, said to stop.
  Future<Rect?> findPrint(List<int> pages, bool Function(int page) goOn) => _serial(() async {
    final from = _folders.workFile();
    try {
      await engine.save(_document, from);
      Rect? found;
      for (final some in pages.slices(20)) {
        if (!goOn(some.first)) return null;
        final more = await engine.printedPart(from: from, password: _password, numbers: some);
        found = more == null ? found : found?.expandToInclude(more) ?? more;
      }
      return found;
    } finally {
      dropFile(from);
    }
  });

  /// Asks for [password] whenever the document is opened from now on. Null takes the password off.
  Future<void> setPassword(String? password) => _serial(() async {
    final before = _newLock;
    _newLock = (password: password);
    _push(_LockStep(password == null ? l10n.removePassword : l10n.setPassword, before));
  });

  Future<void> _refresh(Set<int>? pages) => _document.reloadPages(pageNumbersToReload: pages?.toList());

  void _push(_Step step) {
    _discard(_redo);
    _undo.add(step);
    step.from = _position;
    _position = _nextPosition++;
    // Snapshots are whole files. Keep a sensible number, fewer when they are big, and let the oldest history go.
    while (true) {
      final kept = _undo.whereType<_SnapshotStep>().toList();
      final size = kept.fold(0, (n, s) => n + s.size);
      if (kept.length <= 3 || kept.length <= 30 && size <= 500 << 20) break;
      if (kept.first.redacts) _isRedactedForGood = true;
      _discard(_undo, keep: _undo.length - 1 - _undo.indexOf(kept.first));
    }
    _changed();
  }

  void _discard(List<_Step> steps, {int keep = 0}) {
    final gone = steps.sublist(0, steps.length - keep);
    steps.removeRange(0, steps.length - keep);
    for (final s in gone.whereType<_SnapshotStep>()) {
      dropFile(s.file);
    }
  }

  /// Both say where on the pages something changed, if that was in one place.
  Future<Spot?> undo() => _travel(_undo, _redo);
  Future<Spot?> redo() => _travel(_redo, _undo);

  Future<Spot?> _travel(List<_Step> from, List<_Step> to) => _serial(() async {
    if (from.isEmpty || identical(from.last, _sealing)) return null;
    final step = from.last;
    final _Step back;
    Spot? where;
    switch (step) {
      case _MarkStep():
        await _applyMarks(step.change.inverse);
        back = _MarkStep(step.label, step.change.inverse);
        final m = step.change.remove.firstOrNull ?? step.change.add.firstOrNull;
        if (m != null) where = (page: m.page, area: m.rect);
      case _FieldStep():
        await _applyFills(step.undo);
        back = _FieldStep(step.label, step.undo, step.done);
        final (field, _) = step.done.first;
        where = (page: field.page, area: field.rect);
      case _LockStep():
        back = _LockStep(step.label, _newLock);
        // The live document may have lost its password meanwhile. See [learn].
        _newLock = step.lock ?? (_password == null || _document.isEncrypted ? null : (password: _password));
      case _SnapshotStep():
        final here = _folders.workFile();
        await engine.save(_document, here);
        await _reopen(step.file, pagesStay: step.pagesStay);
        back = _SnapshotStep(step.label, here, pagesStay: step.pagesStay, redacts: step.redacts);
    }
    from.removeLast();
    back.from = _position;
    _position = step.from;
    to.add(back);
    _changed();
    return where;
  });

  Future<void> _reopen(String path, {bool pagesStay = false}) async {
    final (next, _) = await openPdf(path, null, _password);
    final old = _document, oldPath = _path;
    await _events?.cancel();
    _document = next;
    _path = path;
    _marks.clear();
    _fieldsStale = true;
    _generation++;
    if (!pagesStay) _arrangement++;
    _listen();
    _notify();
    // The viewer may still be drawing from the old one. Let it settle first.
    unawaited(
      Future.delayed(const Duration(seconds: 2), () async {
        await old.dispose();
        dropFile(oldPath);
      }),
    );
  }

  void _changed() {
    _revision++;
    _notify();
    _recoveryTimer?.cancel();
    if (isDirty) {
      // Soon, as a phone may stop an app at any time. Large files take a while to write, so those wait for a longer rest.
      _recoveryTimer = Timer(const Duration(seconds: 2) + _keeping * 8, keepForRecovery);
    } else if (_recoveredRevision >= 0) {
      // Everything was undone. What was undone must not come back after a restart.
      unawaited(_serial(dropRecovery));
    }
  }

  // Saving ------------------------------------------------------------------------------------------------------------

  /// Writes the document to a private file, for sharing and tools.
  ///
  /// [unlocked] leaves the password off. In a [fixed] copy answers and marks are part of the page, so nobody can change
  /// them.
  Future<String> export({bool unlocked = false, bool fixed = false}) => _serial(() async {
    if (fixed) return _flat(unlocked: unlocked);
    final path = _folders.workFile();
    try {
      await _write(path, unlocked: unlocked, packed: true);
    } catch (_) {
      dropFile(path);
      rethrow;
    }
    return path;
  });

  /// Writes a copy for a printer. It can't ask for a password, and neither Windows nor Android would draw the fields of a
  /// form, so they become part of the page.
  Future<String> printout() async {
    try {
      return await _serial(() => _flat(unlocked: true, forPrinter: true));
    } on EngineException {
      // A page that is too damaged for that can still be printed as it is.
      return export(unlocked: true);
    }
  }

  Future<String> _flat({required bool unlocked, bool forPrinter = false}) async {
    final path = _folders.workFile(), flat = _folders.workFile();
    try {
      await _write(path, unlocked: true);
      final copy = await PdfDocument.openFile(path);
      try {
        await engine.flatten(copy, forPrinter: forPrinter);
        await engine.save(copy, flat);
      } finally {
        await copy.dispose();
      }
      await finishPdf(flat, password: unlocked ? null : _currentPassword, tight: _isTight);
      return flat;
    } catch (_) {
      dropFile(flat);
      rethrow;
    } finally {
      dropFile(path);
    }
  }

  /// Whether there are answers or marks on the pages that others could still change. Gives up on long documents after a
  /// moment, unless someone is [patient].
  Future<bool> hasLooseParts({bool patient = false}) async {
    if (_fields.any((f) => f.isFillable && !f.isEmpty)) return true;
    final time = Stopwatch()..start();
    for (var page = 1; page <= pageCount && (patient || time.elapsedMilliseconds < 400); page++) {
      if ((await loadMarks(page)).isNotEmpty) return true;
    }
    return false;
  }

  /// Whether the document came with a second form, once it was written and we know. See [finishPdf].
  bool? _hasTwoForms;

  Future<void> _write(String path, {bool unlocked = false, bool packed = false}) async {
    var keepsLock = !unlocked && _newLock == null;
    await engine.save(_document, path, keepPassword: keepsLock);
    final oneForm = _hasTwoForms ??= await hasSecondForm(path);
    if (oneForm && keepsLock && isLocked) {
      // Only PDFium can take that lock off, and only we can put one on.
      keepsLock = false;
      await engine.save(_document, path, keepPassword: false);
    }
    final password = unlocked || keepsLock ? null : _currentPassword;
    final tight = _isTight && (packed || password != null);
    await finishPdf(path, password: password, tight: tight, oneForm: oneForm);
  }

  String? get _currentPassword => _newLock == null ? _password : _newLock!.password;

  /// Makes new files out of this document. [work] gets an unlocked copy and returns the paths it wrote. They come back
  /// with this document's password on them, if it has one. See [finishPdf] for [tight].
  Future<List<String>> derive(
    Future<List<String>> Function(String from) work, {
    bool unlocked = false,
    bool tight = false,
  }) async {
    final from = await export(unlocked: true), made = <String>[];
    try {
      made.addAll(await work(from));
      for (final path in made) {
        await finishPdf(path, password: unlocked ? null : _currentPassword, tight: tight || _isTight);
      }
      return made;
    } catch (_) {
      made.forEach(dropFile);
      rethrow;
    } finally {
      dropFile(from);
    }
  }

  /// Whether another window or app has saved the file since we read or wrote it.
  bool get isChangedElsewhere => switch (_files.stampOf(source)) {
    final now? => _stamp != null && now != _stamp,
    null => false,
  };
  String? _stamp;

  /// Whether the file has a digital signature of somebody. Saving over it breaks that, as it stands for the whole file.
  bool get isSigned => _isSigned;
  bool _isSigned = false;

  /// Where the file is kept as it was before it was first saved over. Goes when the document is closed.
  String? get original => _original;
  String? _original;

  /// Saves over the original, and keeps a copy of that at hand for as long as this is open.
  Future<void> save() => _store((path) async {
    if (isRedacted) {
      _dropOriginal();
    } else if (_original == null) {
      final was = _folders.workFile();
      try {
        await _files.fetch(source, was);
        _original = was;
      } on FileAccessException {
        // Moved or deleted. Then there is nothing to keep, and saving puts it back.
      }
    }
    await _files.store(source, path);
    _stamp = _files.stampOf(source);
    return true;
  });

  Future<void> _held = Future.value();

  /// Keeps [original] until [done], even if the document is closed before.
  void holdOriginal(Future<void> done) => _held = done;

  void _dropOriginal() {
    if (_original case final path?) dropFile(path);
    _original = null;
  }

  /// Saves somewhere new and carries on working there. False if the user backed out.
  Future<bool> saveAs({String? name}) => _store((path) async {
    final target = await _files.saveAs(path, name: name ?? '${source.title}.pdf');
    if (target == null) return false;
    source = target;
    _stamp = _files.stampOf(source);
    _dropOriginal();
    return true;
  });

  /// Once a redacted document is saved, no undo may put back what was taken out: the next save would write it into a file
  /// that says it is redacted. Nor while it is being saved, as people work on in the meantime.
  Future<bool> _store(Future<bool> Function(String path) put) async {
    final position = _position;
    _sealing = _undo.lastWhereOrNull((s) => s.redacts);
    try {
      final path = await export();
      try {
        if (!await put(path)) return false;
        _size = File(path).lengthSync();
        _isSigned = false;
      } finally {
        dropFile(path);
      }
      _isRedactedForGood = false;
      final last = _undo.indexWhere((s) => identical(s, _sealing));
      if (last >= 0) _discard(_undo, keep: _undo.length - 1 - last);
    } finally {
      _sealing = null;
    }
    await _saved(position);
    return true;
  }

  Future<void> _saved(int position) async {
    _savedAt = position;
    _recoveryTimer?.cancel();
    _notify();
    await _serial(dropRecovery);
  }

  /// Lets go of unsaved changes, along with the copy kept in case of a crash.
  Future<void> abandon() => _saved(_position);

  // Recovery ----------------------------------------------------------------------------------------------------------

  Timer? _recoveryTimer;
  // Says which window the work belongs to, for the others to leave it alone.
  late final _recoveryId = '${_folders.run}-${p.basenameWithoutExtension(_folders.workFile())}';
  File get _recoveryFile => File(p.join(_folders.recovery, '$_recoveryId.pdf'));
  File get _recoveryNote => File(p.join(_folders.recovery, '$_recoveryId.json'));
  int _recoveredRevision = -1;

  /// How long that took last time.
  Duration _keeping = Duration.zero;

  /// Puts unsaved work somewhere safe, in case the app is closed or crashes.
  Future<void> keepForRecovery() => _serial(() async {
    if (_disposed || !isDirty || _recoveredRevision == _revision) return;
    final revision = _revision, time = Stopwatch()..start();
    // Half a file must never take the place of a whole one. The note goes first, as nobody could tell whose work it is.
    final partial = '${_recoveryFile.path}.part', note = '${_recoveryNote.path}.part';
    try {
      await _write(partial);
      await File(note).writeAsString(jsonEncode(source.toJson()), flush: true);
      await File(note).rename(_recoveryNote.path);
      await File(partial).rename(_recoveryFile.path);
    } catch (_) {
      dropFile(partial);
      dropFile(note);
      rethrow;
    }
    _recoveredRevision = revision;
    _keeping = time.elapsed;
  });

  Future<void> dropRecovery() async {
    dropFile(_recoveryFile.path);
    dropFile(_recoveryNote.path);
    _recoveredRevision = -1;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// Closes the document and throws away unsaved changes.
  @override
  void dispose() {
    _disposed = true;
    _recoveryTimer?.cancel();
    _events?.cancel();
    unawaited(
      _queue.then((_) async {
        await dropRecovery();
        // Let the viewer finish its last frame with the document.
        await Future<void>.delayed(const Duration(milliseconds: 500));
        await _document.dispose();
        dropFile(_path);
        // Asked only now, as a change that was still under way may have added one.
        for (final s in [..._undo, ..._redo].whereType<_SnapshotStep>()) {
          dropFile(s.file);
        }
        await _held;
        _dropOriginal();
      }),
    );
    super.dispose();
  }
}

/// Work left behind by a crash or a closed app.
class RecoveredDocument {
  const RecoveredDocument(this.file, this.source, this.keptAt);
  final File file;
  final DocumentSource source;
  final DateTime keptAt;

  static List<RecoveredDocument> all(Folders folders) => [
    for (final note in Directory(folders.recovery).listSync().whereType<File>())
      if (note.path.endsWith('.json') && !folders.isOpen(p.basename(note.path).split('-').first)) ?_read(note),
  ];

  static RecoveredDocument? _read(File note) {
    final file = File(p.setExtension(note.path, '.pdf'));
    try {
      final source = DocumentSource.fromJson(jsonDecode(note.readAsStringSync()));
      if (source != null && file.existsSync()) return RecoveredDocument(file, source, file.lastModifiedSync());
    } on FormatException {
      // Cut short while writing. Nothing to recover.
    }
    return null;
  }

  void discard() {
    if (file.existsSync()) file.deleteSync();
    final note = File(p.setExtension(file.path, '.json'));
    if (note.existsSync()) note.deleteSync();
  }
}

sealed class _Step {
  _Step(this.label);
  final String label;

  /// Whether it took something out that must not come back once the document is saved.
  bool get redacts => false;

  /// History position to return to when this step is taken.
  int from = 0;
}

class _MarkStep extends _Step {
  _MarkStep(super.label, this.change, [this.during]);
  final MarkupChange change;
  final Object? during;
}

class _FieldStep extends _Step {
  _FieldStep(super.label, this.done, this.undo);
  final List<FieldFill> done, undo;
}

class _SnapshotStep extends _Step {
  _SnapshotStep(super.label, this.file, {this.pagesStay = false, this.redacts = false});
  final String file;

  /// Whether every page is the same size and in the same place on both sides of this step.
  final bool pagesStay;
  @override
  final bool redacts;
  late final int size = File(file).existsSync() ? File(file).lengthSync() : 0;
}

class _LockStep extends _Step {
  _LockStep(super.label, this.lock);

  /// The choice to go back to.
  final ({String? password})? lock;
}
