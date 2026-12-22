import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../ui/feedback.dart';
import '../../ui/tokens.dart';
import '../scan/scan_reader.dart';
import 'viewer_model.dart';

/// Takes the place of the top bar while searching.
class ViewerSearchBar extends StatefulWidget {
  const ViewerSearchBar({super.key});

  @override
  State<ViewerSearchBar> createState() => _ViewerSearchBarState();
}

class _ViewerSearchBarState extends State<ViewerSearchBar> {
  final _text = TextEditingController();

  // Takes the keys from the page, which `autofocus` would not.
  final _focus = FocusNode()..requestFocus();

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
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final viewer = context.viewer, s = viewer.searcher;
    final typed = _text.text.trim().isNotEmpty;
    if (typed && s.isSearchComplete && s.matches.isEmpty) unawaited(_offerToRead());
    final status = !typed
        ? ''
        : s.matches.isNotEmpty
        ? '${(s.currentIndex ?? 0) + 1} of ${s.matches.length}${s.isSearching ? '+' : ''}'
        : s.isSearchComplete
        ? 'No matches'
        : 'Searching';
    return Row(
      children: [
        const SizedBox(width: Gap.xs),
        IconButton(tooltip: 'Close search', onPressed: viewer.endSearch, icon: const Icon(Icons.arrow_back_rounded)),
        Expanded(
          child: TextField(
            controller: _text,
            focusNode: _focus,
            textInputAction: TextInputAction.search,
            decoration: const InputDecoration(
              hintText: 'Search in document',
              filled: false,
              border: InputBorder.none,
              focusedBorder: InputBorder.none,
              contentPadding: EdgeInsets.symmetric(horizontal: Gap.s),
            ),
            onChanged: (text) {
              setState(() {});
              text.trim().isEmpty ? s.resetTextSearch() : s.startTextSearch(text.trim(), startPageNumber: viewer.page);
            },
            onSubmitted: (_) {
              if (s.matches.isNotEmpty) s.goToNextMatch();
              _focus.requestFocus();
            },
          ),
        ),
        Semantics(liveRegion: true, child: Text(status, style: context.text.bodySmall)),
        IconButton(
          tooltip: 'Previous match',
          onPressed: s.matches.isEmpty ? null : s.goToPrevMatch,
          icon: const Icon(Icons.keyboard_arrow_up_rounded),
        ),
        IconButton(
          tooltip: 'Next match',
          onPressed: s.matches.isEmpty ? null : s.goToNextMatch,
          icon: const Icon(Icons.keyboard_arrow_down_rounded),
        ),
        const SizedBox(width: Gap.xs),
      ],
    );
  }
}
