import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/settings.dart';
import '../../engine/engine.dart';
import '../../l10n/l10n.dart';
import '../../ui/feedback.dart';
import '../../ui/takes_focus.dart';
import '../../ui/tokens.dart';
import '../fill/form_layer.dart';
import '../fill/signature_sheet.dart';
import '../viewer/page_menu.dart';
import '../viewer/page_spot.dart';
import '../viewer/page_touch.dart';
import '../viewer/pick_frame.dart';
import '../viewer/viewer_model.dart';
import 'comment_sheet.dart';
import 'markup_dock.dart' show editComment;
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
      if (!pdf.isLaidOut) return const SizedBox.shrink();
      final draft = model.draft.value, picked = model.selected, typing = model.typing;
      final draftSpot = draft == null ? null : PageSpot.of(pdf, draft.page);
      final pickedSpot = picked == null ? null : PageSpot.of(pdf, picked.page);
      final typingSpot = typing == null ? null : PageSpot.of(pdf, typing.page);
      final night = widget.viewer.settings.tone == PageTone.night;
      return Stack(
        clipBehavior: Clip.hardEdge,
        fit: StackFit.expand,
        children: [
          IgnorePointer(child: CustomPaint(painter: _CommentSigns(widget.viewer, context.palette.roe))),
          // What is being moved stays on the page until it lands. Faded, it doesn't pass for a second one.
          if (draft != null && draft.id == picked?.id && pickedSpot != null)
            Positioned.fromRect(
              rect: pickedSpot.box(picked!.rect).inflate(1),
              child: IgnorePointer(
                child: ColoredBox(color: (night ? const Color(0xFF121212) : Colors.white).withValues(alpha: 0.75)),
              ),
            ),
          if (draftSpot != null)
            IgnorePointer(
              child: CustomPaint(painter: DraftPainter(draft!, draftSpot, _pictureFor(draft), night: night)),
            ),
          if (model.tool != null && typing == null) _DrawSurface(viewer: widget.viewer),
          if (pickedSpot != null)
            _PickedFrame(key: ValueKey(picked!.id), viewer: widget.viewer, mark: picked, spot: pickedSpot),
          if (typingSpot != null) ...[
            GestureDetector(behavior: HitTestBehavior.opaque, onTap: model.finishText),
            _TextEditor(key: ValueKey(typing!.id), viewer: widget.viewer, mark: typing, spot: typingSpot),
          ],
        ],
      );
    },
  );
}

/// Where the tool in hand does its work.
class _DrawSurface extends StatefulWidget {
  const _DrawSurface({required this.viewer});
  final ViewerModel viewer;

  @override
  State<_DrawSurface> createState() => _DrawSurfaceState();
}

class _DrawSurfaceState extends State<_DrawSurface> {
  final _points = <PdfPoint>[];
  DateTime _began = DateTime(0);

  /// Pen strokes the page may not show yet, and when they were made. Without them quick writing would flicker.
  final _wet = <(DateTime, Markup)>[];
  Offset? _eraserAt;

  /// One swipe of the eraser.
  Object _swipe = Object();

  ViewerModel get viewer => widget.viewer;
  MarkupModel get model => viewer.markup;

  static const _freehand = {MarkTool.pen, MarkTool.marker, MarkTool.eraser};

  /// The other end of a pen rubs out what the pen draws.
  MarkTool _toolOf(PageStroke s) =>
      s.kind == PointerDeviceKind.invertedStylus && _freehand.contains(model.tool) ? MarkTool.eraser : model.tool!;

  void _start(PageStroke s) {
    model.isDrawing = true;
    _swipe = Object();
    _points.clear();
    _began = DateTime.now();
    _wet.removeWhere((w) => _began.difference(w.$1) > const Duration(milliseconds: 500));
    if (_toolOf(s).group == ToolGroup.words) unawaited(model.loadText(s.spot.number));
    _draw(s);
  }

  void _move(PageStroke s) {
    if (!model.isDrawing) return;
    if (s.travelled > 4) model.hideOptions();
    _draw(s);
  }

