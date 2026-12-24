import 'dart:math';

import 'package:collection/collection.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart' hide PdfPoint, PdfRect;

import '../../core/services.dart';
import '../../core/settings.dart';
import '../../ui/feedback.dart';
import '../../ui/keys.dart';
import '../../ui/tokens.dart';
import '../scan/scan_reader.dart';
import 'reflow.dart';
import 'viewer_model.dart';

/// Opens the reader view at the page being read, and comes back to wherever the reader got to.
Future<void> openReader(BuildContext context, ViewerModel viewer) async {
  final start = viewer.page;
  final page = await Navigator.push(context, MaterialPageRoute<int>(builder: (_) => ReaderPage(viewer: viewer)));
  if (page != null && page != start) viewer.moves.goTo(page);
}

/// Just the words, at a size that suits the reader. For reading a document made for paper on a phone.
class ReaderPage extends StatefulWidget {
  const ReaderPage({super.key, required this.viewer});
  final ViewerModel viewer;

  @override
  State<ReaderPage> createState() => _ReaderPageState();
}

class _ReaderPageState extends State<ReaderPage> {
  late final int _first = widget.viewer.page, _count = widget.viewer.session.pageCount;
  final _texts = <int, Future<PdfPageText>>{}, _pages = <int, Future<List<TextBlock>>>{};

  /// Whether a page without words is a scan, or simply empty.
  final _scans = <int, Future<bool>>{};
  final _center = GlobalKey(), _onScreen = <int, GlobalKey>{};
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<PdfPageText> _text(int page) =>
      _texts[page] ??= widget.viewer.session.document.pages[page - 1].loadStructuredText();

  /// Every page's words are loaded as it scrolls near, never all at once.
  Future<List<TextBlock>> _blocks(int page) => _pages[page] ??= () async {
    final text = await _text(page), running = <String>{};
    // A line that is also at the edge of a page close by is a running title or a page number. Left and right pages may
    // have their own.
    for (final near in [page - 2, page - 1, page + 1, page + 2]) {
      if (near >= 1 && near <= _count) running.addAll(edgesOf(await _text(near)));
    }
    return reflow(text, running: running);
  }();

  Future<void> _readScans() async {
    if (!await makeSearchable(context, widget.viewer) || !mounted) return;
    setState(() {
      _texts.clear();
      _pages.clear();
      _scans.clear();
    });
  }

