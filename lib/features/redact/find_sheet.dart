import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../ui/feedback.dart';
import '../../ui/tokens.dart';
import '../scan/scan_reader.dart';
import '../viewer/viewer_model.dart';
import 'finder.dart';
import 'redact_dock.dart' show count;
import 'redact_model.dart';

/// Looks through the whole document for personal details and offers to mark them.
Future<void> showFind(BuildContext context, ViewerModel viewer) => showModalBottomSheet<void>(
  context: context,
  useSafeArea: true,
  isScrollControlled: true,
  builder: (_) => _FindSheet(viewer),
);

class _FindSheet extends StatefulWidget {
  const _FindSheet(this.viewer);
  final ViewerModel viewer;

  @override
  State<_FindSheet> createState() => _FindSheetState();
}

class _FindSheetState extends State<_FindSheet> {
  RedactModel get model => widget.viewer.redact;
  final _words = TextEditingController();
  Timer? _pause;
  int _page = 0;
  Findings? _found;
  Object? _error;
  final _chosen = <Detail>{};
  List<RedactSpot> _named = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_look());
  }

  @override
  void dispose() {
    _pause?.cancel();
    _words.dispose();
    super.dispose();
  }

  Future<void> _look() async {
    setState(() => _error = null);
    try {
      final found = await model.findAll(
        onPage: (page) {
          if (mounted && page != _page) setState(() => _page = page);
        },
      );
      if (!mounted) return;
      setState(() {
        _found = found;
        _chosen.addAll(found.byKind.keys.where((k) => k.usuallyPrivate));
      });
    } catch (e, stack) {
      debugPrint('$e\n$stack');
      if (mounted) setState(() => _error = e);
    }
  }

  /// Turns scanned pages into text, then looks again.
  Future<void> _read() async {
    if (!await makeSearchable(context, widget.viewer) || !mounted) return;
    setState(() => _found = null);
    await _look();
    if (_words.text.trim().isNotEmpty) _typed(_words.text);
  }

  void _typed(String words) {
    _pause?.cancel();
    _pause = Timer(const Duration(milliseconds: 250), () async {
      final named = await model.findEvery(words);
      if (mounted && words == _words.text) setState(() => _named = named);
    });
  }

  List<RedactSpot> get _picked => [..._named, for (final k in _chosen) ...?_found?.byKind[k]];

  @override
  Widget build(BuildContext context) {
    final found = _found, picked = _picked.length;
    final quiet = context.text.bodyMedium!.copyWith(color: context.palette.quiet);
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: Gap.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: Gap.xl),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('Find what to redact', style: context.text.titleLarge),
                    const SizedBox(height: Gap.l),
                    TextField(
                      controller: _words,
                      onChanged: _typed,
                      textInputAction: TextInputAction.done,
                      decoration: InputDecoration(
                        hintText: 'A name, or any words',
                        prefixIcon: const Icon(Icons.search_rounded),
                        suffixText: _words.text.trim().isEmpty ? null : '${_named.length} found',
                      ),
                    ),
                    const SizedBox(height: Gap.l),
                    if (_error != null) ...[
                      Text(explain(_error!), style: quiet),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(onPressed: _look, child: const Text('Try again')),
                      ),
                    ] else if (found == null)
                      Row(
                        children: [
                          const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 3)),
                          const SizedBox(width: Gap.m),
                          Text('Reading page $_page of ${model.session.pageCount}', style: quiet),
                        ],
                      )
                    else ...[
                      if (found.unread > 0) ...[
                        Text(
                          '${found.unread == model.session.pageCount ? 'This document has' : '${count(found.unread, 'page')} '
                                    '${found.unread == 1 ? 'has' : 'have'}'} no text to search. '
                          'If it was scanned, Paddlefish can read it first.',
                          style: quiet,
                        ),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton(
                            style: TextButton.styleFrom(padding: EdgeInsets.zero),
                            onPressed: _read,
                            child: const Text('Read the scan'),
                          ),
                        ),
                      ],
                      if (found.byKind.isNotEmpty)
                        Text('Personal details', style: context.text.titleSmall)
                      else if (found.unread < model.session.pageCount)
                        Text('No emails, phone numbers or other personal details found.', style: quiet),
                    ],
                  ],
                ),
              ),
              if (found != null)
                for (final kind in Detail.values)
                  if (found.byKind[kind] case final spots?)
                    CheckboxListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: Gap.xl),
                      secondary: Icon(kind.icon),
                      title: Text('${kind.label} (${spots.length})'),
                      subtitle: Text(
                        spots.map((s) => s.words).toSet().join(', '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      value: _chosen.contains(kind),
                      onChanged: (on) => setState(() => on! ? _chosen.add(kind) : _chosen.remove(kind)),
                    ),
              Padding(
                padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.l, Gap.xl, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (found != null && found.byKind.isNotEmpty) ...[
                      Text(
                        'Paddlefish can miss things, such as words in photos. Look through the pages before you share them.',
                        style: quiet,
                      ),
                      const SizedBox(height: Gap.l),
                    ],
                    FilledButton(
                      onPressed: picked == 0
                          ? null
                          : () {
                              model.add(_picked);
                              Navigator.pop(context);
                            },
                      child: Text(picked == 0 ? 'Mark' : 'Mark ${count(picked, 'place')}'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Everything marked so far, to check, jump to or take off.
Future<void> showMarked(BuildContext context, ViewerModel viewer) => showModalBottomSheet<void>(
  context: context,
  useSafeArea: true,
  isScrollControlled: true,
  builder: (sheet) => DraggableScrollableSheet(
    expand: false,
    initialChildSize: 0.55,
    maxChildSize: 0.92,
    builder: (sheet, scroll) => ListenableBuilder(
      listenable: viewer.redact,
      builder: (sheet, _) {
        final spots = viewer.redact.spots;
        return ListView(
          controller: scroll,
          padding: const EdgeInsets.only(bottom: Gap.xl),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.m, Gap.s),
              child: Row(
                children: [
                  Expanded(child: Text('Marked for redaction', style: context.text.titleLarge)),
                  TextButton(
                    onPressed: spots.isEmpty
                        ? null
                        : () {
                            final all = spots.toList();
                            viewer.redact.clear();
                            Navigator.pop(sheet);
                            say(context, 'Boxes cleared', action: 'Undo', onAction: () => viewer.redact.add(all));
                          },
                    child: const Text('Clear all'),
                  ),
                ],
              ),
            ),
            for (final s in spots)
              ListTile(
                key: ObjectKey(s),
                contentPadding: const EdgeInsets.only(left: Gap.xl, right: Gap.m),
                leading: Icon(s.words.isEmpty ? Icons.crop_square_rounded : Icons.text_fields_rounded),
                title: Text(s.words.isEmpty ? 'An area' : s.words, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text('Page ${s.page}'),
                trailing: IconButton(
                  tooltip: 'Take off',
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => viewer.redact.remove(s),
                ),
                onTap: () {
                  Navigator.pop(sheet);
                  viewer.reveal(s.page, s.boxes.first, fontSize: 11);
                },
              ),
          ],
        );
      },
    ),
  ),
);
