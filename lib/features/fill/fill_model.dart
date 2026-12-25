import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/widgets.dart';
import 'package:pdfrx/pdfrx.dart' hide PdfPoint, PdfRect;

import '../../engine/engine.dart';
import '../document/session.dart';
import '../viewer/page_moves.dart';
import '../viewer/page_spot.dart';
import 'signatures.dart';

/// Moves through a form's fields and fills them in.
class FillModel extends ChangeNotifier {
  FillModel(this.session, this.pdf, this.moves, {required this.onError}) {
    session.addListener(_sessionChanged);
    text.addListener(_textChanged);
  }

  final DocumentSession session;
  final PdfViewerController pdf;
  final PageMoves moves;
  final void Function(Object error) onError;

  // What there is to fill in --------------------------------------------------------------------------------------------

  List<PdfField> _sorted = const [], _stops = const [];
  Map<Object, List<PdfField>> _groups = const {};

  /// Places that show one answer share a name, as do the buttons of one question. Boxes to tick each stand alone.
  static Object _groupOf(PdfField f) =>
      f.name.isEmpty || f.type == FieldType.checkbox ? (f.name, f.page, f.rect) : f.name;

  void _sort() {
    final fields = session.fields;
    if (identical(fields, _sorted)) return;
    _sorted = fields;
    _groups = groupBy(fields.where((f) => f.isFillable), _groupOf);
    _stops = [
      for (final group in _groups.values)
        group.firstWhereOrNull((f) => f.type == FieldType.radio && f.checked) ?? group.first,
    ];
  }

  /// One field for each thing to fill in, in reading order.
  List<PdfField> get stops {
    _sort();
    return _stops;
  }

  bool get hasFields => stops.isNotEmpty;

  /// The buttons of the question [field] belongs to, or every place its answer shows.
  List<PdfField> alike(PdfField field) {
    _sort();
    return _groups[_groupOf(field)] ?? [field];
  }

  /// What is still empty, leaving out boxes that may well be meant to stay that way.
  List<PdfField> get blanks => [
    for (final f in stops)
      if ((f.required || f.type != FieldType.checkbox && !isLone(f)) && isBlank(f)) f,
  ];

  /// Whether anything is filled in.
  bool get isFilled => session.fields.any((f) => f.isFillable && !f.isEmpty);

  /// Whether [f] takes a number. Those that a total adds up do, even if the form doesn't say so.
  bool isNumber(PdfField f) =>
      f.rules.hint == FieldHint.number || session.fields.any((o) => o.rules.total?.uses(f.name) ?? false);

  /// Empty fields the form insists on.
  List<PdfField> get missing => stops.where((f) => f.required && isBlank(f)).toList();

  /// Fields with an answer that seems wrong, such as a day that doesn't exist.
  List<PdfField> get doubtful => stops.where((f) => f.rules.doubt(f.value, counts: isNumber(f)) != null).toList();

  bool isBlank(PdfField f) {
    if (wantsSignature(f)) return signatureIn(f) == null;
    return f.type == FieldType.radio ? alike(f).none((o) => o.checked) : f.isEmpty;
  }

  /// A single round button works like a box to tick. Some forms are made that way.
  bool isLone(PdfField f) => f.type == FieldType.radio && alike(f).length == 1;

  final _typeInstead = <Object>{};

  /// Whether [f] is to be signed rather than typed in.
  bool wantsSignature(PdfField f) =>
      f.type == FieldType.signature ||
      f.type == FieldType.text && f.rules.isSignature && f.value.isEmpty && !_typeInstead.contains(_groupOf(f));

  /// Takes the reader's word for it that [field] is not for a signature.
  void typeInstead(PdfField field) {
    _typeInstead.add(_groupOf(field));
    go(field);
  }

  /// The signature someone put in [field].
  Markup? signatureIn(PdfField field) => session
      .marksOn(field.page)
      .where((m) => m.type == MarkupType.signature)
      .firstWhereOrNull((m) => m.rect.overlaps(field.rect));

  /// The signature to put down, the half-drawn one on the pad, and the mark the last one became.
  Signature? signature;
  final pad = SignaturePad();
  String? lastSigned;

  // The field in hand ---------------------------------------------------------------------------------------------------

  // Fields are re-read after every change, so remember which one by name and place, not by instance.
  (String, int, PdfRect)? _at;

  /// Tells the field in hand from any other.
  Object? get place => _at;
  PdfField? get current => _at == null ? null : session.fields.firstWhereOrNull(_isCurrent);
  bool _isCurrent(PdfField f) => _at == (f.name, f.page, f.rect);

  bool _isTyped(PdfField f) => f.type == FieldType.text && !wantsSignature(f);

  /// Whether keys go into a field right now.
  bool get isTyping => switch (current) {
    final field? => _isTyped(field),
    null => false,
  };

  /// What's in the text field being typed into.
  final text = TextEditingController();

  /// What the document held when [text] was filled from it.
  String _loaded = '';

  /// Whether something is half typed that isn't in the document yet.
  bool get hasTyped => isTyping && text.text != current!.value;
  bool _hadTyped = false;

  void _textChanged() {
    if (hasTyped == _hadTyped) return;
    _hadTyped = hasTyped;
    notifyListeners();
  }

  PdfField? fieldAt(Offset at) {
    final spot = PageSpot.under(pdf, at);
    if (spot == null) return null;
    // Small tick boxes deserve a finger-sized target.
    return session.fields
        .where((f) => f.isFillable && f.page == spot.number && spot.box(f.rect).inflate(6).contains(at))
        .sortedBy((f) => (spot.box(f.rect).center - at).distance)
        .firstOrNull;
  }

