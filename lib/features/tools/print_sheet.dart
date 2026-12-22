import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart' hide PdfPoint, PdfRect;

import '../../engine/engine.dart';
import '../../ui/feedback.dart';
import '../../ui/sheet.dart';
import '../../ui/tokens.dart';
import '../markup/style_options.dart';
import '../markup/tools.dart' show inkColors;
import '../viewer/viewer_model.dart';

/// Prints a number on every page.
Future<void> addPageNumbers(BuildContext context, ViewerModel viewer) => _open(context, _Numbers(viewer: viewer));

/// Prints words across every page.
Future<void> addWatermark(BuildContext context, ViewerModel viewer) => _open(context, _Watermark(viewer: viewer));

Future<void> _open(BuildContext context, Widget sheet) => showModalBottomSheet<void>(
  context: context,
  useSafeArea: true,
  isScrollControlled: true,
  builder: (context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: SafeArea(
      child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.xl), child: sheet),
    ),
  ),
);

/// Puts [words] on the pages as one step, then closes the sheet.
Future<void> _print(BuildContext context, ViewerModel viewer, String label, Map<int, PrintedWords> words) async {
  final session = viewer.session;
  final ok = await attemptSlowly(context, 'Updating pages', () async {
    await session.edit(label, (doc) => session.engine.print(doc, words), pages: words.keys.toSet());
    return true;
  });
  if (ok != null && context.mounted) Navigator.pop(context);
}

enum _Format {
  plain('1'),
  word('Page 1'),
  total('1 of 9');

  const _Format(this.example);
  final String example;

  String of(int n, int last) => switch (this) {
    plain => '$n',
    word => 'Page $n',
    total => '$n of $last',
  };
}

class _Numbers extends StatefulWidget {
  const _Numbers({required this.viewer});
  final ViewerModel viewer;

  @override
  State<_Numbers> createState() => _NumbersState();
}

class _NumbersState extends State<_Numbers> {
  bool _top = false, _skipFirst = false;
  double _across = 0.5;
  _Format _format = _Format.plain;

  PrintPlace get _place => PrintPlace.values.firstWhere((p) => p.x == _across && p.y == (_top ? 1 : 0));

  Map<int, PrintedWords> get _words {
    final count = widget.viewer.session.pageCount, skipped = _skipFirst ? 1 : 0;
    return {
      for (var n = 1 + skipped; n <= count; n++)
        n: PrintedWords(_format.of(n - skipped, count - skipped), place: _place, size: 10),
    };
  }

  @override
  Widget build(BuildContext context) {
    final viewer = widget.viewer, count = viewer.session.pageCount, words = _words;
    final shown = words.containsKey(viewer.page) ? viewer.page : words.keys.first;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('Page numbers', style: context.text.titleLarge),
        const SizedBox(height: Gap.m),
        _Preview(document: viewer.session.document, number: shown, words: words[shown]!),
        const SizedBox(height: Gap.l),
        Segments(
          options: const {false: 'Bottom', true: 'Top'},
          value: _top,
          onChanged: (v) => setState(() => _top = v),
        ),
        const SizedBox(height: Gap.s),
        Segments(
          options: {0.0: 'Left', 0.5: 'Center', 1.0: 'Right'},
          value: _across,
          onChanged: (v) => setState(() => _across = v),
        ),
        const SizedBox(height: Gap.s),
        Segments(
          options: {for (final f in _Format.values) f: f.example},
          value: _format,
          onChanged: (v) => setState(() => _format = v),
        ),
        if (count > 1)
          SwitchListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: Gap.xs),
            title: const Text('Skip the first page'),
            value: _skipFirst,
            onChanged: (v) => setState(() => _skipFirst = v),
          ),
        const SizedBox(height: Gap.m),
        FilledButton(
          onPressed: () => _print(context, viewer, 'Page numbers', words),
          child: const Text('Add page numbers'),
        ),
      ],
    );
  }
}

class _Watermark extends StatefulWidget {
  const _Watermark({required this.viewer});
  final ViewerModel viewer;

  @override
  State<_Watermark> createState() => _WatermarkState();
}

