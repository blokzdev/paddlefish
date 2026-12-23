import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/semantics.dart' show SemanticsProperties;
import 'package:material_ui/material_ui.dart';

import '../../engine/engine.dart';
import '../../ui/takes_focus.dart';
import '../../ui/tokens.dart';
import '../viewer/page_spot.dart';
import '../viewer/pick_frame.dart';
import '../viewer/viewer_model.dart';
import 'edit_model.dart';

/// Sits over the pages while editing: shows what can be changed, and puts handles or a text field on what is picked.
/// Taps reach it through the pages underneath, so they still scroll and zoom.
class EditLayer extends StatelessWidget {
  const EditLayer({super.key, required this.viewer});
  final ViewerModel viewer;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([viewer.pdf, viewer.edit]),
    builder: (context, _) {
      final pdf = viewer.pdf, model = viewer.edit;
      if (viewer.mode != ViewerMode.edit || !pdf.isLaidOut) return const SizedBox.shrink();
      final screen = Offset.zero & pdf.viewSize, picked = model.picked, typing = model.typing;
      final spots = [
        for (var n = 1; n <= pdf.pages.length; n++)
          if (PageSpot.of(pdf, n) case final spot? when spot.rect.overlaps(screen)) spot,
      ];
      final pickedSpot = picked == null ? null : PageSpot.of(pdf, picked.page);
      final typingSpot = typing == null ? null : PageSpot.of(pdf, typing.page);
      return Stack(
        clipBehavior: Clip.hardEdge,
        fit: StackFit.expand,
        children: [
          if (picked == null && typing == null && !model.isPlacing)
            for (final spot in spots)
              if (model.partsOn(spot.number) case final parts?)
                CustomPaint(painter: _Outlines(spot, parts, context.palette.river.withValues(alpha: 0.4), model.pick)),
          if (pickedSpot != null && typing == null)
            _PartFrame(key: ObjectKey(picked!.text ?? picked.picture), viewer: viewer, part: picked, spot: pickedSpot),
          if (typingSpot != null) ...[
            if (typing!.block case final block?)
              Positioned.fromRect(
                rect: typingSpot.box(block.rect).inflate(2),
                child: ColoredBox(color: _paperFor(typing.look)),
              ),
            _TypeOver(key: ObjectKey(typing), viewer: viewer, typing: typing, spot: typingSpot),
          ],
        ],
      );
    },
  );
}

/// A faint line around everything on a page that can be changed. Painted in one go, as a page may hold hundreds.
class _Outlines extends CustomPainter {
  _Outlines(this.spot, this.parts, this.color, this.pick);
  final PageSpot spot;
  final PageParts parts;
  final Color color;
  final void Function(EditPart) pick;

  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke;
    canvas.clipRect(Offset.zero & size);
    for (final r in parts.texts.map((t) => t.rect).followedBy(parts.pictures.map((p) => p.rect))) {
      final box = spot.box(r).inflate(2);
      if (box.overlaps(Offset.zero & size)) {
        canvas.drawRRect(RRect.fromRectAndRadius(box, const Radius.circular(2)), line);
      }
    }
  }

  /// Taps go to the pages underneath, which know them from scrolling and zooming.
  @override
  bool hitTest(Offset position) => false;

  @override
  SemanticsBuilderCallback get semanticsBuilder => (size) {
    CustomPainterSemantics? describe(PdfRect r, String label, EditPart part) {
      final box = spot.box(r);
      if (!box.overlaps(Offset.zero & size)) return null;
      return CustomPainterSemantics(
        rect: box,
        properties: SemanticsProperties(
          button: true,
          label: label,
          textDirection: TextDirection.ltr,
          onTap: () => pick(part),
        ),
      );
    }

    return [
      for (final t in parts.texts) ?describe(t.rect, 'Text: ${t.text}', EditPart(spot.number, text: t)),
      for (final p in parts.pictures) ?describe(p.rect, 'Picture', EditPart(spot.number, picture: p)),
    ];
  };

  @override
  bool shouldRepaint(_Outlines old) => old.spot.rect != spot.rect || old.parts != parts || old.color != color;
}

/// Frame and handles around what is picked. While it is dragged, a copy of how it looks goes along.
class _PartFrame extends StatefulWidget {
  const _PartFrame({super.key, required this.viewer, required this.part, required this.spot});
  final ViewerModel viewer;
  final EditPart part;
  final PageSpot spot;

  @override
  State<_PartFrame> createState() => _PartFrameState();
}

class _PartFrameState extends State<_PartFrame> {
  /// Where it is being dragged to, and how the page looked before.
  Rect? _to;
  Rect _from = Rect.zero;
  ui.Image? _look;
  Offset _drag = Offset.zero;

  EditModel get model => widget.viewer.edit;
  PageSpot get spot => widget.spot;
  Rect get box => spot.box(widget.part.rect);

  @override
  void dispose() {
    _look?.dispose();
    super.dispose();
  }