  void _end(PageStroke s) {
    setState(() => _eraserAt = null);
    if (!model.isDrawing) return;
    model.isDrawing = false;
    final spot = s.spot, tool = _toolOf(s), draft = model.draft.value;
    model.hideOptions();
    if (s.travelled < 6 && _tapMark(tool, s.at)) return;
    if (s.travelled < 12 && viewer.mode == ViewerMode.fill) {
      if (viewer.form.fieldAt(s.at) case final field? when fillWith(context, viewer, tool, field)) return;
    }
    if (s.travelled > 40 && s.kind == PointerDeviceKind.touch && viewer.settings.isNews('two fingers')) {
      say(context, l10n.useTwoFingersMoveZoom);
    }
    switch (tool) {
      case MarkTool.eraser:
        break;
      case MarkTool.text:
        if (s.travelled < 12) _startText(spot, s.at);
      case MarkTool.note:
        if (s.travelled < 12) unawaited(_placeNote(spot, s.at));
      case MarkTool.tick || MarkTool.cross || MarkTool.dot:
        if (s.travelled < 12) unawaited(model.tick(tool, spot, s.at));
      case MarkTool.date:
        if (s.travelled < 12) unawaited(_placeDate(spot, s.at));
      case MarkTool.sign:
        if (s.travelled >= 12) break;
        unawaited(signAt(viewer, spot, s.at));
      // Too short a swipe to hold anything is a tap that slipped.
      case _ when tool.group == ToolGroup.words && (s.travelled < 6 || (draft?.quads.isEmpty ?? true)):
        model.draft.value = null;
        unawaited(_markWord(tool, spot, s.at));
      case _ when draft == null:
        break;
      case _ when tool.group == ToolGroup.words:
        unawaited(model.add(draft));
      case MarkTool.pen || MarkTool.marker:
        final stroke = simplifyStroke(_points.toList(), tolerance: 0.35 / spot.zoom);
        final mark = draft.copyWith(strokes: [stroke], rect: boundsOf(stroke));
        _wet.add((DateTime.now(), mark));
        unawaited(model.addInk(mark, began: _began));
      default:
        // A stray tap shouldn't leave a speck behind.
        s.travelled < 6 ? model.draft.value = null : _commit(draft);
    }
  }

  Future<void> _markWord(MarkTool tool, PageSpot spot, Offset at) async {
    var mark = await model.markWordAt(tool, spot, at);
    // A scan may still have to be read.
    if (mark == null && mounted && await viewer.reader.read(spot.number) && mounted) {
      mark = await model.markWordAt(tool, spot, at);
    }
    if (mark != null && mounted) await model.add(mark);
  }

  /// Tapping a mark picks it, so it can be changed without putting the tool down first. Not with a pen, which dots its
  /// i's, or with ticks, which often go inside a drawn box. The eraser has already dealt with anything drawn.
  bool _tapMark(MarkTool tool, Offset at) {
    if (tool == MarkTool.pen || tool == MarkTool.marker) return false;
    if (const {ToolGroup.ticks, ToolGroup.date, ToolGroup.sign}.contains(tool.group)) return false;
    final mark = model.markAt(at);
    if (mark == null || (tool == MarkTool.eraser && mark.type.isInk)) return false;
    // Notes and words often go on top of a highlight or inside a box.
    if ((tool == MarkTool.note || tool == MarkTool.text) && mark.type != tool.type) return false;
    model.draft.value = null;
    tool == MarkTool.text ? model.startText(mark, existing: true) : model.select(mark);
    return true;
  }

  void _commit(Markup m) {
    model.draft.value = m;
    unawaited(model.add(m));
  }

  void _cancel() {
    model.stopDrawing();
    if (_eraserAt != null) setState(() => _eraserAt = null);
  }

