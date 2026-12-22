import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter/widgets.dart' show ChangeNotifier, Offset, TextEditingController;
import 'package:pdfrx/pdfrx.dart' hide PdfPoint, PdfRect;

import '../../engine/engine.dart';
import '../document/session.dart';
import '../viewer/page_spot.dart';

/// Moves through a form's fields and fills them in.
class FillModel extends ChangeNotifier {
  FillModel(this.session, this.pdf, {required this.reveal, required this.onError}) {
    session.addListener(_sessionChanged);
  }

  final DocumentSession session;
  final PdfViewerController pdf;
  final void Function(int page, PdfRect area, {double fontSize}) reveal;
  final void Function(Object error) onError;

  List<PdfField> get _stops => session.fields.where((f) => f.isFillable).toList();
  bool get hasFields => _stops.isNotEmpty;

  // Fields are re-read after every change, so remember which one by name and place, not by instance.
  (String, int, PdfRect)? _at;
  PdfField? get current => _at == null ? null : session.fields.firstWhereOrNull(_isCurrent);
  bool _isCurrent(PdfField f) => _at == (f.name, f.page, f.rect);

  /// What's in the text field being typed into.
  final text = TextEditingController();

  /// What the document held when [text] was filled from it.
  String _loaded = '';

  PdfField? fieldAt(Offset at) {
    final spot = PageSpot.under(pdf, at);
    if (spot == null) return null;
    // Small tick boxes deserve a finger-sized target.
    return _stops
        .where((f) => f.page == spot.number && spot.box(f.rect).inflate(6).contains(at))
        .sortedBy((f) => (spot.box(f.rect).center - at).distance)
        .firstOrNull;
  }

  /// Moves to [field], bringing it into view.
  void go(PdfField field) {
    unawaited(commit());
    _at = (field.name, field.page, field.rect);
    text.text = _loaded = field.value;
    text.selection = .collapsed(offset: text.text.length);
    reveal(field.page, field.rect, fontSize: field.type == FieldType.text ? sizeOf(field) : 0);
    notifyListeners();
  }

  /// To the next field, or the one before. Comes round again at the end.
  void step(int by) {
    final stops = _stops;
    if (stops.isEmpty) return;
    final here = stops.indexWhere(_isCurrent);
    go(stops[here < 0 ? (by > 0 ? 0 : stops.length - 1) : (here + by) % stops.length]);
  }

  (int, int)? get progress {
    final here = _stops.indexWhere(_isCurrent);
    return here < 0 ? null : (here + 1, _stops.length);
  }

  /// Size, in points, to type at. Forms often leave it to the app by saying zero.
  static double sizeOf(PdfField f) =>
      f.fontSize > 0 ? f.fontSize : (f.multiline ? 11 : (f.rect.height * 0.62).clamp(6, 14).toDouble());

  /// Writes what was typed into the document.
  Future<void> commit() async {
    final field = current, typed = text.text;
    if (field == null || field.type != FieldType.text || typed == field.value) return;
    await fill(field, FieldChange.text(typed));
  }

  Future<void> fill(PdfField field, FieldChange change) async {
    try {
      await session.fill(field, change);
    } catch (e) {
      onError(e);
    }
  }

  Future<void> toggle(PdfField field) =>
      // A radio button can only be turned off by choosing another.
      field.type == FieldType.radio && field.checked
      ? Future.value()
      : fill(field, FieldChange.checked(!field.checked));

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