  /// What is said about a page without words.
  Widget _wordless(BuildContext context, int number, Color ink) => FutureBuilder(
    future: _scans[number] ??= context.services.engine.looksScanned(widget.viewer.session.document, number),
    builder: (context, scan) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          scan.data == true
              ? 'This page is a picture of text. Paddlefish can read it and turn it into words.'
              : 'There are no words on this page.',
          style: context.text.bodyMedium!.copyWith(color: ink.withValues(alpha: 0.75)),
        ),
        if (scan.data == true)
          Padding(
            padding: const EdgeInsets.only(top: Gap.m),
            child: FilledButton.icon(
              onPressed: _readScans,
              icon: const Icon(Icons.document_scanner_outlined),
              label: const Text('Read the words'),
            ),
          ),
      ],
    ),
  );

  /// The page being read: the first in sight, until most of the screen shows the next. See [PageMoves.pageIn].
  int get _reading {
    if (!_scroll.hasClients || _scroll.offset == 0) return _first;
    final at = _scroll.position, top = MediaQuery.paddingOf(context).top + kToolbarHeight;
    if (at.pixels >= at.maxScrollExtent) return _count;
    final seen = <(int, Rect)>[];
    for (final page in _onScreen.keys.sortedBy((page) => page)) {
      final box = _onScreen[page]!.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.attached) continue;
      final area = box.localToGlobal(Offset.zero) & box.size;
      if (area.bottom > top) seen.add((page, area));
    }
    if (seen.isEmpty) return _first;
    final line = top + min(at.viewportDimension * 0.4, seen.first.$2.height / 2);
    return seen.lastWhere((s) => s.$2.top <= line, orElse: () => seen.first).$1;
  }

  void _close() => Navigator.pop(context, _reading);

  void _by(double screens) {
    if (!_scroll.hasClients) return;
    final at = _scroll.position;
    at.animateTo(
      (at.pixels + screens * at.viewportDimension).clamp(at.minScrollExtent, at.maxScrollExtent),
      duration: Motion.quick,
      curve: Motion.curve,
    );
  }

  void _resize(double by) => widget.viewer.settings.readerSize += by;

  @override
  Widget build(BuildContext context) {
    final settings = widget.viewer.settings;
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) {
        final (paper, ink) = switch (settings.tone) {
          PageTone.sepia => (const Color(0xFFF6ECD8), const Color(0xFF3B2F20)),
          PageTone.night => (const Color(0xFF0B0F10), const Color(0xFFD5DDDD)),
          PageTone.paper => (context.colors.surface, context.colors.onSurface),
        };
        return PopScope<int>(
          canPop: false,
          onPopInvokedWithResult: (popped, _) => popped ? null : _close(),
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.escape): _close,
              const SingleActivator(LogicalKeyboardKey.pageDown): () => _by(0.85),
              const SingleActivator(LogicalKeyboardKey.pageUp): () => _by(-0.85),
              const SingleActivator(LogicalKeyboardKey.space): () => _by(0.85),
              const SingleActivator(LogicalKeyboardKey.space, shift: true): () => _by(-0.85),
              const SingleActivator(LogicalKeyboardKey.arrowDown): () => _by(0.12),
              const SingleActivator(LogicalKeyboardKey.arrowUp): () => _by(-0.12),
              for (final plus in const [LogicalKeyboardKey.equal, LogicalKeyboardKey.numpadAdd]) ...{
                SingleActivator(plus, control: true): () => _resize(1.5),
                SingleActivator(plus, control: true, shift: true): () => _resize(1.5),
              },
              for (final minus in const [LogicalKeyboardKey.minus, LogicalKeyboardKey.numpadSubtract])
                SingleActivator(minus, control: true): () => _resize(-1.5),
            },
            child: Focus(
              autofocus: true,
              skipTraversal: true,
              child: Scaffold(
                backgroundColor: paper,
                appBar: AppBar(
                  backgroundColor: paper,
                  foregroundColor: ink,
                  title: Text(
                    widget.viewer.session.source.title,
                    style: context.text.titleMedium!.copyWith(color: ink),
                    overflow: TextOverflow.ellipsis,
                  ),
                  actions: [
                    IconButton(
                      tooltip: withKeys('Smaller text', 'Ctrl −'),
                      onPressed: settings.readerSize <= Settings.smallestReader ? null : () => _resize(-1.5),
                      icon: const Icon(Icons.text_decrease_rounded),
                    ),
                    IconButton(
                      tooltip: withKeys('Larger text', 'Ctrl +'),
                      onPressed: settings.readerSize >= Settings.largestReader ? null : () => _resize(1.5),
                      icon: const Icon(Icons.text_increase_rounded),
                    ),
                    const SizedBox(width: Gap.xs),
                  ],
                ),
                body: SelectionArea(
                  child: CustomScrollView(
                    controller: _scroll,
                    // Opens at the page the reader was on, with earlier pages above it.
                    center: _center,
                    slivers: [
                      SliverList.builder(
                        itemCount: _first - 1,
                        itemBuilder: (context, i) => _page(context, _first - 1 - i, ink, settings.readerSize),
                      ),
                      SliverList.builder(
                        key: _center,
                        itemCount: _count - _first + 1,
                        itemBuilder: (context, i) => _page(context, _first + i, ink, settings.readerSize),
                      ),
                      SliverToBoxAdapter(child: SizedBox(height: Gap.xxl + MediaQuery.paddingOf(context).bottom)),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _page(BuildContext context, int number, Color ink, double size) => Center(
    key: _onScreen[number] ??= GlobalKey(),
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: 34 * size),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Gap.xl),
        child: FutureBuilder(
          future: _blocks(number),
          builder: (context, snapshot) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SelectionContainer.disabled(
                child: Padding(
                  padding: const EdgeInsets.only(top: Gap.xl, bottom: Gap.m),
                  child: Text(
                    'Page $number',
                    style: context.text.labelSmall!.copyWith(color: ink.withValues(alpha: 0.7)),
                  ),
                ),
              ),
              if (snapshot.hasError)
                Text(explain(snapshot.error!), style: TextStyle(color: ink))
              else if (!snapshot.hasData)
                const SizedBox(height: 480)
              else if (snapshot.data!.isEmpty)
                _wordless(context, number, ink)
              else
                for (final block in snapshot.data!)
                  Padding(
                    padding: EdgeInsets.only(top: block.heading ? size * 0.7 : 0, bottom: size * 0.8),
                    child: Semantics(
                      header: block.heading,
                      child: Text(
                        block.text,
                        style: block.heading
                            ? context.text.titleLarge!.copyWith(fontSize: size * 1.3, color: ink)
                            : context.text.bodyLarge!.copyWith(fontSize: size, height: 1.6, color: ink),
                      ),
                    ),
                  ),
            ],
          ),
        ),
      ),
    ),
  );
}
