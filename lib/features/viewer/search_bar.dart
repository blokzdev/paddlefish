import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../ui/feedback.dart';
import '../../ui/keys.dart';
import '../../ui/tokens.dart';
import '../scan/scan_reader.dart';
import 'search_results.dart';
import 'viewer_model.dart';

/// Takes the place of the top bar while searching.
class ViewerSearchBar extends StatefulWidget {
  const ViewerSearchBar({super.key});

  @override
  State<ViewerSearchBar> createState() => _ViewerSearchBarState();
}

class _ViewerSearchBarState extends State<ViewerSearchBar> {
  bool _offered = false;

  /// A search that finds nothing may just be looking at a scan. Says so, once.
  Future<void> _offerToRead() async {
    if (_offered) return;
    _offered = true;
    final viewer = context.viewer, session = viewer.session;
    for (var n = 1; n <= session.pageCount; n++) {
      if (!mounted) return;
      if (!await session.engine.looksScanned(session.document, n)) continue;
      if (!mounted) return;
      // The offer can outlive the search bar.
      final page = Scaffold.of(context).context;
      return say(
        context,
        'Some pages are scans, so their words can\'t be found yet.',
        action: 'Read them',
        onAction: () {
          if (page.mounted) makeSearchable(page, viewer);
        },
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final viewer = context.viewer, search = viewer.search, found = search.matches.length;
    if (search.hasWords && search.isDone && found == 0) unawaited(_offerToRead());
    final status = !search.hasWords
        ? ''
        : found > 0
        ? '${(search.current ?? 0) + 1} of $found${search.isBusy ? '+' : ''}'
        : search.isDone
        ? 'No matches'
        : 'Searching';
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.enter, shift: true): () => search.step(-1)},
      child: Row(
        children: [
          const SizedBox(width: Gap.xs),
          IconButton(
            tooltip: withKeys('Close search', 'Esc'),
            onPressed: search.close,
            icon: const Icon(Icons.arrow_back_rounded),
          ),
          Expanded(
            child: Actions(
              actions: {PasteTextIntent: CallbackAction<PasteTextIntent>(onInvoke: (_) => search.paste())},
              child: TextField(
                controller: search.words,
                focusNode: search.focus,
                textInputAction: TextInputAction.search,
                // The arrows beside the field work on what is in it, so using them is no reason to leave it.
                onTapOutside: (_) {},
                contextMenuBuilder: (context, field) => AdaptiveTextSelectionToolbar.buttonItems(
                  anchors: field.contextMenuAnchors,
                  buttonItems: [
                    for (final item in field.contextMenuButtonItems)
                      item.type == ContextMenuButtonType.paste
                          ? item.copyWith(
                              onPressed: () {
                                field.hideToolbar();
                                search.paste();
                              },
                            )
                          : item,
                  ],
                ),
                decoration: const InputDecoration(
                  hintText: 'Search in document',
                  hintMaxLines: 1,
                  filled: false,
                  border: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  contentPadding: EdgeInsets.symmetric(horizontal: Gap.s),
                ),
                onChanged: (_) => search.look(),
                onSubmitted: (_) {
                  search.step(1);
                  search.focus.requestFocus();
                },
              ),
            ),
          ),
          Semantics(
            liveRegion: true,
            child: found == 0
                ? Text(status, style: context.text.bodySmall)
                : Tooltip(
                    message: 'List all matches',
                    child: TextButton(
                      style: TextButton.styleFrom(
                        minimumSize: const Size(48, 48),
                        padding: const EdgeInsets.symmetric(horizontal: Gap.s),
                        textStyle: context.text.labelMedium,
                      ),
                      onPressed: () => showMatches(context),
                      child: Text(status),
                    ),
                  ),
          ),
          IconButton(
            tooltip: withKeys('Previous match', 'Shift F3'),
            onPressed: found == 0 ? null : () => search.step(-1),
            icon: const Icon(Icons.keyboard_arrow_up_rounded),
          ),
          IconButton(
            tooltip: withKeys('Next match', 'F3'),
            onPressed: found == 0 ? null : () => search.step(1),
            icon: const Icon(Icons.keyboard_arrow_down_rounded),
          ),
          const SizedBox(width: Gap.xs),
        ],
      ),
    );
  }
}
