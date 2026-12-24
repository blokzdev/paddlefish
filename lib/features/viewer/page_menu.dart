import 'package:material_ui/material_ui.dart';

import '../../ui/link.dart';
import '../../ui/sheet.dart';
import '../../ui/tokens.dart';
import '../edit/edit_menu.dart';
import '../markup/markup_dock.dart';
import '../markup/tools.dart';
import 'links.dart';
import 'page_spot.dart';
import 'page_thumb.dart';
import 'reader_page.dart';
import 'viewer_model.dart';

/// What the dock has no room for when words are selected.
Future<void> showSelectionMenu(ViewerModel viewer, Rect from) async {
  final context = viewer.desk.currentContext!, all = viewer.pdf.textSelectionDelegate.selectAllText;
  final choice = await showChoices<Function()>(
    context,
    from: from,
    width: 260,
    choices: [
      if (!context.isWide)
        SheetChoice(() => viewer.markSelection(MarkTool.strikeout), MarkTool.strikeout.icon, 'Strike out'),
      if (!context.isRoomy) SheetChoice(viewer.redactSelection, Icons.visibility_off_outlined, 'Redact'),
      ?_searchFor(viewer),
      SheetChoice(all, Icons.select_all_rounded, 'Select all text'),
    ],
  );
  if (choice != null && context.mounted) await choice();
}

SheetChoice<Function()>? _searchFor(ViewerModel viewer) {
  if (viewer.selection.length != 1 || viewer.selectedText.length >= 80) return null;
  return SheetChoice(
    () async {
      final text = viewer.selectedText.replaceAll(RegExp(r'\s+'), ' ');
      await viewer.clearSelection();
      viewer.search.open(text);
    },
    Icons.search_rounded,
    'Search for this',
  );
}

/// The same menu from the keyboard, where a right-click on what is picked would open it, or in the middle of the pages.
Future<void> showMenuByKey(ViewerModel viewer) {
  final box = viewer.desk.currentContext!.findRenderObject()! as RenderBox, pdf = viewer.pdf;
  final mark = viewer.markup.selected, part = viewer.edit.picks.firstOrNull, words = viewer.selection.lastOrNull;
  final (page, rect) = mark != null
      ? (mark.page, mark.rect)
      : part != null
      ? (part.page, part.rect)
      : (words?.pageNumber ?? viewer.page, words?.bounds);
  final screen = Offset.zero & box.size, spot = rect == null ? null : PageSpot.of(pdf, page);
  final picked = spot?.box(rect!).center;
  final at = box.localToGlobal(picked != null && screen.contains(picked) ? picked : screen.center);
  return viewer.mode == ViewerMode.edit ? showEditMenu(viewer, at) : showPageMenu(viewer, at);
}

/// What a right-click offers: things to do with the mark under it, the selected words, or the page.
Future<void> showPageMenu(ViewerModel viewer, Offset at) async {
  // Opened from the pages themselves: whatever was clicked may be gone once something else is picked.
  final context = viewer.desk.currentContext!;
  final box = context.findRenderObject()! as RenderBox;
  final page = PageSpot.under(viewer.pdf, box.globalToLocal(at), reach: 12)?.number ?? viewer.page;
  final words = viewer.selection, mark = words.isEmpty ? viewer.markup.markAt(box.globalToLocal(at)) : null;
  if (mark != null) viewer.markup.select(mark);
  final url = mark == null && words.isEmpty ? await addressAt(viewer, box.globalToLocal(at)) : null;
  if (!context.mounted) return;
  final choice = await showChoices<Function()>(
    context,
    from: at & Size.zero,
    width: 260,
    choices: mark != null
        ? markChoices(context, viewer, mark)
        : words.isNotEmpty
        ? [
            SheetChoice(() => viewer.copySelection(context), Icons.copy_rounded, 'Copy'),
            for (final tool in const [MarkTool.highlight, MarkTool.underline, MarkTool.strikeout])
              SheetChoice(() => viewer.markSelection(tool), tool.icon, tool.label),
            SheetChoice(() => viewer.commentSelection(context), Icons.add_comment_outlined, 'Comment'),
            SheetChoice(viewer.editSelection, Icons.edit_note_rounded, 'Edit'),
            SheetChoice(viewer.redactSelection, Icons.visibility_off_outlined, 'Redact'),
            ?_searchFor(viewer),
          ]
        : [
            if (url != null) ...[
              SheetChoice(() => openLink(context, url), Icons.open_in_new_rounded, 'Open link'),
              SheetChoice(() => copyLink(context, url), Icons.link_rounded, 'Copy link'),
            ],
            if (viewer.canBookmark)
              viewer.bookmarks.contains(page)
                  ? SheetChoice(() => viewer.toggleBookmark(page), Icons.bookmark_rounded, 'Remove bookmark')
                  : SheetChoice(
                      () => viewer.toggleBookmark(page),
                      Icons.bookmark_outline_rounded,
                      'Bookmark this page',
                    ),
            SheetChoice(() => askPage(context, viewer), Icons.tag_rounded, 'Go to page'),
            SheetChoice(() => openReader(context, viewer), Icons.article_outlined, 'Reader view'),
            SheetChoice(viewer.pdf.textSelectionDelegate.selectAllText, Icons.select_all_rounded, 'Select all text'),
          ],
  );
  if (choice != null && context.mounted) await choice();
}