  void _begin() {
    if (model.isBusy) return;
    _look?.dispose();
    _look = widget.viewer.takeLook?.call();
    _drag = Offset.zero;
    setState(() => _to = _from = box);
  }

  void _move(DragUpdateDetails d) {
    if (_to == null) return;
    _drag += d.delta;
    setState(() => _to = spot.keepIn(_from.shift(_drag)));
  }

  void _resize(Alignment corner, DragUpdateDetails d) {
    if (_to == null) return;
    _drag += d.delta;
    final fixed = Alignment(-corner.x, -corner.y).withinRect(_from);
    final at = spot.clamp(corner.withinRect(_from) + _drag);
    // Pictures keep their shape, and never get too small to grab again.
    final least = 16 / min(_from.width, _from.height);
    final scale = max(
      least,
      max((at.dx - fixed.dx) * corner.x / _from.width, (at.dy - fixed.dy) * corner.y / _from.height),
    );
    final far = fixed + Offset(_from.width * corner.x, _from.height * corner.y) * scale;
    setState(() => _to = Rect.fromPoints(fixed, far));
  }

  void _widen(DragUpdateDetails d) {
    if (_to == null) return;
    _drag += d.delta;
    final right = (_from.right + _drag.dx).clamp(_from.left + 24, max(_from.left + 24, spot.rect.right)).toDouble();
    setState(() => _to = Rect.fromLTRB(_from.left, _from.top, right, _from.bottom));
  }

  Future<void> _land(Future<void> Function(Rect to) change) async {
    final to = _to;
    if (to == null) return;
    if ((to.topLeft - _from.topLeft).distance + (to.bottomRight - _from.bottomRight).distance > 2) await change(to);
    if (mounted) setState(() => _to = null);
  }

  Future<void> _landMove() => _land((to) {
    final a = spot.toPage(_from.topLeft), b = spot.toPage(to.topLeft);
    return model.move(b.x - a.x, b.y - a.y);
  });

  @override
  Widget build(BuildContext context) {
    final text = widget.part.text, at = _to ?? box, frame = at.inflate(4);
    // Text runs left to right on screen, so its right edge can be dragged.
    final isLevel = text != null && cos(text.angle - spot.turns * pi / 2) > 0.999;
    final grab = Rect.fromCenter(center: frame.center, width: max(44, frame.width), height: max(44, frame.height));
    return Stack(
      children: [
        if (_to != null && _look != null && at != _from)
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                painter: _GhostPainter(
                  _look!,
                  _from.inflate(2),
                  at.inflate(2),
                  widens: text != null && at.size != _from.size,
                ),
              ),
            ),
          ),
        PickBorder(frame),
        Positioned.fromRect(
          rect: grab,
          child: MouseRegion(
            cursor: SystemMouseCursors.move,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanStart: (_) => _begin(),
              onPanUpdate: _move,
              onPanEnd: (_) => _landMove(),
              onTap: () => text != null && text.canType ? model.startTyping() : model.pick(null),
            ),
          ),
        ),
        if (isLevel)
          PickHandle(
            // Clear of the last letters.
            at: frame.centerRight + const Offset(7, 0),
            label: 'Change width',
            onStart: _begin,
            onDrag: _widen,
            onEnd: () => _land((to) => model.setWidth(to.width / spot.zoom)),
          ),
        if (text == null)
          for (final c in const [Alignment.topLeft, Alignment.topRight, Alignment.bottomLeft, Alignment.bottomRight])
            PickHandle(
              at: c.withinRect(frame),
              label: 'Resize',
              onStart: _begin,
              onDrag: (d) => _resize(c, d),
              onEnd: () => _land((to) => model.resize(spot.boxToPage(to))),
            ),
      ],
    );
  }
}

/// Fades what is being dragged where it was, and draws it where it is going.
class _GhostPainter extends CustomPainter {
  _GhostPainter(this.look, this.from, this.to, {required this.widens});
  final ui.Image look;
  final Rect from, to;

  /// Text that only gets another width isn't stretched. Its words move once it lands.
  final bool widens;

  @override
  void paint(Canvas canvas, Size size) {
    if (widens) return;
    final scale = look.width / size.width;
    final part = Rect.fromLTRB(from.left * scale, from.top * scale, from.right * scale, from.bottom * scale);
    canvas
      ..drawRect(from, Paint()..color = Colors.white.withValues(alpha: 0.7))
      ..drawImageRect(look, part, to, Paint()..filterQuality = FilterQuality.medium);
  }

  @override
  bool shouldRepaint(_GhostPainter old) => old.to != to || old.look != look;
}

/// Dark letters go on white, light ones on slate, so whatever the color, it can be read while typing.
Color _paperFor(TextLook look) =>
    Color(0xFF000000 | look.color).computeLuminance() > 0.6 ? const Color(0xFF45555B) : Colors.white;

