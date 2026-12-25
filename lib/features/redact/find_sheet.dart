import 'dart:async';

import 'package:collection/collection.dart';
import 'package:material_ui/material_ui.dart';

import '../../ui/feedback.dart';
import '../../ui/keys.dart';
import '../../ui/sheet.dart';
import '../../ui/tokens.dart';
import '../scan/scan_reader.dart';
import '../viewer/viewer_model.dart';
import 'finder.dart';
import 'redact_dock.dart' show count;
import 'redact_model.dart';

/// Looks through the whole document for personal details, or for words the reader types, and marks them.
Future<void> showFind(BuildContext context, ViewerModel viewer) =>
    showSheet<void>(context, builder: (_) => _FindSheet(viewer));

class _FindSheet extends StatefulWidget {
  const _FindSheet(this.viewer);
  final ViewerModel viewer;

  @override
  State<_FindSheet> createState() => _FindSheetState();
}

class _FindSheetState extends State<_FindSheet> {
  RedactModel get model => widget.viewer.redact;
  final _words = TextEditingController(), _focus = FocusNode();
  Timer? _pause;
  int _page = 0;
  Findings? _found;
  Object? _error;

  /// Everything ticked, suggested or looked for. What is marked already starts out ticked.
  final _ticked = <RedactSpot>{};
  final _open = <Detail>{};

  /// Where the typed words are. Null while that is being found out.
  List<RedactSpot>? _named;

  /// What the last button press did, for someone going through a list of names.
  String? _did;

  bool get _isSearching => _words.text.trim().isNotEmpty;

  /// Nothing can be found before the pages have been read.
  bool get _isAllScans => _found?.unread == model.session.pageCount;

  @override
  void initState() {
    super.initState();
    if (hasKeyboard) _focus.requestFocus();
    unawaited(_look());
  }

  @override
  void dispose() {
    _pause?.cancel();
    _words.dispose();
    _focus.dispose();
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
        found.byKind.forEach((kind, spots) {
          _ticked.addAll(spots.where((s) => model.markFor(s) != null || kind.usuallyPrivate && !model.hasChosen));
        });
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
    if (_isSearching) _typed(_words.text);
  }

  void _typed(String words) {
    _pause?.cancel();
    setState(() {
      _named = null;
      _did = null;
    });
    if (words.trim().isEmpty) return;
    _pause = Timer(const Duration(milliseconds: 250), () => unawaited(_search(words)));
  }

  Future<void> _search(String words) async {
    final named = await model.findEvery(words);
    if (!mounted || words != _words.text) return;
    setState(() {
      _named = named;
      _ticked.addAll(named);
    });
  }

  void _tick(Iterable<RedactSpot> spots, bool on) =>
      setState(() => on ? _ticked.addAll(spots) : _ticked.removeAll(spots));

  /// What pressing the button would change, out of what is on the screen.
  (List<RedactSpot> add, List<RedactSpot> remove) get _changes {
    final shown = _isSearching ? _named ?? const <RedactSpot>[] : [...?_found?.byKind.values.flattened];
    return (
      [
        for (final s in shown)
          if (_ticked.contains(s) && model.markFor(s) == null) s,
      ],
      [
        for (final s in shown)
          if (!_ticked.contains(s)) ?model.ownMarkFor(s),
      ],
    );
  }

