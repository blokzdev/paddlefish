/// The one door between the app and PDFium. Each call hops to the PDFium worker, does its work, and comes back.
library;

import 'dart:ffi' show nullptr;
import 'dart:ui' show Rect;

import 'package:pdfrx_engine/pdfrx_engine.dart' show PdfDocument, PdfOutlineNode;

import 'chapters.dart' as chapters;
import 'edit_engine.dart' as edits;
import 'field_shade.dart' as shades;
import 'fonts.dart';
import 'form_engine.dart' as forms;
import 'markup.dart';
import 'markup_engine.dart' as marks;
import 'native.dart';
import 'page_engine.dart' as pages;
import 'page_parts.dart' as parts;
import 'pictures.dart';
import 'print_engine.dart' as prints;
import 'read_engine.dart' as scans;
import 'redact_engine.dart' as redact;

export 'edit_engine.dart'
    show
        AddPicture,
        AddText,
        ChangePicture,
        ChangeText,
        EditReport,
        PageEdit,
        RemovePicture,
        RemoveText,
        Several,
        SwapPicture;
export 'finish.dart' show finishPdf, hasSecondForm, isTight;
export 'fonts.dart' show FontPaths, Typeface, textBoxHeight, textBoxPadding;
export 'form_engine.dart' show FieldChange, FieldFill, FieldType, PdfField;
export 'form_rules.dart' show FieldHint, numberIn;
export 'markup.dart';
export 'native.dart' show EngineException, dropFile;
export 'page_engine.dart' show PageSlot;
export 'page_parts.dart' show PagePicture, PageParts, TextBlock, TextLook;
export 'print_engine.dart' show PrintKind, PrintPlace, PrintedWords, capHeight, layWords;
export 'read_engine.dart' show Added, PageReading, ScanPicture, SeenWord;
export 'redact_engine.dart' show Redaction, RedactionReport, isOn;
export 'word_gaps.dart' show takeApart;

/// One reversible step: marks that go and marks that arrive. An id in both lists is an update.
class MarkupChange {
  const MarkupChange({this.remove = const [], this.add = const []});
  final List<Markup> remove, add;
  MarkupChange get inverse => MarkupChange(remove: add, add: remove);
  Set<int> get pages => {for (final m in remove) m.page, for (final m in add) m.page};

  /// This and then [next], as one.
  MarkupChange then(MarkupChange next) {
    final made = {for (final m in add) m.id}, gone = {for (final m in next.remove) m.id};
    return MarkupChange(
      remove: [...remove, ...next.remove.where((m) => !made.contains(m.id))],
      add: [...add.where((m) => !gone.contains(m.id)), ...next.add],
    );
  }
}

class Engine {
  const Engine(this.fonts);
  final FontPaths fonts;

  /// Has [job] write the file [to]. If it can't, nothing is left there: often the reason is a full disk, and
  /// half a file would keep it full.
  static Future<R> _writing<M, R>(String to, R Function(M) job, M message) async {
    try {
      return await onEngine(job, message);
    } catch (_) {
      dropFile(to);
      rethrow;
    }
  }

  Future<List<PdfOutlineNode>> readChapters(PdfDocument doc) async => onEngine(_readChapters, await doc.address);
  static List<PdfOutlineNode> _readChapters(int doc) => chapters.readChapters(docAt(doc));

  Future<List<Markup>> readMarkup(PdfDocument doc, int page) async => onEngine(_readMarkup, (await doc.address, page));
  static List<Markup> _readMarkup((int, int) m) => marks.readMarkup(docAt(m.$1), m.$2);

