/// Removes what a finished file says without showing it.
library;

import 'plain_pdf.dart';

/// Takes out the author, dates, thumbnails, attached files, scripts and editing leftovers.
///
/// [pages] had something redacted, so descriptions written for screen readers go there too. [words] are also blanked in
/// the outline and in any description elsewhere.
void scrub(PlainPdf file, {Set<int> pages = const {}, Set<String> words = const {}}) {
  final root = file.root;
  file.trailer.remove('/Info');
  file.trailer.remove('/ID');
  for (final value in file.objects.values) {
    final dict = value is PdfData ? value.dict : (value is Map<String, Object> ? value : null);
    if (dict == null) continue;
    // XMP metadata sits on the document and on single pictures. The others are private notes of the app that made it.
    dict
      ..remove('/Metadata')
      ..remove('/PieceInfo')
      ..remove('/Thumb')
      ..remove('/LastModified');
    if (dict['/S'] case PdfAtom(text: '/JavaScript')) dict['/JS'] = PdfText.of('');
  }
  root
    ..remove('/OpenAction')
    ..remove('/AA')
    ..remove('/Collection')
    ..remove('/SpiderInfo');
  file.dictOf(root['/Names'])
    ?..remove('/EmbeddedFiles')
    ..remove('/JavaScript');
  // A second copy of the form, answers included, that only old Acrobat versions read.
  file.dictOf(root['/AcroForm'])?.remove('/XFA');

  final numbers = {for (final (i, n) in file.pageNumbers.indexed) n: i + 1}, blanker = _Blanker(words);
  final onPages = {
    for (final n in file.pageNumbers)
      if (file.resolve(file.dictOf(PdfRef(n))!['/Annots']) case final List<Object> marks)
        for (final m in marks)
          if (m is PdfRef) m.number,
  };
  _outline(file, file.dictOf(root['/Outlines'])?['/First'], blanker, {});
  _descriptions(file, file.dictOf(root['/StructTreeRoot'])?['/K'], null, numbers, pages, blanker, onPages, {});
  file.dropUnused();
}

void _outline(PlainPdf file, Object? item, _Blanker blanker, Set<Object> seen) {
  for (var dict = file.dictOf(item); dict != null && seen.add(dict); dict = file.dictOf(dict['/Next'])) {
    final title = file.resolve(dict['/Title']);
    if (title is PdfText) dict['/Title'] = blanker.blank(title);
    _outline(file, dict['/First'], blanker, seen);
  }
}

/// Walks the tags that describe the document to screen readers.
void _descriptions(
  PlainPdf file,
  Object? node,
  int? page,
  Map<int, int> numbers,
  Set<int> pages,
  _Blanker blanker,
  Set<int> onPages,
  Set<Object> seen,
) {
  final value = file.resolve(node);
  if (value is List<Object>) {
    for (final v in value) {
      _descriptions(file, v, page, numbers, pages, blanker, onPages, seen);
    }
  }
  if (value is! Map<String, Object> || !seen.add(value)) return;
  // A tag can hold on to a mark or link that was taken off its page.
  if (value['/Obj'] case PdfRef(:final number) when !onPages.contains(number) && file.objects[number] is! PdfData) {
    value.remove('/Obj');
  }
  final here = value['/Pg'] is PdfRef ? numbers[(value['/Pg']! as PdfRef).number] : page;
  for (final key in const ['/ActualText', '/Alt', '/E', '/T']) {
    final text = file.resolve(value[key]);
    if (text is! PdfText) continue;
    here == null || pages.contains(here) ? value.remove(key) : value[key] = blanker.blank(text);
  }
  _descriptions(file, value['/K'], here, numbers, pages, blanker, onPages, seen);
}

class _Blanker {
  _Blanker(Set<String> words)
    : _patterns = [
        for (final w in words)
          if (w.trim().length > 2) RegExp(RegExp.escape(w.trim()), caseSensitive: false, unicode: true),
      ];
  final List<RegExp> _patterns;

  PdfText blank(PdfText text) {
    final before = text.words;
    final after = _patterns.fold(before, (s, p) => s.replaceAllMapped(p, (m) => '█' * m[0]!.length));
    return after == before ? text : PdfText.of(after);
  }
}
