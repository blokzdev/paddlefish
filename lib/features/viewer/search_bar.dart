import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../ui/keys.dart';
import '../../ui/sheet.dart';
import '../../ui/tokens.dart';
import '../scan/scan_reader.dart';
import 'search_results.dart';
import 'viewer_model.dart';
import 'viewer_screen.dart';

/// Takes the place of the top bar while searching.
class ViewerSearchBar extends StatefulWidget {
  const ViewerSearchBar({super.key});

  @override
  State<ViewerSearchBar> createState() => _ViewerSearchBarState();
}

class _ViewerSearchBarState extends State<ViewerSearchBar> {
  /// Whether some pages are scans that were never read, as of version [_checked] of the document.
  bool _hasScans = false;
  int? _checked;

  /// Words in a scan can't be found before it has been read. Someone who misses them may not think of that.
  Future<void> _lookForScans() async {
    final viewer = context.viewer, session = viewer.session, version = session.generation;
    if (_checked == version) return;
    _checked = version;
    var any = false;
    for (var n = 1; n <= session.pageCount && !any; n++) {
      any = !viewer.reader.isBlank(n) && await session.engine.looksScanned(session.document, n);
      if (!mounted || version != session.generation) return;
    }
    if (any != _hasScans) setState(() => _hasScans = any);
  }

  Future<void> _readScans() async {
    await makeSearchable(context, context.viewer);
    if (!mounted) return;
    _checked = null;
    await _lookForScans();
  }

  @override
  Widget build(BuildContext context) {
    final viewer = context.viewer, search = viewer.search, found = search.matches.length;
    if (search.hasWords && search.isDone) unawaited(_lookForScans());
    final status = !search.hasWords
        ? ''
        : found > 0
        ? l10n.nOf('${(search.current ?? 0) + 1}', '$found${search.isBusy ? '+' : ''}')
        : search.isDone
        ? l10n.noMatches
        : l10n.searching;
    final bar = CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.enter, shift: true): () => search.step(-1)},
      child: Row(
        children: [
          const SizedBox(width: Gap.xs),
          IconButton(
            tooltip: withKeys(l10n.closeSearch, 'Esc'),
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
                decoration: InputDecoration(
                  hintText: l10n.searchInDocument,
                  hintMaxLines: 1,
                  filled: false,
                  border: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(horizontal: Gap.s),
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
            container: true,
            liveRegion: true,
            child: found == 0
                ? Text(status, style: context.text.bodySmall)
                : Tooltip(
                    message: l10n.listAllMatches,
                    excludeFromSemantics: true,
                    child: Builder(
                      builder: (button) => TextButton(
                        style: TextButton.styleFrom(
                          minimumSize: const Size(48, 48),
                          padding: const EdgeInsets.symmetric(horizontal: Gap.s),
                          textStyle: context.text.labelMedium,
                        ),
                        onPressed: () => showMatches(context, from: button.place),
                        child: Text(status, semanticsLabel: '$status. ${l10n.listAllMatches}'),
                      ),
                    ),
                  ),
          ),
          IconButton(
            tooltip: withKeys(l10n.previousMatch, 'Shift F3'),
            onPressed: found == 0 ? null : () => search.step(-1),
            icon: const Icon(Icons.keyboard_arrow_up_rounded),
          ),
          IconButton(
            tooltip: withKeys(l10n.nextMatch, 'F3'),
            onPressed: found == 0 ? null : () => search.step(1),
            icon: const Icon(Icons.keyboard_arrow_down_rounded),
          ),
          const SizedBox(width: Gap.xs),
        ],
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(height: ViewerScreen.barHeight, child: bar),
        if (_hasScans)
          Semantics(
            liveRegion: true,
            child: Container(
              color: context.palette.desk,
              padding: const EdgeInsets.only(left: Gap.l, right: Gap.s),
              child: Row(
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: Gap.m),
                      child: Text(l10n.scannedPagesNotSearchableYet, style: context.text.bodyMedium),
                    ),
                  ),
                  TextButton(onPressed: _readScans, child: Text(l10n.recognizeText)),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
