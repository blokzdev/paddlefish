import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../engine/engine.dart';
import '../../ui/tokens.dart';
import '../viewer/page_spot.dart';
import '../viewer/viewer_model.dart';
import 'comment_sheet.dart';
import 'markup_model.dart';
import 'markup_painter.dart';
import 'tools.dart';

/// Sits exactly over the pages: takes the pen, shows what's being drawn, and puts handles on the picked mark.
class MarkupLayer extends StatefulWidget {
  const MarkupLayer({super.key, required this.viewer});
  final ViewerModel viewer;

  @override
  State<MarkupLayer> createState() => _MarkupLayerState();
}

class _MarkupLayerState extends State<MarkupLayer> {
  MarkupModel get model => widget.viewer.markup;

  final _pictures = <String, ui.Image>{};
  ui.Image? _pictureFor(Markup m) {
    final known = _pictures[m.id];
    if (known == null && m.image != null) {
      ui.decodeImageFromList(m.image!, (image) => mounted ? setState(() => _pictures[m.id] = image) : image.dispose());
    }
    return known;
  }

  @override
  void dispose() {
    for (final p in _pictures.values) {
      p.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.viewer.pdf, model, model.draft]),
    builder: (context, _) {
      final pdf = widget.viewer.pdf;
      if (!pdf.isReady) return const SizedBox.shrink();
      final draft = model.draft.value, picked = model.selected, typing = model.typing;
      final draftSpot = draft == null ? null : PageSpot.of(pdf, draft.page);
      final pickedSpot = picked == null ? null : PageSpot.of(pdf, picked.page);
      final typingSpot = typing == null ? null : PageSpot.of(pdf, typing.page);
      return Stack(
        clipBehavior: Clip.hardEdge,
        fit: StackFit.expand,
        children: [
          if (draftSpot != null)
            IgnorePointer(child: CustomPaint(painter: DraftPainter(draft!, draftSpot, _pictureFor(draft)))),
          if (model.tool != null && typing == null) _DrawSurface(viewer: widget.viewer),
          if (pickedSpot != null) _PickedFrame(key: ValueKey(picked!.id), model: model, mark: picked, spot: pickedSpot),
          if (typingSpot != null) ...[
            GestureDetector(behavior: HitTestBehavior.opaque, onTap: model.finishText),
            _TextEditor(key: ValueKey(typing!.id), viewer: widget.viewer, mark: typing, spot: typingSpot),
          ],
        ],
      );
    },
  );
}

/// Takes every touch while a tool is in hand. One finger draws, two move the page. Once a stylus has been used, fingers
/// only ever move the page, so a resting palm can't scribble.
class _DrawSurface extends StatefulWidget {
  const _DrawSurface({required this.viewer});
  final ViewerModel viewer;

  @override
  State<_DrawSurface> createState() => _DrawSurfaceState();
}

class _DrawSurfaceState extends State<_DrawSurface> {
  static bool _stylusSeen = false;

  final _down = <int, Offset>{};
  int? _drawing;
  PageSpot? _spot;
  late Offset _from;
  double _travelled = 0;
  final _points = <PdfPoint>[];
  final _erased = <String>{};
  Offset? _eraserAt;

  ViewerModel get viewer => widget.viewer;
  MarkupModel get model => viewer.markup;

  void _start(PointerDownEvent e) {
    if (e.kind == PointerDeviceKind.mouse && e.buttons != kPrimaryButton) return;
    if (e.kind == PointerDeviceKind.stylus) _stylusSeen = true;
    _down[e.pointer] = e.localPosition;
    if (_down.length > 1) return _cancel();
    if (_stylusSeen && e.kind == PointerDeviceKind.touch) return;
    final spot = PageSpot.under(viewer.pdf, e.localPosition);
    if (spot == null) return;
    _drawing = e.pointer;
    _spot = spot;
    _from = e.localPosition;
    _travelled = 0;
    _points.clear();
    _erased.clear();
    if (model.tool!.group == ToolGroup.words) unawaited(model.loadText(spot.number));
    _draw(e.localPosition);
  }