/// Types over text where it stands, in a font of the same kind and size.
class _TypeOver extends StatefulWidget {
  const _TypeOver({super.key, required this.viewer, required this.typing, required this.spot});
  final ViewerModel viewer;
  final TypedText typing;
  final PageSpot spot;

  @override
  State<_TypeOver> createState() => _TypeOverState();
}

class _TypeOverState extends State<_TypeOver> with WidgetsBindingObserver, AboveDock {
  late final _text = TextEditingController(text: widget.typing.text);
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
    final t = widget.typing, spot = widget.spot, zoom = spot.zoom, block = t.block, model = widget.viewer.edit;
    if (_size != t.look.size) stayInSight();
    _size = t.look.size;
    final grown = block == null ? 1.0 : t.look.size / block.look.size;
    final pitch = block == null ? t.look.size * 1.2 : block.pitch * grown;
    final style = TextStyle(
      fontFamily: t.look.type.family,
      fontWeight: t.look.bold ? FontWeight.bold : FontWeight.normal,
      fontStyle: t.look.italic ? FontStyle.italic : FontStyle.normal,
      fontSize: t.look.size * zoom,
      height: pitch / t.look.size,
      leadingDistribution: TextLeadingDistribution.even,
      letterSpacing: 0,
      color: Color(0xFF000000 | t.look.color),
    );
    final probe = TextPainter(
      text: TextSpan(text: 'x', style: style),
      textDirection: TextDirection.ltr,
    )..layout();
    final baseline = probe.computeDistanceToActualBaseline(TextBaseline.alphabetic);
    probe.dispose();

    // Everything below is measured along the text, from where its first line starts.
    final angle = spot.turns * pi / 2 - t.angle, start = spot.point(t.at);
    final isLong = block != null && block.lines.length > 1;
    final level = angle.abs() < 0.01, box = block == null ? null : spot.box(block.rect);
    final align = block?.align ?? MarkupAlign.left;
    const pad = 6.0;
    // On a phone the whole width may not fit at a size that's easy to read. Lines then break sooner while typing.
    final most = widget.viewer.pdf.viewSize.width - 2 * (Gap.l + pad);
    double left, room;
    if (level && box != null) {
      // Lines may be typed up to the edge of the paper. A paragraph keeps its width.
      final low = min(box.left, spot.rect.left + 24 * zoom), high = max(box.right, spot.rect.right - 24 * zoom);
      final reach = min(box.center.dx - low, high - box.center.dx);
      (left, room) = isLong && !block.text.contains('\n')
          ? (box.left, box.width + 2)
          : switch (align) {
              MarkupAlign.left => (box.left, high - box.left),
              MarkupAlign.center => (box.center.dx - reach, 2 * reach),
              MarkupAlign.right => (low, box.right - low),
            };
    } else {
      (left, room) = (start.dx, t.width * zoom * (block == null || isLong ? 1 : 1.5));
    }
    if (level && room > most) {
      left += switch (align) {
        MarkupAlign.left => 0,
        MarkupAlign.center => (room - most) / 2,
        MarkupAlign.right => room - most,
      };
      room = most;
    }
    final width = room + 2 * pad;
    return Positioned(
      left: left - pad,
      top: start.dy - baseline - pad,
      width: width,
      child: Transform.rotate(
        angle: angle,
        alignment: Alignment.topLeft,
        origin: Offset(start.dx - left + pad, baseline + pad),
        child: Align(
          alignment: switch (align) {
            _ when !level => Alignment.topLeft,
            MarkupAlign.left => Alignment.topLeft,
            MarkupAlign.center => Alignment.topCenter,
            MarkupAlign.right => Alignment.topRight,
          },
          heightFactor: 1,
          child: IntrinsicWidth(
            child: Container(
              key: _box,
              constraints: BoxConstraints(
                minWidth: isLong
                    ? min(width, (box?.width ?? 0) + 2 * pad)
                    : min(width, max(box?.width ?? 0, 48) + 2 * pad),
              ),
              padding: const EdgeInsets.all(pad),
              decoration: BoxDecoration(
                color: _paperFor(t.look),
                border: Border.all(color: context.palette.roe, width: 1.5, strokeAlign: BorderSide.strokeAlignOutside),
                borderRadius: BorderRadius.circular(3),
              ),
              child: TakesFocus(
                builder: (focus) => TextField(
                  controller: _text,
                  focusNode: focus,
                  readOnly: model.isBusy,
                  maxLines: null,
                  textCapitalization: TextCapitalization.sentences,
                  keyboardType: TextInputType.multiline,
                  textAlign: level ? TextAlign.values.byName(align.name) : TextAlign.left,
                  cursorColor: context.palette.roe,
                  style: style,
                  strutStyle: StrutStyle.disabled,
                  decoration: const InputDecoration(
                    isCollapsed: true,
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    contentPadding: EdgeInsets.zero,
                  ),
                  onTapOutside: (_) {},
                  onChanged: (v) {
                    t.text = v;
                    stayInSight();
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