  Future<void> applyMarkup(PdfDocument doc, MarkupChange change) async => onEngine(_applyMarkup, (
    await doc.address,
    change.remove,
    change.add,
    // Only the comment changed. Drawing the mark again would lose the look another app gave it.
    {
      for (final x in change.add)
        if (change.remove.any(x.looksLike)) x.id,
    },
    fonts,
  ));
  static void _applyMarkup((int, List<Markup>, List<Markup>, Set<String>, FontPaths) m) {
    final (address, remove, add, reworded, fonts) = m;
    final doc = docAt(address);
    for (final number in {for (final x in remove) x.page, for (final x in add) x.page}) {
      withPage(doc, number, (page) {
        final arriving = {
          for (final x in add)
            if (x.page == number) x.id,
        };
        for (final x in remove) {
          if (x.page == number && !arriving.contains(x.id)) marks.deleteMarkup(page, x.id);
        }
        for (final x in add) {
          if (x.page != number) continue;
          if (reworded.contains(x.id)) {
            marks.commentMarkup(page, x);
          } else if (x.isRebuildable) {
            marks.writeMarkup(doc, page, x, fonts);
          } else {
            // A picture read back from the file can be moved but not redrawn.
            marks.placeMarkup(page, x.id, x.rect);
            marks.commentMarkup(page, x);
          }
        }
        settleAppearances(page);
      });
    }
  }

  /// Height, in points, that text needs when set in a box [width] wide.
  Future<double> textHeight(Markup m, double width) => onEngine(_textHeight, (m, width, fonts));
  static double _textHeight((Markup, double, FontPaths) x) {
    final (m, width, fonts) = x;
    final lines = TextShaper(fonts.of(m.font), m.fontSize).lay(m.text, width - textBoxPadding * 2);
    return textBoxHeight(lines.length, m.fontSize);
  }

  Future<List<forms.PdfField>> readFields(PdfDocument doc, {Set<int>? pages}) async =>
      onEngine(_readFields, (await doc.address, pages));
  static List<forms.PdfField> _readFields((int, Set<int>?) m) => forms.readFields(docAt(m.$1), pages: m.$2);

  /// Fills fields one after the other. [pages] are all those where one of them shows.
  Future<void> fillFields(PdfDocument doc, List<forms.FieldFill> fills, {Set<int> pages = const {}}) async =>
      onEngine(_fillFields, (await doc.address, fills, pages));
  static void _fillFields((int, List<forms.FieldFill>, Set<int>) m) => forms.fillFields(docAt(m.$1), m.$2, pages: m.$3);

  /// The painted fields that [marks], by page, would lie on and so not be seen. See [clearPaint].
  Future<shades.FieldBoxes> paintedUnder(PdfDocument doc, shades.FieldBoxes marks) async =>
      onEngine(_paintedUnder, (await doc.address, marks));
  static shades.FieldBoxes _paintedUnder((int, shades.FieldBoxes) m) => {
    for (final MapEntry(key: page, value: marks) in m.$2.entries)
      if (shades.paintedUnder(docAt(m.$1), page, marks) case final found when found.isNotEmpty) page: found,
  };

  /// Writes a copy to [to] in which the fields [boxes] aren't painted any more. See [shades.clearPaint].
  Future<void> clearPaint({
    required String from,
    String? password,
    required shades.FieldBoxes boxes,
    required String to,
  }) => _writing(to, _clearPaint, (from, password, boxes, to));
  static void _clearPaint((String, String?, shades.FieldBoxes, String) m) =>
      shades.clearPaint(from: m.$1, password: m.$2, boxes: m.$3, to: m.$4);

  /// Turns fields and marks into ordinary page content. See [forms.flattenDocument].
  Future<void> flatten(PdfDocument doc, {bool forPrinter = false}) async =>
      onEngine(_flatten, (await doc.address, forPrinter));
  static void _flatten((int, bool) m) => forms.flattenDocument(docAt(m.$1), forPrinter: m.$2);

  /// Writes the document as it stands to [path].
  Future<void> save(PdfDocument doc, String path, {bool keepPassword = true}) async =>
      onEngine(_save, (await doc.address, path, keepPassword));
  static void _save((int, String, bool) m) => saveDocument(docAt(m.$1), m.$2, keepSecurity: m.$3);