  void _move(PointerMoveEvent e) {
    final before = Map.of(_down);
    if (!before.containsKey(e.pointer)) return;
    _down[e.pointer] = e.localPosition;
    if (e.pointer == _drawing) {
      _travelled += (e.localPosition - before[e.pointer]!).distance;
      if (_travelled > 4) model.hideOptions();
      _draw(e.localPosition);
    } else {
      _drag(before);
    }
  }

  void _end(PointerEvent e) {
    _down.remove(e.pointer);
    if (e.pointer != _drawing) return;
    _drawing = null;
    if (e is PointerCancelEvent) return _cancel();
    setState(() => _eraserAt = null);
    final spot = _spot!, tool = model.tool!, draft = model.draft.value;
    if (tool.group == ToolGroup.ticks || tool.group == ToolGroup.date) model.hideOptions();
    switch (tool) {
      case MarkTool.eraser:
        break;
      case MarkTool.text:
        if (_travelled < 12) _startText(spot, e.localPosition);
      case MarkTool.note:
        if (_travelled < 12) unawaited(_placeNote(spot, e.localPosition));
      case MarkTool.tick || MarkTool.cross || MarkTool.dot:
        if (_travelled < 12) unawaited(model.add(_tickAt(tool, spot, e.localPosition), label: tool.label));
      case MarkTool.date:
        if (_travelled < 12) unawaited(_placeDate(spot, e.localPosition));
      case _ when draft == null:
        break;
      case _ when tool.group == ToolGroup.words:
        draft.quads.isEmpty || _travelled < 4 ? model.draft.value = null : unawaited(model.add(draft));
      case MarkTool.pen || MarkTool.marker:
        final stroke = simplifyStroke(_points.toList(), tolerance: 0.35 / spot.zoom);
        _commit(draft.copyWith(strokes: [stroke], rect: boundsOf(stroke)));
      default:
        // A stray tap shouldn't leave a speck behind.
        _travelled < 6 ? model.draft.value = null : _commit(draft);
    }
  }

  void _commit(Markup m) {
    model.draft.value = m;
    unawaited(model.add(m));
  }

  void _cancel() {
    _drawing = null;
    model.draft.value = null;
    if (_eraserAt != null) setState(() => _eraserAt = null);
  }

  void _draw(Offset to) {
    final spot = _spot!, tool = model.tool!, at = spot.clamp(to);
    switch (tool) {
      case MarkTool.pen || MarkTool.marker:
        _points.add(spot.toPage(at));
        final stroke = _points.toList();
        model.draft.value = model.newMark(tool, spot, strokes: [stroke]).copyWith(rect: boundsOf(stroke));
      case MarkTool.eraser:
        setState(() => _eraserAt = at);
        final hit = model.markAt(at);
        if (hit != null && _erased.add(hit.id)) unawaited(model.delete([hit]));
      case MarkTool.rectangle || MarkTool.ellipse:
        final box = spot.boxToPage(Rect.fromPoints(_from, at));
        model.draft.value = model.newMark(tool, spot).copyWith(rect: box);
      case MarkTool.line || MarkTool.arrow:
        final line = [spot.toPage(_from), spot.toPage(at)];
        model.draft.value = model.newMark(tool, spot, strokes: [line]).copyWith(rect: boundsOf(line));
      case _ when tool.group != ToolGroup.words:
        break; // These act on a tap, when the finger lifts.
      case _:
        if (_travelled > 4) model.draft.value = model.markWords(tool, spot, _from, at);
    }
  }

  void _startText(PageSpot spot, Offset at) {
    final style = model.styleOf(MarkTool.text), zoom = spot.zoom;
    final height = textBoxHeight(1, style.fontSize) * zoom;
    // Start where the reader tapped, with room to write even near the right edge.
    final left = min(at.dx, spot.rect.right - 90 * zoom), width = min(240 * zoom, spot.rect.right - left - 8 * zoom);
    final box = Rect.fromLTWH(left - textBoxPadding * zoom, at.dy - height / 2, width, height);
    model.startText(model.newMark(MarkTool.text, spot).copyWith(rect: spot.boxToPage(spot.keepIn(box))));
  }