  void _press() {
    final (add, remove) = _changes;
    model.add(add, without: remove);
    if (!_isSearching) {
      model.hasChosen = true;
      return Navigator.pop(context);
    }
    // Stay for the next name.
    if (add.isEmpty && remove.isEmpty) return;
    final words = _words.text.trim();
    setState(() {
      _did = add.isEmpty ? 'Unmarked "$words"' : 'Marked "$words" in ${count(add.length, 'place')}';
      _words.clear();
      _named = null;
      _ticked.addAll([
        for (final s in [...?_found?.byKind.values.flattened])
          if (model.markFor(s) != null) s,
      ]);
    });
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final rows = _isSearching ? _matches(context) : _details(context);
    final (add, remove) = _changes;
    return SheetBody.list(
      title: 'Find text to redact',
      above: _isAllScans
          ? null
          : Padding(
              padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.s, Gap.xl, Gap.m),
              child: TextField(
                controller: _words,
                focusNode: _focus,
                onChanged: _typed,
                textInputAction: TextInputAction.done,
                onEditingComplete: () {}, // Keeps the keyboard for the next name.
                onSubmitted: (_) => _isSearching && _named != null ? _press() : null,
                decoration: InputDecoration(
                  hintText: 'Name or other text',
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: _isSearching
                      ? IconButton(
                          tooltip: 'Clear',
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () {
                            _words.clear();
                            _typed('');
                          },
                        )
                      : null,
                ),
              ),
            ),
      count: rows.length,
      item: (_, i) => rows[i],
      footer: _isAllScans
          ? FilledButton(onPressed: _read, child: const Text('Recognize text'))
          : FilledButton(
              onPressed: _isSearching && add.isEmpty && remove.isEmpty ? null : _press,
              child: Text(
                add.isNotEmpty
                    ? 'Mark ${count(add.length, 'place')}'
                    : remove.isNotEmpty
                    ? 'Unmark ${count(remove.length, 'place')}'
                    : !_isSearching
                    ? 'Done'
                    : (_named?.isNotEmpty ?? false)
                    ? 'All marked'
                    : 'Mark',
              ),
            ),
    );
  }

  Widget _padded(Widget child, {double top = 0}) => Padding(
    padding: EdgeInsets.fromLTRB(Gap.xl, top, Gap.xl, Gap.s),
    child: Align(alignment: Alignment.centerLeft, child: child),
  );

  Widget _say(BuildContext context, String words) =>
      _padded(Text(words, style: context.text.bodyMedium!.copyWith(color: context.palette.quiet)));

  Widget _waiting(BuildContext context, String words) => _padded(
    Row(
      children: [
        const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 3)),
        const SizedBox(width: Gap.m),
        Expanded(
          child: Text(words, style: context.text.bodyMedium!.copyWith(color: context.palette.quiet)),
        ),
      ],
    ),
  );

  List<Widget> _matches(BuildContext context) {
    final named = _named;
    if (named == null) return [_waiting(context, 'Searching')];
    if (named.isEmpty) {
      return [_say(context, 'Not found. Try a shorter term, such as a last name.'), ..._scans(context)];
    }
    return [
      _padded(GroupTitle('${named.length} found')),
      for (final s in named)
        SpotRow(s, value: _ticked.contains(s), isMarked: model.markFor(s) != null, onChanged: (on) => _tick([s], on)),
      ..._scans(context),
    ];
  }

  List<Widget> _scans(BuildContext context) {
    final unread = _found?.unread ?? 0;
    return [
      if (unread > 0) ...[
        _say(
          context,
          '${unread == model.session.pageCount ? 'This document has' : '${count(unread, 'page')} '
                    '${unread == 1 ? 'has' : 'have'}'} no searchable text. '
          'The text of scans can be recognized first.',
        ),
        if (!_isAllScans)
          _padded(
            TextButton(
              style: TextButton.styleFrom(padding: EdgeInsets.zero),
              onPressed: _read,
              child: const Text('Recognize text'),
            ),
          ),
      ],
    ];
  }

  List<Widget> _details(BuildContext context) {
    final found = _found, did = _did;
    return [
      if (did != null)
        _padded(
          Row(
            children: [
              Icon(Icons.check_rounded, size: 20, color: context.palette.good),
              const SizedBox(width: Gap.s),
              Expanded(child: Text(did, style: context.text.bodyMedium)),
            ],
          ),
        ),
      if (_error != null) ...[
        _say(context, explain(_error!)),
        _padded(TextButton(onPressed: _look, child: const Text('Try again'))),
      ] else if (found == null)
        _waiting(context, 'Reading page $_page of ${model.session.pageCount}')
      else ...[
        ..._scans(context),
        if (found.byKind.isNotEmpty) ...[
          _padded(const GroupTitle('Personal data'), top: Gap.s),
          for (final kind in Detail.values)
            if (found.byKind[kind] case final spots?) ...[
              _Group(
                kind,
                spots,
                ticked: spots.where(_ticked.contains).length,
                isOpen: _open.contains(kind),
                onTicked: (on) => _tick(spots, on),
                onOpen: () => setState(() => _open.remove(kind) || _open.add(kind)),
              ),
              if (_open.contains(kind))
                for (final s in spots)
                  SpotRow(
                    s,
                    value: _ticked.contains(s),
                    isMarked: model.markFor(s) != null,
                    onChanged: (on) => _tick([s], on),
                  ),
            ],
          const SizedBox(height: Gap.s),
          _say(context, 'Names and text in photos are not detected. Review the pages before sharing them.'),
        ] else if (found.unread < model.session.pageCount)
          _say(
            context,
            'No email addresses, phone numbers or other personal data found. Names are not detected. Search for them above.',
          ),
      ],
    ];
  }
}