  /// Writes a document with the pages of [plan] to [to]. See [pages.arrangePages].
  Future<void> arrange({
    required String from,
    String? password,
    required List<pages.PageSlot> plan,
    required String to,
  }) => _writing(to, _arrange, (from, password, plan, to));
  static void _arrange((String, String?, List<pages.PageSlot>, String) m) =>
      pages.arrangePages(from: m.$1, password: m.$2, plan: m.$3, to: m.$4);

  Future<void> fromPictures(List<Picture> pictures, String path) => _writing(path, _fromPictures, (pictures, path));
  static void _fromPictures((List<Picture>, String) m) => pages.picturesToPdf(m.$1, m.$2);

  /// Shows only [area] of each page, in fractions of the whole page as shown, from its top left.
  Future<void> crop(PdfDocument doc, List<int> numbers, Rect area) async => onEngine(_crop, (
    await doc.address,
    numbers,
    (left: area.left, top: area.top, right: area.right, bottom: area.bottom),
  ));
  static void _crop((int, List<int>, pages.PagePart) m) => pages.cropPages(docAt(m.$1), m.$2, m.$3);

  /// Writes just one page to [to], uncropped, and returns the part of it that shows now. See [pages.wholePage].
  Future<Rect> wholePage({required String from, String? password, required int page, required String to}) =>
      _writing(to, _wholePage, (from, password, page, to));
  static Rect _wholePage((String, String?, int, String) m) =>
      _rect(pages.wholePage(from: m.$1, password: m.$2, number: m.$3, to: m.$4));

  /// Where the pages with [numbers] have anything on them, as an area for [crop]. Null if they are empty.
  Future<Rect?> printedPart({required String from, String? password, required List<int> numbers}) =>
      onEngine(_printedPart, (from, password, numbers));
  static Rect? _printedPart((String, String?, List<int>) m) =>
      switch (pages.printedPart(from: m.$1, password: m.$2, pages: m.$3)) {
        final part? => _rect(part),
        null => null,
      };
  static Rect _rect(pages.PagePart p) => Rect.fromLTRB(p.left, p.top, p.right, p.bottom);

  /// Writes a copy with words printed on its pages. See [prints.printFile].
  Future<void> print({
    required String from,
    String? password,
    required prints.PrintKind kind,
    required Map<int, prints.PrintedWords> words,
    required String to,
  }) => _writing(to, _print, (from, password, kind, words, to, fonts));
  static void _print((String, String?, prints.PrintKind, Map<int, prints.PrintedWords>, String, FontPaths) m) =>
      prints.printFile(from: m.$1, password: m.$2, kind: m.$3, words: m.$4, to: m.$5, fonts: m.$6);

  Future<Set<prints.PrintKind>> printedKinds(PdfDocument doc) async => onEngine(_printedKinds, await doc.address);
  static Set<prints.PrintKind> _printedKinds(int address) => prints.printedKinds(docAt(address));

  /// Writes a copy with photos stored more tightly, and returns how many changed.
  Future<int> shrink(String from, String to, {required int dpi, required int quality}) =>
      _writing(to, _shrink, (from, to, dpi, quality));
  static int _shrink((String, String, int, int) m) => pages.shrinkFile(m.$1, m.$2, dpi: m.$3, quality: m.$4);

  /// Writes a copy to [to] with everything [what] covers gone for good. See [redact.redactFile].
  Future<redact.RedactionReport> redactFile({
    required String from,
    String? password,
    required redact.Redaction what,
    required String to,
  }) => _writing(to, _redact, (from, password, what, to));
  static redact.RedactionReport _redact((String, String?, redact.Redaction, String) m) =>
      redact.redactFile(from: m.$1, password: m.$2, what: m.$3, to: m.$4);

  /// What can be edited on a page.
  Future<parts.PageParts> readParts(PdfDocument doc, int page) async =>
      onEngine(_readParts, (await doc.address, page, fonts));
  static parts.PageParts _readParts((int, int, FontPaths) m) => parts.readParts(docAt(m.$1), m.$2, m.$3);