  /// Ticks are drawn with the pen, so they stay sharp and can be recoloured.
  Markup _tickAt(MarkTool tool, PageSpot spot, Offset at) {
    final r = 6 * spot.zoom;
    List<PdfPoint> line(List<(double, double)> points) => [
      for (final (x, y) in points) spot.toPage(at + Offset(x * r, y * r)),
    ];
    final strokes = switch (tool) {
      // Two strokes that share a corner, or smoothing would round it off.
      MarkTool.tick => [
        line([(-0.9, 0.05), (-0.25, 0.75)]),
        line([(-0.25, 0.75), (1, -0.85)]),
      ],
      MarkTool.cross => [
        line([(-0.8, -0.8), (0.8, 0.8)]),
        line([(0.8, -0.8), (-0.8, 0.8)]),
      ],
      _ => [
        line([(0, 0)]),
      ],
    };
    return model.newMark(tool, spot, strokes: strokes).copyWith(rect: boundsOf(strokes.expand((s) => s)));
  }

  Future<void> _placeDate(PageSpot spot, Offset at) async {
    final today = MaterialLocalizations.of(context).formatShortDate(DateTime.now());
    final zoom = spot.zoom, base = model.newMark(MarkTool.date, spot).copyWith(text: today);
    final words = TextPainter(
      text: TextSpan(text: today, style: textStyleOf(base, zoom)),
      textDirection: TextDirection.ltr,
    )..layout();
    final size = Size(words.width + (2 * textBoxPadding + 2) * zoom, words.height + 2 * textBoxPadding * zoom);
    words.dispose();
    final box = spot.keepIn(
      Rect.fromLTWH(at.dx - textBoxPadding * zoom, at.dy - size.height / 2, size.width, size.height),
    );
    await model.add(await model.fitText(base.copyWith(rect: spot.boxToPage(box))), label: 'Date');
  }

  Future<void> _placeNote(PageSpot spot, Offset at) async {
    final text = await askComment(context, title: 'Note', action: 'Add note');
    if (text == null || text.isEmpty || !mounted) return;
    final size = 24 * spot.zoom, box = spot.keepIn(Rect.fromCenter(center: at, width: size, height: size));
    await model.add(model.newMark(MarkTool.note, spot).copyWith(rect: spot.boxToPage(box), text: text));
  }

  /// Moves and zooms the page to follow one or two fingers.
  void _drag(Map<int, Offset> before) {
    final pdf = viewer.pdf, ids = _down.keys.take(2).toList();
    Offset middle(Map<int, Offset> m) => ids.length == 1 ? m[ids[0]]! : (m[ids[0]]! + m[ids[1]]!) / 2;
    var zoom = pdf.currentZoom;
    if (ids.length == 2) {
      final was = (before[ids[0]]! - before[ids[1]]!).distance, now = (_down[ids[0]]! - _down[ids[1]]!).distance;
      if (was > 10) zoom = (zoom * now / was).clamp(pdf.minScale, 8.0);
    }
    final anchor = pdf.localToDocument(middle(before)), to = middle(_down);
    pdf.value = Matrix4.identity()
      ..translateByDouble(to.dx - anchor.dx * zoom, to.dy - anchor.dy * zoom, 0, 1)
      ..scaleByDouble(zoom, zoom, zoom, 1);
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: switch (model.tool?.group) {
      ToolGroup.words || ToolGroup.text => SystemMouseCursors.text,
      _ => SystemMouseCursors.precise,
    },
    child: Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _start,
      onPointerMove: _move,
      onPointerUp: _end,
      onPointerCancel: _end,
      // Wins every touch, so the viewer underneath doesn't scroll or select while we draw.
      child: RawGestureDetector(
        behavior: HitTestBehavior.translucent,
        gestures: {
          EagerGestureRecognizer: GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(
            EagerGestureRecognizer.new,
            (_) {},
          ),
        },
        child: _eraserAt == null
            ? const SizedBox.expand()
            : CustomPaint(size: Size.infinite, painter: _EraserPainter(_eraserAt!, context.palette.roe)),
      ),
    ),
  );
}

