/// Reads a document's outline, its list of chapters, and keeps it true when pages go.
library;

import 'dart:ffi';
import 'dart:io';
import 'dart:math';

import 'package:pdfrx_engine/pdfrx_engine.dart' show PdfDest, PdfDestCommand, PdfOutlineNode;

import 'native.dart';
import 'plain_pdf.dart';

/// The outline of [doc]. pdfrx can read it too, but never stops when a broken one goes in circles.
List<PdfOutlineNode> readChapters(FPDF_DOCUMENT doc) {
  final seen = <int>{};
  List<PdfOutlineNode> under(FPDF_BOOKMARK parent, int depth) {
    final found = <PdfOutlineNode>[];
    if (depth > 50) return found;
    var at = pdf.FPDFBookmark_GetFirstChild(doc, parent);
    while (at != nullptr && seen.add(at.address)) {
      final entry = at;
      found.add(
        PdfOutlineNode(
          title: readWide((to, bytes) => pdf.FPDFBookmark_GetTitle(entry, to.cast(), bytes)),
          dest: _destOf(doc, pdf.FPDFBookmark_GetDest(doc, entry)),
          children: under(entry, depth + 1),
        ),
      );
      at = pdf.FPDFBookmark_GetNextSibling(doc, entry);
    }
    return found;
  }

  return under(nullptr, 0);
}

/// Where [dest] leads. Its page is 0 if that is not in the document.
PdfDest? _destOf(FPDF_DOCUMENT doc, FPDF_DEST dest) => dest == nullptr
    ? null
    : using((a) {
        final count = a<UnsignedLong>(), numbers = a<FS_FLOAT>(4);
        final view = pdf.FPDFDest_GetView(dest, count, numbers);
        return PdfDest(pdf.FPDFDest_GetDestPageIndex(doc, dest) + 1, PdfDestCommand.values[view], [
          for (var i = 0; i < count.value; i++) numbers[i],
        ]);
      });

/// Mends the outline of the file at [path], which had the chapters [before] and [count] pages, until all but those in
/// [now] went. That says which number each has now. A chapter that lost its first page leads to the next one it still
/// has. One without pages goes, name and all.
void mendChapters(String path, List<PdfOutlineNode> before, int count, Map<int, int> now) {
  final file = PlainPdf.parse(File(path).readAsBytesSync()), pages = file.pageNumbers;
  final top = file.dictOf(file.root['/Outlines']);
  if (top == null) return;
  Iterable<PdfOutlineNode> andInside(PdfOutlineNode c) => [c].followedBy(c.children.expand(andInside));
  int pageOf(PdfOutlineNode c) => c.dest?.pageNumber ?? 0;
  final inOrder = [for (final c in before) ...andInside(c)];
  // Two entries can say the same and still be two.
  final places = Map<PdfOutlineNode, int>.identity();
  for (final (i, c) in inOrder.indexed) {
    places[c] = i;
  }

  /// The first page left of [c], or null.
  int? left(PdfOutlineNode c) {
    final from = pageOf(c);
    // It ends where the next one outside it starts.
    final after = inOrder.skip(places[c]! + andInside(c).length).where((n) => pageOf(n) >= from).firstOrNull;
    final end = after == null ? count + 1 : max(from + 1, pageOf(after));
    for (var p = from; p < end; p++) {
      if (now[p] case final page?) return page;
    }
    return c.children.map(left).nonNulls.firstOrNull;
  }

  /// Mends what is listed under [parent] and returns how many entries show there.
  int mend(Map<String, Object> parent, List<PdfOutlineNode> chapters) {
    final kept = <PdfRef>[];
    var showing = 0;
    Object? at = parent['/First'];
    for (final c in chapters) {
      final entry = file.dictOf(at);
      if (at is! PdfRef || entry == null) break;
      final leads = pageOf(c) > 0, below = mend(entry, c.children), to = leads ? left(c) : null;
      if (to != null && !now.containsKey(pageOf(c))) {
        const stay = PdfAtom('null');
        entry
          ..remove('/A')
          ..['/Dest'] = [PdfRef(pages[to - 1]), const PdfAtom('/XYZ'), stay, stay, stay];
      }
      // Headings that never led anywhere themselves stay for what is under them.
      if (to != null || below > 0 || !leads && c.children.isEmpty) {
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