class _WatermarkState extends State<_Watermark> {
  final _text = TextEditingController(text: 'Confidential');
  bool _slanted = true;
  int _color = inkColors[1];
  double _strength = 0.2;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  PrintedWords get _words => PrintedWords(
    _text.text.trim(),
    span: _slanted ? 0.62 : 0.7,
    angle: _slanted ? null : 0,
    color: _color,
    opacity: _strength,
  );

  @override
  Widget build(BuildContext context) {
    final viewer = widget.viewer;
    return ListenableBuilder(
      listenable: _text,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Watermark', style: context.text.titleLarge),
          const SizedBox(height: Gap.m),
          _Preview(document: viewer.session.document, number: viewer.page, words: _words),
          const SizedBox(height: Gap.l),
          TextField(
            controller: _text,
            maxLength: 60,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(hintText: 'Words to print', counterText: ''),
          ),
          const SizedBox(height: Gap.s),
          Segments(
            options: const {true: 'Slanted', false: 'Straight'},
            value: _slanted,
            onChanged: (v) => setState(() => _slanted = v),
          ),
          const SizedBox(height: Gap.s),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final c in inkColors.where((c) => c != 0xFFFFFF))
                  InkSwatch(color: c, selected: c == _color, onTap: () => setState(() => _color = c)),
              ],
            ),
          ),
          Row(
            children: [
              Text('Strength', style: context.text.bodyMedium),
              Expanded(
                child: Slider(
                  value: _strength,
                  min: 0.05,
                  max: 0.8,
                  label: 'Strength',
                  onChanged: (v) => setState(() => _strength = v),
                ),
              ),
              SizedBox(
                width: 40,
                child: Text('${(_strength * 100).round()}%', textAlign: TextAlign.end, style: context.text.labelMedium),
              ),
            ],
          ),
          const SizedBox(height: Gap.m),
          FilledButton(
            onPressed: _text.text.trim().isEmpty
                ? null
                : () => _print(context, viewer, 'Watermark', {
                    for (var n = 1; n <= viewer.session.pageCount; n++) n: _words,
                  }),
            child: const Text('Add to every page'),
          ),
        ],
      ),
    );
  }
}

/// The page with the words drawn where they will be printed.
class _Preview extends StatelessWidget {
  const _Preview({required this.document, required this.number, required this.words});
  final PdfDocument document;
  final int number;
  final PrintedWords words;

  @override
  Widget build(BuildContext context) {
    final page = document.pages[number - 1];
    return Container(
      height: 248,
      padding: const EdgeInsets.all(Gap.m),
      decoration: BoxDecoration(color: context.palette.desk, borderRadius: BorderRadius.circular(Corner.m)),
      child: Center(
        child: AspectRatio(
          aspectRatio: page.width / page.height,
          child: Stack(
            fit: StackFit.expand,
            children: [
              PdfPageView(
                document: document,
                pageNumber: number,
                decoration: const BoxDecoration(color: Colors.white),
              ),
              CustomPaint(painter: _WordsPainter(words, Size(page.width, page.height))),
            ],
          ),
        ),
      ),
    );
  }
}

class _WordsPainter extends CustomPainter {
  const _WordsPainter(this.words, this.page);
  final PrintedWords words;
  final Size page;

  @override
  void paint(Canvas canvas, Size size) {
    if (words.text.isEmpty) return;
    TextPainter set(double at) => TextPainter(
      text: TextSpan(
        text: words.text,
        style: TextStyle(
          fontFamily: 'Noto Sans',
          fontSize: at,
          color: Color(0xFF000000 | words.color).withValues(alpha: words.opacity),
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    final unit = set(100);
    final (:x, :y, size: points, :angle) = layWords(words, page.width, page.height, unit.width / 100);
    unit.dispose();
    final scale = size.width / page.width, text = set(points * scale);
    canvas
      ..clipRect(Offset.zero & size)
      ..translate(x * scale, size.height - y * scale)
      ..rotate(-angle);
    final base = text.computeDistanceToActualBaseline(TextBaseline.alphabetic);
    text
      ..paint(canvas, Offset(-text.width / 2, points * scale * capHeight / 2 - base))
      ..dispose();
  }

  @override
  bool shouldRepaint(_WordsPainter old) => old.words != words || old.page != page;
}
