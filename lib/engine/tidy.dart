/// Keeps what a document says about its pages true once some of them, or things on them, are gone.
///
/// PDFium takes a page out, or a box off a page. The document's own lists of fields and descriptions still name them then,
/// along with everything that was filled in there.
library;

import 'plain_pdf.dart';

/// Marks a box that was redacted, for [tidyFields] to see.
const redactedMark = 'PaddlefishGone';

/// Takes fields that show on no page any more out of the form, answers and all. What stood in a box with a
/// [redactedMark] goes from everywhere the same field shows. Fields that never had a box, which forms use to work things
/// out, go too unless this [keepsHidden] ones.
void tidyFields(PlainPdf file, {required bool keepsHidden}) {
  final marked = [
    for (final o in file.objects.values)
      if (o is Map<String, Object> && o.containsKey('/$redactedMark')) o,
  ];
  for (final box in marked) {
    _forget(file, box);
  }
  final shown = _onPages(file), gone = <int>{}, seen = <int>{};
  late bool Function(Object? ref) isLeft;
  List<Object> left(Object? refs) => [
    for (final ref in file.resolve(refs) as List<Object>? ?? const <Object>[])
      if (isLeft(ref)) ref,
  ];
  isLeft = (ref) {
    final field = file.dictOf(ref);
    if (field == null || ref is! PdfRef || !seen.add(ref.number)) return false;
    final kids = file.resolve(field['/Kids']);
    final bool stays;
    if (kids is List<Object> && kids.isNotEmpty) {
      final some = left(kids);
      field['/Kids'] = some;
      stays = some.isNotEmpty;
    } else {
      stays = shown.contains(ref.number) || keepsHidden && !field.containsKey('/Rect');
    }
    if (!stays) {
      gone.add(ref.number);
      // Other lists, such as the order of adding up, may name it too.
      field.clear();
    }
    return stays;
  };
  if (file.dictOf(file.root['/AcroForm']) case final form?) {
    form['/Fields'] = left(form['/Fields']);
    if (file.resolve(form['/CO']) case final List<Object> order) {
      form['/CO'] = [
        for (final ref in order)
          if (ref is! PdfRef || !gone.contains(ref.number)) ref,
      ];
    }
  }
  for (final box in marked) {
    box.clear();
  }
}

/// Clears the answer that [box] showed. Often it stands above the box, for all the boxes that show it.
void _forget(PlainPdf file, Map<String, Object> box) {
  final state = '${file.resolve(box['/AS'])}', above = file.dictOf(box['/Parent']);
  if ('${file.inherited(box, '/FT')}' == '/Btn') {
    // One of several to choose from says nothing about the others, unless it was the one.
    if (state == '/Off' || state == 'null') return;
    for (final other in _boxesOf(file, above)) {
      if ('${file.resolve(other['/AS'])}' == state) other['/AS'] = const PdfAtom('/Off');
    }
  } else if (!box.containsKey('/T')) {
    for (final other in _boxesOf(file, above)) {
      other.remove('/AP');
    }
  }
  var depth = 0;
  for (Map<String, Object>? at = box; at != null && depth++ < 50; at = file.dictOf(at['/Parent'])) {
    for (final key in const ['/V', '/DV', '/RV', '/I']) {
      at.remove(key);
    }
  }
}

Iterable<Map<String, Object>> _boxesOf(PlainPdf file, Map<String, Object>? field) => [
  for (final kid in file.resolve(field?['/Kids']) as List<Object>? ?? const <Object>[]) ?file.dictOf(kid),
];

/// The object numbers of all marks, links and boxes that are on a page.
Set<int> _onPages(PlainPdf file) => {
  for (final n in file.pageNumbers)
    if (file.resolve(file.dictOf(PdfRef(n))!['/Annots']) case final List<Object> marks)
      for (final m in marks)
        if (m is PdfRef) m.number,
};

/// Takes out what the tags for screen readers say of pages that are gone. In a long document that can be more than one
/// page of it holds.
void tidyTags(PlainPdf file) {
  final pages = file.pageNumbers.toSet(), seen = Set<Object>.identity();

  /// Whether [node] is about a page that is left. Null if it doesn't say.
  bool? isLeft(Object? node, int? page) {
    final value = file.resolve(node);
    if (value is! Map<String, Object>) return page == null ? null : pages.contains(page);
    if (!seen.add(value)) return null;
    final here = value['/Pg'] is PdfRef ? (value['/Pg']! as PdfRef).number : page, kids = file.resolve(value['/K']);
    bool? stays;
    if (kids is List<Object>) {
      final some = [
        for (final kid in kids)
          if (isLeft(kid, here) case final is_ when is_ != false) (kid, is_),
      ];
      value['/K'] = [for (final (kid, _) in some) kid];
      stays = some.any((s) => s.$2 ?? false) ? true : (some.isEmpty && kids.isNotEmpty ? false : null);
    } else {
      stays = isLeft(kids, here);
    }
    if (stays == false) value.clear();
    return stays;
  }

  if (file.dictOf(file.root['/StructTreeRoot']) case final top?) {
    if (file.resolve(top['/K']) case final List<Object> kids) {
      top['/K'] = [
        for (final kid in kids)
          if (isLeft(kid, null) != false) kid,
      ];
    } else {
      isLeft(top['/K'], null);
    }
  }
}

/// Many official forms come twice in one file. Only Acrobat reads the second copy, and prefers it, so the answers that were
/// filled in here would not show there. They may also come with a permit for older versions of Acrobat Reader, which a
/// changed file no longer has, and which warns about that whenever it is opened.
void keepOneForm(PlainPdf file) {
  final root = file.root, form = file.dictOf(root['/AcroForm']), fields = file.resolve(form?['/Fields']);
  // Some are nothing but that second copy.
  if (fields is List<Object> && fields.isNotEmpty && '${file.resolve(root['/NeedsRendering'])}' != 'true') {
    form!.remove('/XFA');
  }
  final permits = file.dictOf(root['/Perms'])
    ?..remove('/UR')
    ..remove('/UR3');
  if (permits != null && permits.isEmpty) root.remove('/Perms');
}
