/// Removes what a finished file says without showing it.
library;

import 'dart:convert';

import 'package:pdfrx_engine/pdfrx_engine.dart' show PdfOutlineNode;

import '../core/letters.dart';
import 'plain_pdf.dart';
import 'tidy.dart';

/// Takes out the author, dates, thumbnails, attached files, scripts and editing leftovers.
///
/// [covered] is what was redacted, by page, so descriptions written for screen readers go there too, and [chapters] that
/// lead there lose the same words. Those among them that say something anywhere are [words]. They are blanked wherever
/// the file has them outside its pages: in chapters, descriptions, and the names of fields, links and people. Links whose
/// address holds one of them go, [parts] of names included, as nobody sees where a link leads. Returns how many did.
int scrub(
  PlainPdf file, {
  Map<int, Set<String>> covered = const {},
  Set<String> words = const {},
  Set<String> parts = const {},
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
  final links = _telltaleLinks(file, _Addresses({...words, ...parts}));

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
  return links;
}

/// Takes away whatever leads to an address that tells what was redacted: whole links, and what buttons and chapters do.
int _telltaleLinks(PlainPdf file, _Addresses addresses) {
  bool tells(Object? value) => _texts(file, value, {}).any(addresses.tell);
  var gone = 0;
  for (final n in file.pageNumbers) {
    if (file.resolve(file.dictOf(PdfRef(n))!['/Annots']) case final List<Object> marks) {
      final before = marks.length;
      marks.removeWhere((m) {
        final link = file.dictOf(m);
        if ('${link?['/Subtype']}' != '/Link' || !_actions.any((key) => tells(link![key]))) return false;
        _actions.forEach(link!.remove);
        return true;
      });
      gone += before - marks.length;
    }
  }
  for (final o in file.objects.values) {
    if (o is! Map<String, Object>) continue;
    for (final key in _actions) {
      if (o.containsKey(key) && tells(o[key])) {
        o.remove(key);
        gone++;
      }
    }
  }
  if (tells(file.root['/URI'])) file.root.remove('/URI');
  return gone;
}

/// Where a file keeps what happens on a tap, or when something is entered or left.
const _actions = ['/A', '/AA', '/PA'];

/// The addresses, files and places that [action] names, and those of the actions after it.
Iterable<String> _texts(PlainPdf file, Object? action, Set<Object> seen) sync* {
  final value = file.resolve(action);
  if (value is PdfText) yield value.words;
  if (value is List<Object>) {
    for (final v in value) {
      yield* _texts(file, v, seen);
    }
  }
  if (value is! Map<String, Object> || !seen.add(value)) return;
  final isAction = value.containsKey('/S');
  for (final MapEntry(:key, value: v) in value.entries) {
    // Only an action's own words, not the pages it points to.
    final isNamed = const {'/URI', '/F', '/UF', '/Base', '/Win', '/Next', '/N', '/P', '/Desc'}.contains(key);
    if (isNamed || file.resolve(v) is PdfText || !isAction && file.dictOf(v)?['/S'] is PdfAtom) {
      yield* _texts(file, v, seen);
    }
  }
}

/// Finds words in addresses, which are written in their own way: "Bram.Otterbein@", "bram-otterbein", "tel:+15550132".
class _Addresses {
  _Addresses(Iterable<String> words)
    : _words = [for (final w in words) Loose(w)],
      _solid = [for (final w in words) Loose(w.replaceAll(_sign, ''))],
      _numbers = [for (final w in words) w.replaceAll(RegExp(r'\D'), '')];
  final List<Loose> _words, _solid;
  final List<String> _numbers;
  static final _sign = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

  bool tell(String address) {
    // Whatever is written as "%20" or the like, even where it breaks the rules.
    final plain = utf8.decode([
      for (final m in RegExp('%([0-9a-fA-F]{2})|[^%]+|%').allMatches(address))
        ...m[1] == null ? utf8.encode(m[0]!) : [int.parse(m[1]!, radix: 16)],
    ], allowMalformed: true);
    final spaced = plain.replaceAll(_sign, ' '), number = plain.replaceAll(RegExp(r'\D'), '');
    return _words.any((w) => w.isIn(plain)) ||
        _solid.any((w) => w.isIn(spaced)) ||
        // A number may go without the code of its country.
        plain.startsWith(RegExp('(tel|sms):', caseSensitive: false)) &&
            number.length > 5 &&
            _numbers.any((n) => n.endsWith(number));
  }
}

/// What comments and form answers say, by page. It shows, but isn't part of the text of the page.
Map<int, String> saidOnTop(PlainPdf file) => {
  for (final (i, n) in file.pageNumbers.indexed)
    if (file.resolve(file.dictOf(PdfRef(n))!['/Annots']) case final List<Object> marks)
      i + 1: [
        for (final m in marks)
          if (file.dictOf(m) case final mark?)
            for (final key in const ['/Contents', '/V'])
              for (final text in _said(file, mark, key)) text,
      ].join(' | '),
};

/// The value of [key], which a field may have from those above it.
Iterable<String> _said(PlainPdf file, Map<String, Object> mark, String key) {
  Map<String, Object>? at = mark;
  for (var up = 0; at != null && up < 32; up++) {
    final value = file.resolve(at[key]);
    if (value is PdfText) return [value.words];
    if (value is List<Object>) {
      return [
        for (final v in value.map(file.resolve))
          if (v is PdfText) v.words,
      ];
    }
    if (key != '/V') break;
    at = file.dictOf(at['/Parent']);
  }
  return const [];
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

/// Blanks the names that forms, links, layers and comments go by. They show in other apps, or to screen readers.
void _names(Object? value, _Blanker blanker) {
  if (value is PdfData) return _names(value.dict, blanker);
  if (value is List<Object>) {
    for (final v in value) {
      if (v is Map || v is List) _names(v, blanker);
    }
  }
  if (value is! Map<String, Object>) return;
  // What a comment says can be seen, and is reported. What a link says can't.
  final isLink = '${value['/Subtype']}' == '/Link';
  for (final MapEntry(:key, value: v) in value.entries.toList()) {
    if (v is PdfText) {
      const names = {'/T', '/TU', '/TM', '/Dest', '/D', '/Name', '/P', '/Subj', '/Desc'};
      if (names.contains(key) || isLink && key == '/Contents') value[key] = blanker.blank(v);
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

String _squash(String s) => plainLetters(s).replaceAll(RegExp(r'\s+'), '');

/// Words to look for, whatever their capitals and accents and however the lines break. Short ones only count as whole words.
class Loose {
  Loose(String words) : _pattern = _of(words.replaceAll(RegExp(r'\s+'), ''));
  final RegExp? _pattern;

  static RegExp? _of(String solid) {
    if (solid.length < 2) return null;
    final source = solid.runes.map((r) => anyFormOf(String.fromCharCode(r))).join(r'\s*');
    final edged = solid.length > 4 ? source : '(?<![\\p{L}\\d])$source(?![\\p{L}\\d])';
    return RegExp(edged, caseSensitive: false, unicode: true);
  }

  bool isIn(String text) => _pattern != null && text.contains(_pattern);
  String replaceIn(String text, String Function(String found) by) =>
      _pattern == null ? text : text.replaceAllMapped(_pattern, (m) => by(m[0]!));
}