/// One kind of detail: ticked as a whole, or opened to choose.
class _Group extends StatelessWidget {
  const _Group(
    this.kind,
    this.spots, {
    required this.ticked,
    required this.isOpen,
    required this.onTicked,
    required this.onOpen,
  });
  final Detail kind;
  final List<RedactSpot> spots;
  final int ticked;
  final bool isOpen;
  final ValueChanged<bool> onTicked;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) => Semantics(
    expanded: isOpen,
    child: ListTile(
      contentPadding: const EdgeInsets.only(left: Gap.m, right: Gap.xl),
      horizontalTitleGap: Gap.xs,
      leading: Checkbox(
        semanticLabel: kind.label,
        tristate: true,
        value: ticked == 0 ? false : (ticked == spots.length ? true : null),
        onChanged: (_) => onTicked(ticked < spots.length),
      ),
      title: Text('${kind.label} (${spots.length})'),
      subtitle: isOpen
          ? null
          : Text(spots.map((s) => s.words).toSet().join(', '), maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: Icon(isOpen ? Icons.expand_less_rounded : Icons.expand_more_rounded),
      onTap: onOpen,
    ),
  );
}

/// A place in the document with the words around it, and whether it is marked.
class SpotRow extends StatelessWidget {
  const SpotRow(
    this.spot, {
    super.key,
    required this.value,
    required this.onChanged,
    this.onTap,
    this.isMarked = false,
    this.fallback = '',
  });
  final RedactSpot spot;
  final bool value;

  /// Marked already, so that nobody wonders why the button counts fewer places than there are ticks.
  final bool isMarked;
  final ValueChanged<bool> onChanged;

  /// What a tap beside the box does, if not the same.
  final VoidCallback? onTap;

  /// What to show for a box without words.
  final String fallback;

  @override
  Widget build(BuildContext context) {
    final strong = TextStyle(fontWeight: FontWeight.w700, color: context.palette.roeText);
    return MergeSemantics(
      child: ListTile(
        contentPadding: const EdgeInsets.only(left: Gap.m, right: Gap.xl),
        horizontalTitleGap: Gap.xs,
        leading: Checkbox(value: value, onChanged: (on) => onChanged(on!)),
        title: Text.rich(
          TextSpan(
            children: [
              if (spot.comment != null) const TextSpan(text: 'Comment: '),
              if (spot.words.isEmpty)
                TextSpan(text: fallback)
              else ...[
                TextSpan(text: spot.before),
                TextSpan(text: spot.words, style: strong),
                TextSpan(text: spot.after),
              ],
            ],
          ),
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: context.text.bodyMedium,
        ),
        trailing: Text(
          isMarked ? 'Marked\nPage ${spot.page}' : 'Page ${spot.page}',
          textAlign: TextAlign.end,
          style: context.text.bodySmall,
        ),
        onTap: onTap ?? () => onChanged(!value),
      ),
    );
  }
}

/// Everything marked so far, to check, jump to or take off.
Future<void> showMarked(BuildContext context, ViewerModel viewer) {
  final model = viewer.redact;
  // Rows stay where they are when they are taken off, so a quick second tap can't hit the next one.
  final all = model.spots.toList();
  return showSheet<void>(
    context,
    builder: (sheet) => ListenableBuilder(
      listenable: model,
      builder: (sheet, _) => SheetBody.list(
        title: 'Marked for redaction',
        trailing: TextButton(
          onPressed: model.spots.isEmpty
              ? null
              : () {
                  final gone = model.spots;
                  model.clear();
                  Navigator.pop(sheet);
                  say(context, 'Marks cleared', action: 'Undo', onAction: () => model.add(gone));
                },
          child: const Text('Clear all'),
        ),
        count: all.length,
        item: (sheet, i) {
          final s = all[i], under = s.isBox ? model.wordsUnderBox(s) : '';
          return SpotRow(
            s,
            value: model.spots.contains(s),
            fallback: under.isEmpty ? 'Area' : 'Area over "$under"',
            onChanged: (on) => on ? model.add([s]) : model.remove(s),
            onTap: () {
              Navigator.pop(sheet);
              if (model.spots.contains(s)) model.pick(s);
              viewer.moves.reveal(s.page, s.boxes.first, fontSize: 11);
            },
          );
        },
      ),
    ),
  );
}