class _EraserPainter extends CustomPainter {
  _EraserPainter(this.at, this.color);
  final Offset at;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) => canvas
    ..drawCircle(at, 12, Paint()..color = Colors.white.withValues(alpha: 0.6))
    ..drawCircle(
      at,
      12,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );

  @override
  bool shouldRepaint(_EraserPainter old) => old.at != at;
}

/// Frame and handles around the picked mark. Drag the middle to move it, a handle to reshape it.
class _PickedFrame extends StatefulWidget {
  const _PickedFrame({super.key, required this.model, required this.mark, required this.spot});
  final MarkupModel model;
  final Markup mark;
  final PageSpot spot;

  @override
  State<_PickedFrame> createState() => _PickedFrameState();
}

class _PickedFrameState extends State<_PickedFrame> {
  /// The mark as it is being dragged, before it lands in the PDF.
  Markup? _moving;
  Offset _drag = Offset.zero;

  Markup get mark => widget.mark;
  PageSpot get spot => widget.spot;
  MarkupModel get model => widget.model;

  void _show(Markup m) {
    setState(() => _moving = m);
    model.draft.value = m;
  }

  void _begin() {
    _drag = Offset.zero;
    model.hideOptions();
  }

  Future<void> _land() async {
    final to = _moving;
    if (to != null) await model.reshape(mark, to);
    if (mounted) setState(() => _moving = null);
  }

  void _move(DragUpdateDetails d) {
    _drag += d.delta;
    _show(mark.fitInto(spot.boxToPage(spot.keepIn(spot.box(mark.rect).shift(_drag)))));
  }

  void _resize(Alignment corner, DragUpdateDetails d) {
    _drag += d.delta;
    final box = spot.box(mark.rect);
    const least = 14.0;
    if (mark.type == MarkupType.text) {
      final width = (box.width + _drag.dx).clamp(40.0, max(40.0, spot.rect.right - box.left)).toDouble();
      return _show(mark.copyWith(rect: spot.boxToPage(box.topLeft & Size(width, box.height))));
    }
    final fixed = Alignment(-corner.x, -corner.y).withinRect(box);
    final at = spot.clamp(corner.withinRect(box) + _drag);
    var w = max(least, (at.dx - fixed.dx) * corner.x), h = max(least, (at.dy - fixed.dy) * corner.y);
    if (mark.type.isPicture && box.width > 0 && box.height > 0) {
      final scale = max(w / box.width, h / box.height);
      (w, h) = (box.width * scale, box.height * scale);
    }
    _show(mark.fitInto(spot.boxToPage(Rect.fromPoints(fixed, fixed + Offset(w * corner.x, h * corner.y)))));
  }

  void _moveEnd(int end, DragUpdateDetails d) {
    _drag += d.delta;
    final line = [...mark.strokes.first];
    line[end] = spot.toPage(spot.clamp(spot.point(line[end]) + _drag));
    _show(mark.copyWith(strokes: [line], rect: boundsOf(line)));
  }