  void _draw(PageStroke s) {
    final spot = s.spot, tool = _toolOf(s), at = spot.clamp(s.at), from = s.from;
    switch (tool) {
      case MarkTool.pen || MarkTool.marker:
        _points.add(spot.toPage(at));
        final stroke = _points.toList(), mark = model.newMark(tool, spot, strokes: [stroke]);
        final wet = [
          for (final (_, w) in _wet)
            if (w.type == mark.type && w.page == mark.page && w.color == mark.color && w.width == mark.width)
              ...w.strokes,
        ];
        model.draft.value = mark.copyWith(strokes: [...wet, stroke], rect: boundsOf(stroke));
      case MarkTool.eraser:
        unawaited(model.rub(_eraserAt ?? at, at, swipe: _swipe));
        setState(() => _eraserAt = at);
      case MarkTool.rectangle || MarkTool.ellipse:
        final box = spot.boxToPage(Rect.fromPoints(from, at));
        model.draft.value = model.newMark(tool, spot).copyWith(rect: box);
      case MarkTool.line || MarkTool.arrow:
        final line = [spot.toPage(from), spot.toPage(at)];
        model.draft.value = model.newMark(tool, spot, strokes: [line]).copyWith(rect: boundsOf(line));
      case _ when tool.group != ToolGroup.words:
        break; // These act on a tap, when the finger lifts.
      case _:
        if (s.travelled > 4) model.draft.value = model.markWords(tool, spot, from, at);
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

  Future<void> _placeDate(PageSpot spot, Offset at) async {
    final today = writtenDate(context, DateTime.now());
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
    model.take(null);
    await model.add(await model.fitText(base.copyWith(rect: spot.boxToPage(box))), label: l10n.date, pick: true);
  }

  Future<void> _placeNote(PageSpot spot, Offset at) async {
    final text = await askComment(context);
    if (text.isEmpty || !mounted) return;
    final size = 24 * spot.zoom, box = spot.keepIn(Rect.fromCenter(center: at, width: size, height: size));
    await model.add(model.newMark(MarkTool.note, spot).copyWith(rect: spot.boxToPage(box), text: text));
  }

  @override
  Widget build(BuildContext context) => PageTouch(
    pdf: viewer.pdf,
    freehand: _freehand.contains(model.tool),
    cursor: switch (model.tool?.group) {
      ToolGroup.words || ToolGroup.text => SystemMouseCursors.text,
      _ => SystemMouseCursors.precise,
    },
    onStart: _start,
    onMove: _move,
    onEnd: _end,
    onCancel: _cancel,
    onMenu: (at) => showPageMenu(viewer, at),
    child: _eraserAt == null
        ? const SizedBox.expand()
        : CustomPaint(size: Size.infinite, painter: _EraserPainter(_eraserAt!, context.palette.roe)),
  );
}

/// A small balloon on every mark that has a comment, or nobody would know to look.
class _CommentSigns extends CustomPainter {
  _CommentSigns(this.viewer, this.color);
  final ViewerModel viewer;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final pdf = viewer.pdf, seen = pdf.visibleRect;
    for (final (i, sheet) in pdf.layout.pageLayouts.indexed) {
      final spot = sheet.overlaps(seen) ? PageSpot.of(pdf, i + 1) : null;
      if (spot == null) continue;
      for (final m in viewer.session.marksOn(spot.number)) {
        if (m.type != MarkupType.note && m.hasComment) _paint(canvas, commentSignOf(m, spot));
      }
    }
  }

  void _paint(Canvas canvas, Rect box) {
    final u = box.width / 16, at = box.topLeft;
    Offset p(double x, double y) => at + Offset(x * u, y * u);
    final balloon = Path()
      ..addRRect(RRect.fromRectAndRadius(Rect.fromPoints(p(1, 1), p(15, 12)), Radius.circular(3 * u)))
      ..addPolygon([p(4, 11), p(9, 11), p(4, 15.5)], true);
    final line = Paint()
      ..color = Colors.white
      ..strokeWidth = 1.3 * u
      ..strokeCap = StrokeCap.round;
    canvas
      ..drawPath(
        balloon,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2 * u,
      )
      ..drawPath(balloon, Paint()..color = color)
      ..drawLine(p(4.2, 5), p(11.8, 5), line)
      ..drawLine(p(4.2, 8.2), p(9, 8.2), line);
  }

  @override
  bool shouldRepaint(_CommentSigns old) => true;
}

class _EraserPainter extends CustomPainter {
  _EraserPainter(this.at, this.color);
  final Offset at;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) => canvas
    ..drawCircle(at, eraserSize, Paint()..color = Colors.white.withValues(alpha: 0.6))
    ..drawCircle(
      at,
      eraserSize,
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
  const _PickedFrame({super.key, required this.viewer, required this.mark, required this.spot});
  final ViewerModel viewer;
  final Markup mark;
  final PageSpot spot;

  @override
  State<_PickedFrame> createState() => _PickedFrameState();
}

class _PickedFrameState extends State<_PickedFrame> with WidgetsBindingObserver, AboveDock {
  /// The mark as it is being dragged, before it lands in the PDF.
  Markup? _moving;
  Offset _drag = Offset.zero;
  bool _isLanding = false, _hadOptions = false;

  @override
  ViewerModel get viewer => widget.viewer;

  @override
  Rect? boxOn(RenderBox desk) => model.isDrawing ? null : spot.box(mark.rect);

  Markup get mark => widget.mark;
  PageSpot get spot => widget.spot;
  MarkupModel get model => viewer.markup;

