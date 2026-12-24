/// Removes what a finished file says without showing it.
library;

import 'package:pdfrx_engine/pdfrx_engine.dart' show PdfOutlineNode;

import 'plain_pdf.dart';
import 'tidy.dart';

/// Takes out the author, dates, thumbnails, attached files, scripts and editing leftovers.
///
/// [covered] is what was redacted, by page, so descriptions written for screen readers go there too, and [chapters] that
/// lead there lose the same words. Those among them that say something anywhere are [words]. They are blanked wherever
/// the file has them outside its pages: in chapters, descriptions, and the names of fields, links and people.
void scrub(
  PlainPdf file, {
  Map<int, Set<String>> covered = const {},
  Set<String> words = const {},
  List<PdfOutlineNode> chapters = const [],
}) {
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
  // The second copy of a form has the answers as well.
  file.dictOf(root['/AcroForm'])?.remove('/XFA');
  keepOneForm(file);

  final numbers = {for (final (i, n) in file.pageNumbers.indexed) n: i + 1}, blanker = _Blanker(words);
  final onPages = {
    for (final n in file.pageNumbers)
      if (file.resolve(file.dictOf(PdfRef(n))!['/Annots']) case final List<Object> marks)
        for (final m in marks)
          if (m is PdfRef) m.number,
  };
  _outline(file, file.dictOf(root['/Outlines'])?['/First'], chapters, blanker, covered, {});
  final pages = covered.keys.toSet();
  _descriptions(file, file.dictOf(root['/StructTreeRoot'])?['/K'], null, numbers, pages, blanker, onPages, {});
  if (words.isNotEmpty) {
    for (final o in file.objects.values) {
      _names(o, blanker);
    }
  }
  file.dropUnused();
}

void _outline(
  PlainPdf file,
  Object? item,
  List<PdfOutlineNode> chapters,
  _Blanker blanker,
  Map<int, Set<String>> covered,
  Set<Object> seen,
) {
  var i = 0;
  for (var dict = file.dictOf(item); dict != null && seen.add(dict); dict = file.dictOf(dict['/Next'])) {
    final chapter = chapters.elementAtOrNull(i++), title = file.resolve(dict['/Title']);
    if (title is PdfText) {
      final here = covered[chapter?.dest?.pageNumber] ?? const {};
      dict['/Title'] = here.any((line) => _isMostly(title.words, line))
          ? PdfText.of('█' * title.words.length)
          : _Blanker(here).blank(blanker.blank(title));
    }
    _outline(file, dict['/First'], chapter?.children ?? const [], blanker, covered, seen);
  }
}

/// Whether hardly anything of [title] is left without [line].
bool _isMostly(String title, String line) {
  final all = _squash(title), gone = _squash(line);
  return all.isNotEmpty && (gone.contains(all) || all.contains(gone) && gone.length > all.length * 0.7);
}

/// Blanks the names that forms, links and comments go by. They show in other apps, or to screen readers.
void _names(Object? value, _Blanker blanker) {
  if (value is PdfData) return _names(value.dict, blanker);
  if (value is List<Object>) {
    for (final v in value) {
      if (v is Map || v is List) _names(v, blanker);
    }
  }
  if (value is! Map<String, Object>) return;
  for (final MapEntry(:key, value: v) in value.entries.toList()) {
    if (v is PdfText) {
      if (const {'/T', '/TU', '/TM', '/Dest', '/D'}.contains(key)) value[key] = blanker.blank(v);
    } else if (v is List<Object> && const {'/Names', '/Limits'}.contains(key)) {
      value[key] = [for (final n in v) n is PdfText ? blanker.blank(n) : n];
    } else {
      _names(v, blanker);
    }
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
  _Blanker(Iterable<String> words) : _words = [for (final w in words) Loose(w)];
  final List<Loose> _words;

  PdfText blank(PdfText text) {
    final before = text.words;
    final after = _words.fold(before, (s, w) => w.replaceIn(s, (found) => '█' * found.length));
    return after == before ? text : PdfText.of(after);
  }
}

String _squash(String s) => s.toLowerCase().replaceAll(RegExp(r'\s+'), '');

/// Words to look for, whatever their capitals and however the lines break. Short ones only count as whole words.
class Loose {
  Loose(String words) : _pattern = _of(words.replaceAll(RegExp(r'\s+'), ''));
  final RegExp? _pattern;

  static RegExp? _of(String solid) {
    if (solid.length < 2) return null;
    final source = solid.runes.map((r) => RegExp.escape(String.fromCharCode(r))).join(r'\s*');
    final edged = solid.length > 4 ? source : '(?<![\\p{L}\\d])$source(?![\\p{L}\\d])';
    return RegExp(edged, caseSensitive: false, unicode: true);
  }

  bool isIn(String text) => _pattern != null && text.contains(_pattern);
  String replaceIn(String text, String Function(String found) by) =>
      _pattern == null ? text : text.replaceAllMapped(_pattern, (m) => by(m[0]!));
}