  @override
  Widget build(BuildContext context) {
    final m = _moving ?? mark, roe = context.palette.roe;
    final box = spot.box(m.rect).inflate(m.type.hasStroke && !m.type.isShape ? m.width * spot.zoom / 2 + 4 : 4);

    Widget handle(Offset at, String label, void Function(DragUpdateDetails) drag) => Positioned.fromRect(
      rect: Rect.fromCenter(center: at, width: 44, height: 44),
      child: Semantics(
        label: label,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          dragStartBehavior: DragStartBehavior.down,
          onPanStart: (_) => _begin(),
          onPanUpdate: drag,
          onPanEnd: (_) => _land(),
          child: Center(
            child: Container(
              width: 16,
              height: 16,
              decoration: BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
                border: Border.all(color: roe, width: 3),
              ),
            ),
          ),
        ),
      ),
    );

    // Keep a finger-sized area to grab, however small the mark is.
    final grab = Rect.fromCenter(center: box.center, width: max(44, box.width), height: max(44, box.height));
    return Stack(
      children: [
        Positioned.fromRect(
          rect: box,
          child: IgnorePointer(
            child: Container(
              decoration: BoxDecoration(
                border: Border.all(color: roe, width: 1.5),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
          ),
        ),
        if (m.type.canMove)
          Positioned.fromRect(
            rect: grab,
            child: MouseRegion(
              cursor: SystemMouseCursors.move,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanStart: (_) => _begin(),
                onPanUpdate: _move,
                onPanEnd: (_) => _land(),
                onTap: () => m.type == MarkupType.text ? model.startText(mark, existing: true) : model.select(null),
              ),
            ),
          ),
        if (m.type.isLine) ...[
          handle(spot.point(m.strokes.first.first), 'Move start', (d) => _moveEnd(0, d)),
          handle(spot.point(m.strokes.first.last), 'Move end', (d) => _moveEnd(mark.strokes.first.length - 1, d)),
        ] else if (m.type == MarkupType.text)
          handle(box.centerRight, 'Change width', (d) => _resize(Alignment.centerRight, d))
        else if (m.type.canResize)
          for (final c in const [Alignment.topLeft, Alignment.topRight, Alignment.bottomLeft, Alignment.bottomRight])
            handle(c.withinRect(box), 'Resize', (d) => _resize(c, d)),
      ],
    );
  }
}

/// Types straight onto the page, in the font and size the PDF will have.
class _TextEditor extends StatefulWidget {
  const _TextEditor({super.key, required this.viewer, required this.mark, required this.spot});
  final ViewerModel viewer;
  final Markup mark;
  final PageSpot spot;

  @override
  State<_TextEditor> createState() => _TextEditorState();
}

class _TextEditorState extends State<_TextEditor> with WidgetsBindingObserver {
  late final _text = TextEditingController(text: widget.mark.text);
  final _box = GlobalKey();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _text.dispose();
    super.dispose();
  }

  /// The keyboard slid in. Lift the page if it would cover what's being typed.
  @override
  void didChangeMetrics() => WidgetsBinding.instance.addPostFrameCallback((_) => _clearKeyboard());

  void _clearKeyboard() {
    final box = _box.currentContext?.findRenderObject() as RenderBox?;
    if (!mounted || box == null) return;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    if (keyboard == 0) return;
    final bottom = box.localToGlobal(Offset(0, box.size.height)).dy;
    // Room for the dock with its options above the keyboard.
    final hidden = bottom - (MediaQuery.sizeOf(context).height - keyboard - 230);
    if (hidden > 0) {
      final pdf = widget.viewer.pdf;
      pdf.value = pdf.value.clone()..setTranslationRaw(pdf.value.storage[12], pdf.value.storage[13] - hidden, 0);
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.mark, zoom = widget.spot.zoom, box = widget.spot.box(m.rect);
    return Positioned(
      left: box.left - 1.5,
      top: box.top - 1.5,
      width: box.width + 3,
      child: Container(
        key: _box,
        decoration: BoxDecoration(
          // Dark ink on paper, white ink on slate: whatever the colour, it can be read while typing.
          color: (Color(0xFF000000 | m.color).computeLuminance() > 0.6 ? const Color(0xFF45555B) : Colors.white)
              .withValues(alpha: 0.94),
          border: Border.all(color: context.palette.roe, width: 1.5),
          borderRadius: BorderRadius.circular(3),
        ),
        padding: EdgeInsets.all(textBoxPadding * zoom),
        child: TextField(
          controller: _text,
          autofocus: true,
          maxLines: null,
          textCapitalization: TextCapitalization.sentences,
          keyboardType: TextInputType.multiline,
          textAlign: TextAlign.values.byName(m.align.name),
          cursorColor: context.palette.roe,
          style: textStyleOf(m, zoom),
          decoration: const InputDecoration(
            isCollapsed: true,
            filled: false,
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            contentPadding: EdgeInsets.zero,
          ),
          onChanged: widget.viewer.markup.typed,
        ),
      ),
    );
  }
}