  /// Moves to [field], bringing it into view. When [still] the page only moves if there is something to type.
  void go(PdfField field, {bool still = false}) {
    unawaited(commit());
    _at = (field.name, field.page, field.rect);
    _loaded = field.value;
    // Ready to write on, never with everything selected: one key would wipe what is there.
    text.value = TextEditingValue(
      text: _loaded,
      selection: .collapsed(offset: _loaded.length),
    );
    if (_isTyped(field)) {
      moves.reveal(field.page, field.rect, fontSize: sizeOf(field));
    } else if (!still) {
      moves.show(field.page, field.rect);
    }
    notifyListeners();
  }

  /// To the next field, or the one before. Comes round again at the end.
  void step(int by) {
    final field = current, all = stops;
    if (all.isEmpty) return;
    if (field == null) return goToBlank();
    final here = all.indexWhere((f) => _groupOf(f) == _groupOf(field));
    go(all[(here + by) % all.length]);
  }

  /// To the first empty field from the page in view on, or any field if all are filled in.
  void goToBlank() {
    final some = blanks.isEmpty ? stops : blanks;
    if (some.isNotEmpty) go(some.firstWhere((f) => f.page >= moves.page, orElse: () => some.first));
  }

  /// To the empty field after this one, the required ones before any others.
  void goOn() {
    final all = stops, here = current == null ? -1 : all.indexWhere((f) => _groupOf(f) == _groupOf(current!));
    final some = [missing, blanks, doubtful].firstWhere((fields) => fields.isNotEmpty, orElse: () => const []);
    if (some.isNotEmpty) go(some.firstWhere((f) => all.indexOf(f) > here, orElse: () => some.first));
  }

  /// To the first field that is empty but required, or has an answer that seems wrong.
  void goToMissing() {
    if (missing.firstOrNull ?? doubtful.firstOrNull case final field?) go(field);
  }

  /// To the next button of the same question, choosing it. False if this isn't one.
  bool choose(int by) {
    final field = current;
    if (field == null || field.type != FieldType.radio) return false;
    final group = alike(field), next = group[(group.indexWhere(_isCurrent) + by) % group.length];
    go(next);
    if (!next.checked) unawaited(fill(next, const FieldChange.checked(true)));
    return true;
  }

  /// Size, in points, to type at. Forms often leave it to the app by saying zero.
  static double sizeOf(PdfField f) =>
      f.fontSize > 0 ? f.fontSize : (f.multiline ? 11 : (f.rect.height * 0.62).clamp(6, 14).toDouble());

  /// Whether there is room for more than one line. Many forms allow lines in fields that can only show one.
  bool hasLines(PdfField f) => f.multiline && (f.rect.height > sizeOf(f) * 2.4 || f.value.contains(RegExp(r'[\r\n]')));

  /// Like the font forms are filled in with, so lines break where they will on the page.
  static final typeface = TextStyle(
    fontFamily: switch (defaultTargetPlatform) {
      TargetPlatform.windows => 'Arial',
      TargetPlatform.android => 'sans-serif',
      _ => 'Noto Sans',
    },
    fontFamilyFallback: const ['Noto Sans'],
    height: 1.2,
  );

  /// Whether what is typed is too long to show in its field.
  bool get overflows {
    final field = current;
    // Fields without a size of their own shrink the text until it fits.
    if (field == null || !_isTyped(field) || text.text.isEmpty || field.fontSize == 0) return false;
    // The page's font is a little narrower than ours.
    final width = field.rect.width - 4,
        words = TextPainter(
          text: TextSpan(
            text: text.text,
            style: TextStyle(fontFamily: 'Noto Sans', fontSize: field.fontSize * 0.94, height: 1.2),
          ),
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: field.multiline ? width : double.infinity);
    final over = field.multiline ? words.height > field.rect.height : words.width > width;
    words.dispose();
    return over;
  }

  // Filling in ----------------------------------------------------------------------------------------------------------

  /// Writes what was typed into the document.
  Future<void> commit() async {
    final field = current, typed = text.text;
    if (field == null || !_isTyped(field) || typed == field.value) return;
    await fill(field, FieldChange.text(typed));
  }

  /// Whether anything was filled in since the document was opened.
  bool get isUsed => _isUsed;
  bool _isUsed = false;

  Future<void> fill(PdfField field, FieldChange change) async {
    _isUsed = true;
    try {
      await session.fill(field, change);
    } catch (e) {
      onError(e);
    }
  }

  /// Writes [words] in [field], over anything half typed there.
  Future<void> write(PdfField field, String words) {
    if (_isCurrent(field)) {
      text.value = TextEditingValue(
        text: words,
        selection: .collapsed(offset: words.length),
      );
    }
    return fill(field, FieldChange.text(words));
  }

  (Object, DateTime)? _toggled;

  /// Ticks or unticks [field].
  Future<void> toggle(PdfField field) async {
    final before = _toggled, now = DateTime.now();
    _toggled = (_groupOf(field), now);
    // The second half of a double tap would undo the first.
    if (before != null && before.$1 == _groupOf(field) && now.difference(before.$2) < kDoubleTapTimeout) return;
    await fill(field, FieldChange.checked(!field.checked));
  }

  void leave() {
    if (_at == null) return;
    unawaited(commit());
    _at = null;
    notifyListeners();
  }

  void _sessionChanged() {
    final field = current;
    if (field != null && field.value != _loaded) {
      // Undo changed the field under the cursor. Anything typed since stays.
      if (text.text == _loaded) text.text = field.value;
      _loaded = field.value;
    }
    notifyListeners();
  }

  bool _disposed = false;

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    session.removeListener(_sessionChanged);
    text.dispose();
    super.dispose();
  }
}
