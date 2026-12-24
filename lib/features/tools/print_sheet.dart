import 'dart:convert';
import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart' hide PdfPoint, PdfRect;

import '../../engine/engine.dart';
import '../../ui/feedback.dart';
import '../../ui/labeled_slider.dart';
import '../../ui/sheet.dart';
import '../../ui/tokens.dart';
import '../markup/style_options.dart';
import '../markup/tools.dart' show inkColors;
import '../viewer/viewer_model.dart';

/// Prints a number on every page, or changes the ones we printed before.
Future<void> addPageNumbers(BuildContext context, ViewerModel viewer) => _ask(
  context,
  viewer,
  PrintKind.numbers,
  (isThere) => _Numbers(viewer: viewer, isThere: isThere),
  (added: 'Page numbers added', changed: 'Page numbers changed', removed: 'Page numbers removed'),
);

/// Prints words across every page, or changes the ones we printed before.
Future<void> addWatermark(BuildContext context, ViewerModel viewer) => _ask(
  context,
  viewer,
  PrintKind.watermark,
  (isThere) => _Watermark(viewer: viewer, isThere: isThere),
  (added: 'Watermark added', changed: 'Watermark changed', removed: 'Watermark removed'),
);

/// Shows [sheet], which answers with the words for each page, and prints them. No words at all takes them off.
Future<void> _ask(
  BuildContext context,
  ViewerModel viewer,
  PrintKind kind,
  Widget Function(bool isThere) sheet,
  ({String added, String changed, String removed}) done,
) async {
  final session = viewer.session;
  final kinds = await attempt(context, () => session.engine.printedKinds(session.document));
  if (kinds == null || !context.mounted) return;
  final isThere = kinds.contains(kind);
  final words = await showSheet<Map<int, PrintedWords>>(context, builder: (_) => sheet(isThere));
  if (words == null || !context.mounted) return;
  final said = words.isEmpty
      ? done.removed
      : isThere
      ? done.changed
      : done.added;
  final ok = await attemptSlowly(context, 'Updating pages', () async {
    await session.print(kind == PrintKind.numbers ? 'Page numbers' : 'Watermark', kind, words);
    return true;
  });
  if (ok != null && context.mounted) viewer.sayDone(context, said);
}

/// Takes the printed words off again.
class _Remove extends StatelessWidget {
  const _Remove();

  @override
  Widget build(BuildContext context) =>
      TextButton(onPressed: () => Navigator.pop(context, const <int, PrintedWords>{}), child: const Text('Remove'));
}

enum _Format {
  plain,
  word,
  total,
  wordTotal;

  String of(int n, int last) => switch (this) {
    plain => '$n',
    word => 'Page $n',
    total => '$n of $last',
    wordTotal => 'Page $n of $last',
  };
}

class _Numbers extends StatefulWidget {
  const _Numbers({required this.viewer, required this.isThere});
  final ViewerModel viewer;
  final bool isThere;

  @override
  State<_Numbers> createState() => _NumbersState();
}

class _NumbersState extends State<_Numbers> {
  static const _style = 'pageNumbers';
  late bool _top, _skipFirst;
  late double _across;
  late _Format _format;

  @override
  void initState() {
    super.initState();
    final saved = _saved(widget.viewer, _style);
    _top = saved['top'] == true;
    _skipFirst = saved['skipFirst'] == true;
    _across = const [0.0, 0.5, 1.0].contains(saved['across']) ? saved['across'] as double : 0.5;
    _format = _Format.values.asNameMap()[saved['format']] ?? _Format.plain;
  }

  PrintPlace get _place => PrintPlace.values.firstWhere((p) => p.x == _across && p.y == (_top ? 1 : 0));

  /// Every page shows the number it has in the app, whether or not the first one is skipped.
  Map<int, PrintedWords> get _words {
    final count = widget.viewer.session.pageCount;
    return {
      for (var n = _skipFirst && count > 1 ? 2 : 1; n <= count; n++)
        n: PrintedWords(_format.of(n, count), place: _place, size: 10),
    };
  }

  void _finish() {
    final style = {'top': _top, 'skipFirst': _skipFirst, 'across': _across, 'format': _format.name};
    widget.viewer.settings.saveStyle(_style, jsonEncode(style));
    Navigator.pop(context, _words);
  }

