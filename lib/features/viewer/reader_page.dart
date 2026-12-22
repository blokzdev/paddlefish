import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart' hide PdfPoint, PdfRect;

import '../../core/settings.dart';
import '../../ui/feedback.dart';
import '../../ui/tokens.dart';
import 'reflow.dart';
import 'viewer_model.dart';

/// Just the words, at a size that suits the reader. For reading a document made for paper on a phone.
class ReaderPage extends StatefulWidget {
  const ReaderPage({super.key, required this.viewer});
  final ViewerModel viewer;

  static Route<void> route(ViewerModel viewer) => MaterialPageRoute(builder: (_) => ReaderPage(viewer: viewer));

  @override
  State<ReaderPage> createState() => _ReaderPageState();
}

class _ReaderPageState extends State<ReaderPage> {
  late final int _first = widget.viewer.page;
  final _pages = <int, Future<List<TextBlock>>>{};
  final _center = GlobalKey();

  /// Every page's words are loaded as it scrolls near, never all at once.
  Future<List<TextBlock>> _blocks(int page) => _pages[page] ??= () async {
    final text = await widget.viewer.session.document.pages[page - 1].loadStructuredText();
    return reflow(text);
  }();

  @override
  Widget build(BuildContext context) {
    final settings = widget.viewer.settings, count = widget.viewer.session.pageCount;
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) {
        final (paper, ink) = switch (settings.tone) {
          PageTone.sepia => (const Color(0xFFF6ECD8), const Color(0xFF3B2F20)),
          PageTone.night => (const Color(0xFF0B0F10), const Color(0xFFD5DDDD)),
          PageTone.paper => (context.colors.surface, context.colors.onSurface),
        };
        return Scaffold(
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
                tooltip: 'Smaller text',
                onPressed: settings.readerSize <= Settings.smallestReader ? null : () => settings.readerSize -= 1.5,
                icon: const Icon(Icons.text_decrease_rounded),
              ),
              IconButton(
                tooltip: 'Larger text',
                onPressed: settings.readerSize >= Settings.largestReader ? null : () => settings.readerSize += 1.5,
                icon: const Icon(Icons.text_increase_rounded),
              ),
              const SizedBox(width: Gap.xs),
            ],
          ),
          body: SelectionArea(
            child: CustomScrollView(
              // Opens at the page the reader was on, with earlier pages above it.
              center: _center,
              slivers: [
                SliverList.builder(
                  itemCount: _first - 1,
                  itemBuilder: (context, i) => _page(context, _first - 1 - i, ink, settings.readerSize),
                ),
                SliverList.builder(
                  key: _center,
                  itemCount: count - _first + 1,
                  itemBuilder: (context, i) => _page(context, _first + i, ink, settings.readerSize),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _page(BuildContext context, int number, Color ink, double size) => Center(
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
                Text(
                  'This page is a picture, so there are no words to show.',
                  style: context.text.bodyMedium!.copyWith(color: ink.withValues(alpha: 0.75)),
                )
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
