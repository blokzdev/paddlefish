import 'package:collection/collection.dart';
import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

import 'page_spot.dart';
import 'reflow.dart';
import 'viewer_model.dart';

/// Tells a screen reader what is written on the pages in sight: whole paragraphs, headings to jump between, and links by
/// their words.
class SpokenLayer extends StatefulWidget {
  const SpokenLayer({super.key, required this.viewer, required this.onLink});
  final ViewerModel viewer;
  final ValueChanged<PdfLink> onLink;

  /// Whether [link] leads anywhere.
  static bool leads(PdfLink link) => link.url != null || link.dest != null;

  @override
  State<SpokenLayer> createState() => _SpokenLayerState();
}

class _SpokenLayerState extends State<SpokenLayer> {
  /// Null for as long as a page is being read. Goes by the page itself, which is another one after every change.
  final _said = <PdfPage, List<_Said>?>{};

  @override
  void initState() {
    super.initState();
    SemanticsBinding.instance.addSemanticsEnabledListener(_changed);
  }

  @override
  void dispose() {
    SemanticsBinding.instance.removeSemanticsEnabledListener(_changed);
    super.dispose();
  }

  void _changed() => mounted ? setState(() {}) : null;

  Future<void> _read(PdfPage page) async {
    _said[page] = null;
    final said = await _Said.on(page).onError((_, _) => const []); // What can't be read has nothing to say.
    if (!mounted) return;
    setState(() => _said.containsKey(page) ? _said[page] = said : null);
  }

  @override
  Widget build(BuildContext context) => !SemanticsBinding.instance.semanticsEnabled
      ? const SizedBox.shrink()
      : ListenableBuilder(
          listenable: widget.viewer.pdf,
          builder: (context, _) {
            final pdf = widget.viewer.pdf, screen = Offset.zero & (pdf.isLaidOut ? pdf.viewSize : Size.zero);
            final seen = [
              for (var n = 1; pdf.isLaidOut && n <= pdf.pages.length; n++)
                if (PageSpot.of(pdf, n) case final spot? when spot.rect.overlaps(screen)) spot,
            ];
            _said.removeWhere((page, _) => seen.none((s) => identical(s.page, page)));
            for (final page in seen.map((s) => s.page).where((p) => !_said.containsKey(p))) {
              WidgetsBinding.instance.addPostFrameCallback((_) => _readOnce(page));
            }
            return CustomPaint(painter: _Voice([for (final spot in seen) (spot, _said[spot.page])], widget.onLink));
          },
        );

  void _readOnce(PdfPage page) {
    if (mounted && !_said.containsKey(page)) _read(page);
  }
}

/// A paragraph, a heading or a link.
class _Said {
  const _Said(this.words, this.box, {this.isHeading = false, this.link});
  final String words;
  final PdfRect box;
  final bool isHeading;
  final PdfLink? link;

  /// In the order it is read, each link right after the words that it is in.
  static Future<List<_Said>> on(PdfPage page) async {
    final text = await page.loadStructuredText();
    final said = [for (final b in reflow(text)) _Said(b.text, b.box, isHeading: b.heading)];
    for (final link in (await page.loadLinks()).where(SpokenLayer.leads)) {
      final box = link.rects.boundingRect(), at = box.center;
      final words = [
        for (final (i, letter) in text.charRects.indexed)
          if (link.rects.any((r) => r.containsPoint(letter.center))) text.fullText[i],
      ].join().replaceAll(RegExp(r'\s+'), ' ').trim();
      final name = words.isNotEmpty ? words : link.url?.toString() ?? 'Page ${link.dest!.pageNumber}';
      final among = said.indexWhere((s) => s.link == null && s.box.containsPoint(at));
      var next = among < 0 ? said.length : among + 1;
      while (next < said.length && said[next].link != null) {
        next++;
      }
      said.insert(next, _Said(name, box, link: link));
    }
    return said;
  }
}

/// Hebrew and Arabic letters.
final _toLeft = RegExp(r'[\u0590-\u08ff]');

class _Voice extends CustomPainter {
  const _Voice(this.pages, this.onLink);
  final List<(PageSpot, List<_Said>?)> pages;
  final ValueChanged<PdfLink> onLink;

  @override
  void paint(Canvas canvas, Size size) {}

  /// Taps go to the pages underneath.
  @override
  bool hitTest(Offset position) => false;

  @override
  SemanticsBuilderCallback get semanticsBuilder => (size) {
    final all = <CustomPainterSemantics>[], screen = Offset.zero & size;
    void say(Rect box, String words, {bool isHeading = false, VoidCallback? onTap}) {
      if (!box.overlaps(screen)) return;
      all.add(
        CustomPainterSemantics(
          rect: box,
          properties: SemanticsProperties(
            label: words,
            textDirection: _toLeft.hasMatch(words) ? TextDirection.rtl : TextDirection.ltr,
            header: isHeading,
            link: onTap != null,
            sortKey: OrdinalSortKey(all.length.toDouble(), name: 'page'),
            onTap: onTap,
          ),
        ),
      );
    }

    for (final (spot, said) in pages) {
      final top = Rect.fromLTWH(spot.rect.left, spot.rect.top, spot.rect.width, 8);
      say(top, said?.isEmpty ?? false ? 'Page ${spot.number}, no words to read out' : 'Page ${spot.number}');
      for (final s in said ?? const <_Said>[]) {
        say(spot.box(s.box), s.words, isHeading: s.isHeading, onTap: s.link == null ? null : () => onLink(s.link!));
      }
    }
    return all;
  };

  @override
  bool shouldRepaint(_Voice old) => true;
}