  @override
  Widget build(BuildContext context) {
    final viewer = widget.viewer, count = viewer.session.pageCount, words = _words;
    final shown = words.containsKey(viewer.page) ? viewer.page : words.keys.first;
    return SheetBody(
      title: 'Page numbers',
      trailing: widget.isThere ? const _Remove() : null,
      footer: FilledButton(
        onPressed: _finish,
        child: Text(widget.isThere ? 'Change page numbers' : 'Add page numbers'),
      ),
      children: [
        _Preview(
          document: viewer.session.document,
          number: shown,
          words: words[shown]!,
          edge: Alignment(_across * 2 - 1, _top ? -1 : 1),
        ),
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
          options: {for (final f in _Format.values) f: f.of(shown, count)},
          value: _format,
          onChanged: (v) => setState(() => _format = v),
        ),
        if (count > 1)
          SwitchListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: Gap.xs),
            title: const Text('Leave out the first page'),
            value: _skipFirst,
            onChanged: (v) => setState(() => _skipFirst = v),
          ),
      ],
    );
  }
}

/// What was chosen the last time, or nothing.
Map<String, Object?> _saved(ViewerModel viewer, String style) {
  try {
    return (jsonDecode(viewer.settings.style(style) ?? '{}') as Map).cast();
  } on Object {
    return const {};
  }
}

class _Watermark extends StatefulWidget {
  const _Watermark({required this.viewer, required this.isThere});
  final ViewerModel viewer;
  final bool isThere;

  @override
  State<_Watermark> createState() => _WatermarkState();
}

class _WatermarkState extends State<_Watermark> {
  static const _style = 'watermark', _weakest = 0.05, _strongest = 0.8;
  final _text = TextEditingController();
  late bool _slanted;
  late int _color;
  late double _strength;

  @override
  void initState() {
    super.initState();
    final saved = _saved(widget.viewer, _style);
    _text.text = switch (saved['text']) {
      final String words when words.isNotEmpty => words,
      _ => 'Confidential',
    };
    _slanted = saved['slanted'] != false;
    _color = inkColors.contains(saved['color']) ? saved['color'] as int : inkColors[1];
    _strength = switch (saved['strength']) {
      final num v => v.toDouble().clamp(_weakest, _strongest),
      _ => 0.2,
    };
  }

  void _finish() {
    final style = {'text': _text.text.trim(), 'slanted': _slanted, 'color': _color, 'strength': _strength};
    widget.viewer.settings.saveStyle(_style, jsonEncode(style));
    Navigator.pop(context, {for (var n = 1; n <= widget.viewer.session.pageCount; n++) n: _words});
  }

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
      builder: (context, _) => SheetBody(
        title: 'Watermark',
        trailing: widget.isThere ? const _Remove() : null,
        footer: FilledButton(
          onPressed: _text.text.trim().isEmpty ? null : _finish,
          child: Text(widget.isThere ? 'Change on every page' : 'Add to every page'),
        ),
        children: [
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
          LabeledSlider(
            label: 'Strength',
            value: _strength,
            min: _weakest,
            max: _strongest,
            show: (v) => '${(v * 100).round()}%',
            onChanged: (v) => setState(() => _strength = v),
          ),
        ],
      ),
    );
  }
}

/// The page with the words drawn where they will be printed. With an [edge], only that corner of it, large enough to read
/// them.
class _Preview extends StatelessWidget {
  const _Preview({required this.document, required this.number, required this.words, this.edge});
  final PdfDocument document;
  final int number;
  final PrintedWords words;
  final Alignment? edge;

  @override
  Widget build(BuildContext context) {
    final page = document.pages[number - 1], edge = this.edge;
    final sheet = AspectRatio(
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
    );
    return Container(
      // Low enough for the first choices to be in sight below it.
      height: min(edge == null ? 248 : 168, MediaQuery.heightOf(context) * 0.3),
      clipBehavior: Clip.antiAlias,
      padding: edge == null
          ? const EdgeInsets.all(Gap.m)
          : EdgeInsets.fromLTRB(Gap.l, edge.y < 0 ? Gap.l : 0, Gap.l, edge.y < 0 ? 0 : Gap.l),
      decoration: BoxDecoration(color: context.palette.desk, borderRadius: BorderRadius.circular(Corner.m)),
      child: edge == null
          ? Center(child: sheet)
          : ClipRect(
              child: LayoutBuilder(
                builder: (context, box) => OverflowBox(
                  alignment: edge,
                  minHeight: 0,
                  maxHeight: double.infinity,
                  maxWidth: box.maxWidth * 1.7,
                  child: SizedBox(width: box.maxWidth * 1.7, child: sheet),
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
