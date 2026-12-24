import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart' hide PdfPoint, PdfRect;

import '../../ui/following_list.dart';
import '../../ui/sheet.dart';
import '../../ui/tokens.dart';
import 'viewer_model.dart';

/// Lists the matches: beside the pages on wide screens, else over them, at [from] if there is space for a card.
void showMatches(BuildContext context, {required Rect from}) {
  final viewer = context.viewer;
  if (context.isWide) return viewer.toggleMatches();
  viewer.search.focus.unfocus();
  showSheet<void>(
    context,
    from: from,
    builder: (context) => ViewerScope(
      viewer: viewer,
      child: UntilWide(
        onWide: () => viewer.search.listed ? null : viewer.toggleMatches(),
        child: FractionallySizedBox(heightFactor: 0.7, child: SearchResults(onPicked: () => Navigator.pop(context))),
      ),
    ),
  );
}

/// Every match with the words around it.
class SearchResults extends StatelessWidget {
  const SearchResults({super.key, this.onPicked});
  final VoidCallback? onPicked;

  @override
  Widget build(BuildContext context) {
    final search = context.viewer.search, matches = search.matches;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(Gap.xl, onPicked == null ? Gap.s : 0, Gap.s, Gap.xs),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  matches.isEmpty
                      ? (search.isDone || !search.hasWords ? 'No matches' : 'Searching')
                      : matches.length == 1
                      ? '1 match'
                      : '${matches.length} matches',
                  style: context.text.titleMedium,
                ),
              ),
              if (onPicked == null)
                IconButton(
                  tooltip: 'Close the list',
                  onPressed: context.viewer.toggleMatches,
                  icon: const Icon(Icons.close_rounded),
                ),
            ],
          ),
        ),
        Expanded(
          child: FollowingList(
            count: matches.length,
            follow: search.current,
            padding: EdgeInsets.only(bottom: Gap.xl + MediaQuery.paddingOf(context).bottom),
            item: (context, i) => _Match(
              match: matches[i],
              current: i == search.current,
              onTap: () {
                onPicked?.call();
                search.pick(i);
              },
            ),
          ),
        ),
      ],
    );
  }
}

class _Match extends StatelessWidget {
  const _Match({required this.match, required this.current, required this.onTap});
  final PdfPageTextRange match;
  final bool current;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final (before, found, after) = around(match.pageText.fullText, match.start, match.end);
    return Semantics(
      selected: current,
      child: Material(
        color: current ? context.colors.primaryContainer : Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: Gap.xl, vertical: Gap.m),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(text: before),
                        TextSpan(
                          text: found,
                          style: TextStyle(fontWeight: FontWeight.w700, color: context.palette.roeText),
                        ),
                        TextSpan(text: after),
                      ],
                    ),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.bodyMedium,
                  ),
                ),
                const SizedBox(width: Gap.m),
                Text('${match.pageNumber}', style: context.text.bodySmall),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The words from [start] to [end] with a few on either side, cut at spaces.
(String, String, String) around(String text, int start, int end, {int reach = 48}) {
  String tidy(String s) => s.replaceAll(RegExp(r'[\s\u0000-\u001f]+'), ' ');
  final from = (start - reach).clamp(0, start), to = (end + reach).clamp(end, text.length);
  var before = tidy(text.substring(from, start)), after = tidy(text.substring(end, to));
  if (from > 0) {
    final cut = before.indexOf(' ');
    if (cut >= 0 && cut < before.length - 1) before = '…${before.substring(cut + 1)}';
  }
  if (to < text.length) {
    final cut = after.lastIndexOf(' ');
    if (cut > 0) after = '${after.substring(0, cut)}…';
  }
  return (before.trimLeft(), tidy(text.substring(start, end)), after.trimRight());
}