  /// Writes a copy to [to] with one change made to a page. See [edits.editPage].
  Future<edits.EditReport> editPage({
    required String from,
    String? password,
    required edits.PageEdit edit,
    required String to,
  }) => _writing(to, _edit, (from, password, edit, to, fonts));
  static edits.EditReport _edit((String, String?, edits.PageEdit, String, FontPaths) m) =>
      edits.editPage(from: m.$1, password: m.$2, edit: m.$3, to: m.$4, fonts: m.$5);

  /// Whether [page] is a picture of words rather than text. One that is too broken to look at isn't.
  Future<bool> looksScanned(PdfDocument doc, int page) async => onEngine(_looksScanned, (await doc.address, page));
  static bool _looksScanned((int, int) m) {
    try {
      return withPage(docAt(m.$1), m.$2, scans.looksScanned);
    } on EngineException {
      return false;
    }
  }

  /// Whether the unseen text of a scanned [page] lies beside its words. See [scans.hasSlipped].
  Future<bool> hasSlipped(PdfDocument doc, int page) async => onEngine(_hasSlipped, (await doc.address, page));
  static bool _hasSlipped((int, int) m) => withPage(docAt(m.$1), m.$2, scans.hasSlipped);

  /// Writes a copy to [to] in which it lies under them. See [edits.settleScans].
  Future<int> settleScans({required String from, String? password, required List<int> pages, required String to}) =>
      _writing(to, _settle, (from, password, pages, to, fonts));
  static int _settle((String, String?, List<int>, String, FontPaths) m) =>
      edits.settleScans(from: m.$1, password: m.$2, pages: m.$3, to: m.$4, fonts: m.$5);

  /// Draws [page] for a text reader, turned [turns] quarters further than it is shown.
  Future<scans.ScanPicture> drawForReading(PdfDocument doc, int page, {int turns = 0}) async =>
      onEngine(_drawForReading, (await doc.address, page, turns));
  static scans.ScanPicture _drawForReading((int, int, int) m) => scans.drawForReading(docAt(m.$1), m.$2, turns: m.$3);

  /// Writes a copy to [to] in which the words of [readings] can be searched. See [scans.addReadings].
  Future<scans.Added> addReadings({
    required String from,
    String? password,
    required List<scans.PageReading> readings,
    bool turnsPages = true,
    required String to,
  }) => _writing(to, _addReadings, (from, password, readings, turnsPages, to));
  static scans.Added _addReadings((String, String?, List<scans.PageReading>, bool, String) m) =>
      scans.addReadings(from: m.$1, password: m.$2, readings: m.$3, turnsPages: m.$4, to: m.$5);

  /// Whether [doc] carries a digital signature, which only holds for as long as nothing in the file changes.
  Future<bool> isSigned(PdfDocument doc) async => onEngine(_isSigned, await doc.address);
  static bool _isSigned(int address) {
    final doc = docAt(address);
    // An empty field for one covers no part of the file.
    for (var i = 0; i < pdf.FPDF_GetSignatureCount(doc); i++) {
      if (pdf.FPDFSignatureObj_GetByteRange(pdf.FPDF_GetSignatureObject(doc, i), nullptr, 0) > 0) return true;
    }
    return false;
  }

  /// What the file says about itself, by plain-language label. Leaves out anything blank.
  Future<Map<String, String>> readDetails(PdfDocument doc) async => onEngine(_readDetails, await doc.address);
  static Map<String, String> _readDetails(int address) => using((a) {
    final doc = docAt(address);
    String meta(String tag) => readWide((b, n) => pdf.FPDF_GetMetaText(doc, a.bytes(tag), b.cast(), n)).trim();
    String date(String tag) {
      final d = marks.parsePdfDate(meta(tag));
      return d == null ? '' : d.toString().substring(0, 16);
    }

    return {
      'Title': meta('Title'),
      'Author': meta('Author'),
      'Subject': meta('Subject'),
      'Keywords': meta('Keywords'),
      'Application': meta('Creator').isEmpty ? meta('Producer') : meta('Creator'),
      'Created': date('CreationDate'),
    }..removeWhere((_, value) => value.isEmpty);
  });
}