  void _show(Markup m) {
    if (!model.isDrawing) return;
    setState(() => _moving = m);
    model.draft.value = m;
  }

  void _begin() {
    unawaited(model.landNudge());
    _drag = Offset.zero;
    _moving = null;
    model.isDrawing = true;
    model.hideOptions();
  }

  Future<void> _land() async {
    final to = model.isDrawing ? _moving : null;
    model.isDrawing = false;
    if (to != null) {
      _isLanding = true;
      await model.reshape(mark, to);
      _isLanding = false;
    }
    if (mounted) setState(() => _moving = null);
  }

  /// A tap on what is already picked goes a step further: into its words, if it has any.
  void _tap() {
    if (mark.type == MarkupType.text) return model.startText(mark, existing: true);
    mark.hasComment ? unawaited(editComment(context, viewer, mark)) : model.select(null);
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
    var w = (at.dx - fixed.dx) * corner.x, h = (at.dy - fixed.dy) * corner.y;
    if (mark.type.isPicture && box.width > 0 && box.height > 0) {
      // The long side has the limit, or a wide signature could hardly shrink.
      final scale = [w / box.width, h / box.height, least * 2 / box.longestSide].reduce(max);
      (w, h) = (box.width * scale, box.height * scale);
    } else {
      (w, h) = (max(least, w), max(least, h));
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
    if (_hadOptions != model.options) stayInSight();
    _hadOptions = model.options;
    final m = model.isDrawing || _isLanding ? _moving ?? mark : mark;
    Rect framed(Markup m) =>
        spot.box(m.rect).inflate(m.type.hasStroke && !m.type.isShape ? m.width * spot.zoom / 2 + 4 : 4);
    // Which handles there are is settled before a drag, or shrinking a mark would take away the one being held.
    final box = framed(m), isSmall = framed(mark).shortestSide < 44;

    Widget handle(Offset at, String label, void Function(DragUpdateDetails) drag, {bool isBar = false}) =>
        PickHandle(at: at, label: label, onStart: _begin, onDrag: drag, onEnd: _land, isBar: isBar);

    final grab = Rect.fromCenter(center: box.center, width: max(44, box.width), height: max(44, box.height));
    return Stack(
      children: [
        PickBorder(box),
        if (m.type.canMove)
          PickGrab(
            viewer: viewer,
            box: box,
            onStart: (_) => _begin(),
            onDrag: _move,
            onEnd: _land,
            onTap: (_) => _tap(),
            onMenu: (at) => showPageMenu(viewer, at),
          ),
        if (m.type.isLine) ...[
          handle(spot.point(m.strokes.first.first), l10n.moveStart, (d) => _moveEnd(0, d)),
          handle(spot.point(m.strokes.first.last), l10n.moveEnd, (d) => _moveEnd(mark.strokes.first.length - 1, d)),
        ] else if (m.type == MarkupType.text)
          handle(box.centerRight, l10n.changeWidth, (d) => _resize(Alignment.centerRight, d), isBar: true)
        else if (m.type.canResize && isSmall)
          // Handles on every corner would bury something this small, so one stands beside it.
          handle(grab.bottomRight + const Offset(8, 8), l10n.resize, (d) => _resize(Alignment.bottomRight, d))
        else if (m.type.canResize)
          for (final c in const [Alignment.topLeft, Alignment.topRight, Alignment.bottomLeft, Alignment.bottomRight])
            handle(c.withinRect(box), l10n.resize, (d) => _resize(c, d)),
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

class _TextEditorState extends State<_TextEditor> with WidgetsBindingObserver, AboveDock {
  late final _text = TextEditingController(text: widget.mark.text);
  final _box = GlobalKey();
  double? _size;

  @override
  ViewerModel get viewer => widget.viewer;
  @override
  Rect? boxOn(RenderBox desk) => AboveDock.endOf(_box, desk);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.mark, zoom = widget.spot.zoom, box = widget.spot.box(m.rect);
    if (_size != m.fontSize) stayInSight();
    _size = m.fontSize;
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
        child: TakesFocus(
          keeps: true,
          builder: (focus) => TextField(
            controller: _text,
            focusNode: focus,
            // A tap beside it is the page's or the dock's to handle. Changing the font must not end the typing.
            onTapOutside: (_) {},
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
            onChanged: (text) {
              viewer.markup.typed(text);
              stayInSight();
            },
          ),
        ),
      ),
    );
  }
}
