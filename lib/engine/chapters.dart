/// Keeps a document's outline, its list of chapters, true when pages go.
library;

import 'dart:ffi';
import 'dart:io';
import 'dart:math';

import 'native.dart';
import 'plain_pdf.dart';

/// An entry of the outline: the page it leads to, counted from 0 and below that if it leads to none, and what is
/// listed under it.
class Chapter {
  const Chapter(this.page, this.inside);
  final int page;
  final List<Chapter> inside;

  Iterable<Chapter> get andInside => [this].followedBy(inside.expand((c) => c.andInside));
}

List<Chapter> readChapters(FPDF_DOCUMENT doc) {
  final seen = <int>{};
  List<Chapter> under(FPDF_BOOKMARK parent) {
    final found = <Chapter>[];
    var at = pdf.FPDFBookmark_GetFirstChild(doc, parent);
    // A broken outline can go in circles.
    while (at != nullptr && seen.add(at.address)) {
      final to = pdf.FPDFBookmark_GetDest(doc, at);
      found.add(Chapter(to == nullptr ? -1 : pdf.FPDFDest_GetDestPageIndex(doc, to), under(at)));
      at = pdf.FPDFBookmark_GetNextSibling(doc, at);
    }
    return found;
  }

  return under(nullptr);
}

/// Mends the outline of the file at [path], which had the chapters [before] and [count] pages, until all but those in
/// [now] went. That says where each page is now, counted from 0. A chapter that lost its first page leads to the next
/// one it still has. One without pages goes, name and all.
void mendChapters(String path, List<Chapter> before, int count, Map<int, int> now) {
  final file = PlainPdf.parse(File(path).readAsBytesSync()), pages = file.pageNumbers;
  final top = file.dictOf(file.root['/Outlines']);
  if (top == null) return;
  final inOrder = [for (final c in before) ...c.andInside];

  /// The first page left of [c], or null.
  int? left(Chapter c) {
    // It ends where the next one outside it starts.
    final after = inOrder.skip(inOrder.indexOf(c) + c.andInside.length).where((n) => n.page >= c.page).firstOrNull;
    final end = after == null ? count : max(c.page + 1, after.page);
    return [for (var p = c.page; p < end; p++) ?now[p]].firstOrNull;
  }

  /// Mends what is listed under [parent] and returns how many entries show there.
  int mend(Map<String, Object> parent, List<Chapter> chapters) {
    final kept = <PdfRef>[];
    var showing = 0;
    Object? at = parent['/First'];
    for (final c in chapters) {
      final entry = file.dictOf(at);
      if (at is! PdfRef || entry == null) break;
      final below = mend(entry, c.inside), to = c.page < 0 ? null : left(c);
      if (to != null && !now.containsKey(c.page)) {
        const stay = PdfAtom('null');
        entry
          ..remove('/A')
          ..['/Dest'] = [PdfRef(pages[to]), const PdfAtom('/XYZ'), stay, stay, stay];
      }
      // Headings that never led anywhere themselves stay for what is under them.
      if (to != null || below > 0 || c.page < 0 && c.inside.isEmpty) {
        kept.add(at);
        showing += 1 + (asNumber(file.resolve(entry['/Count'])) > 0 ? below : 0);
      }
      at = entry['/Next'];
    }
    if (kept.isEmpty) {
      parent
        ..remove('/First')
        ..remove('/Last')
        ..remove('/Count');
      return 0;
    }
    for (final (i, ref) in kept.indexed) {
      final entry = file.dictOf(ref)!;
      i == 0 ? entry.remove('/Prev') : entry['/Prev'] = kept[i - 1];
      i == kept.length - 1 ? entry.remove('/Next') : entry['/Next'] = kept[i + 1];
    }
    final isClosed = asNumber(file.resolve(parent['/Count'])) < 0;
    parent
      ..['/First'] = kept.first
      ..['/Last'] = kept.last
      ..['/Count'] = PdfAtom('${isClosed ? -showing : showing}');
    return showing;
  }

  if (mend(top, before) == 0) {
    file.root.remove('/Outlines');
    if ('${file.resolve(file.root['/PageMode'])}' == '/UseOutlines') file.root.remove('/PageMode');
  }
  file.dropUnused();
  File(path).writeAsBytesSync(file.write(), flush: true);
}
