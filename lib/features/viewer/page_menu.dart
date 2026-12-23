import 'package:material_ui/material_ui.dart';

import '../../ui/sheet.dart';
import '../markup/markup_dock.dart';
import '../markup/tools.dart';
import 'page_spot.dart';
import 'page_thumb.dart';
import 'reader_page.dart';
import 'viewer_model.dart';

/// What a right-click offers: things to do with the mark under it, the selected words, or the page.
Future<void> showPageMenu(ViewerModel viewer, Offset at) async {
  // Opened from the pages themselves: whatever was clicked may be gone once something else is picked.
  final context = viewer.desk.currentContext!;
  final box = context.findRenderObject()! as RenderBox;
  final page = PageSpot.under(viewer.pdf, box.globalToLocal(at), reach: 12)?.number ?? viewer.page;
  final words = viewer.selection, mark = words.isEmpty ? viewer.markup.markAt(box.globalToLocal(at)) : null;
  if (mark != null) viewer.markup.select(mark);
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
            if (words.length == 1 && viewer.selectedText.length < 80)
              SheetChoice(
                () async {
                  final text = viewer.selectedText.replaceAll(RegExp(r'\s+'), ' ');
                  await viewer.clearSelection();
                  viewer.search.open(text);
                },
                Icons.search_rounded,
                'Search for this',
              ),
          ]
        : [
            viewer.bookmarks.contains(page)
                ? SheetChoice(() => viewer.toggleBookmark(page), Icons.bookmark_rounded, 'Remove bookmark')
                : SheetChoice(() => viewer.toggleBookmark(page), Icons.bookmark_outline_rounded, 'Bookmark this page'),
            SheetChoice(() => askPage(context, viewer), Icons.tag_rounded, 'Go to page'),
            SheetChoice(() => openReader(context, viewer), Icons.article_outlined, 'Reader view'),
            SheetChoice(viewer.pdf.textSelectionDelegate.selectAllText, Icons.select_all_rounded, 'Select all text'),
          ],
  );
  if (choice != null && context.mounted) await choice();
}
