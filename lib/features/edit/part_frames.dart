import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../engine/engine.dart';
import '../../l10n/l10n.dart';
import '../../ui/keys.dart';
import '../../ui/tokens.dart';
import '../viewer/page_spot.dart';
import '../viewer/pick_frame.dart';
import '../viewer/viewer_model.dart';
import 'edit_menu.dart';
import 'edit_model.dart';
import 'guides.dart';

/// Frames and handles around what is picked, and around what a mouse is over, which can be picked and dragged in one go.
/// While something is dragged, a copy of how it looks goes along.
class PartFrames extends StatefulWidget {
  const PartFrames({super.key, required this.viewer});
  final ViewerModel viewer;

  @override
  State<PartFrames> createState() => _PartFramesState();
}

class _PartFramesState extends State<PartFrames> with WidgetsBindingObserver, AboveDock {
  Offset? _mouse;

  /// Where what is picked was when a drag began, and where it is now. Null in between drags.
  Rect? _from, _to;
  Offset _drag = Offset.zero;
  List<Guide> _guides = const [];

  /// Whether the drag only makes text wider or narrower.
  bool _isWidening = false;

  /// How the page looked before anything was moved.
  ui.Image? _look;
  Object? _shown;

  @override
  ViewerModel get viewer => widget.viewer;
  EditModel get model => viewer.edit;
  PageSpot? get _spot => model.picks.isEmpty ? null : PageSpot.of(viewer.pdf, model.picks.first.page);

  @override
  void initState() {
    super.initState();
    model.addListener(_changed);
  }

  @override
  void dispose() {
    model.removeListener(_changed);
    _look?.dispose();
    super.dispose();
  }

  @override
  Rect? boxOn(RenderBox desk) => _from != null || model.typing != null ? null : _around(_spot);

  Rect? _around(PageSpot? spot) =>
      spot == null ? null : [for (final p in model.picks) spot.box(p.rect)].reduce((a, b) => a.expandToInclude(b));

  void _changed() {
    // A picture of the page has to be taken before the first nudge shows.
    if (model.nudged != Offset.zero && _look == null) _takeLook();
    if (model.nudged == Offset.zero && _from == null) _dropLook();
    final shown = (model.picks, model.typing == null, model.options);
    if (shown == _shown) return;
    _shown = shown;
    model.picks.isEmpty ? viewer.lift.letGo(this) : stayInSight();
  }

  void _takeLook() {
    _dropLook();
    _look = viewer.takeLook?.call();
  }

  void _dropLook() {
    _look?.dispose();
    _look = null;
  }

  // Dragging ----------------------------------------------------------------------------------------------------------

  void _begin(EditPart part) {
    if (model.isBusy || model.typing != null) return;
    if (!model.picks.contains(part)) model.pick(part);
    _hold();
  }

  void _hold({bool widens = false}) {
    if (model.isBusy) return;
    final box = _around(_spot);
    if (box == null) return;
    _takeLook();
    _drag = Offset.zero;
    _isWidening = widens;
    setState(() => _from = _to = box);
  }

  void _move(DragUpdateDetails d) {
    final from = _from, spot = _spot;
    if (from == null || spot == null) return;
    _drag += d.delta;
    _mouse = _mouse == null ? null : _mouse! + d.delta;
    final parts = model.partsOn(spot.number), picks = model.picks.map((p) => p.key).toSet();
    final screen = Offset.zero & viewer.pdf.viewSize;
    final others = [
      for (final r in [
        ...?parts?.texts.where((t) => !picks.contains(t)).map((t) => t.rect),
        ...?parts?.pictures.where((p) => !picks.contains(p)).map((p) => p.rect),
      ])
        if (spot.box(r) case final box when box.overlaps(screen)) box,
    ];
    final (to, guides) = lineUp(spot.keepIn(from.shift(_drag)), others, spot.rect);
    setState(() {
      _to = spot.keepIn(to);
      _guides = guides;
    });
  }

  void _resize(Alignment corner, DragUpdateDetails d) {
    final from = _from, spot = _spot;
    if (from == null || spot == null) return;
    _drag += d.delta;
    final fixed = Alignment(-corner.x, -corner.y).withinRect(from);
    final at = spot.clamp(corner.withinRect(from) + _drag);
    // Pictures keep their shape, and never get too small to grab again.
    final least = 16 / min(from.width, from.height);
    final scale = max(
      least,
      max((at.dx - fixed.dx) * corner.x / from.width, (at.dy - fixed.dy) * corner.y / from.height),
    );
    final far = fixed + Offset(from.width * corner.x, from.height * corner.y) * scale;
    setState(() => _to = Rect.fromPoints(fixed, far));
  }

  /// Text on the right edge grows from there, and centered text to both sides at once.
  void _widen(MarkupAlign align, DragUpdateDetails d) {
    final from = _from, spot = _spot;
    if (from == null || spot == null) return;
    _drag += d.delta;
    final paper = spot.rect;
    setState(() {
      _to = switch (align) {
        MarkupAlign.left => Rect.fromLTRB(
          from.left,
          from.top,
          (from.right + _drag.dx).clamp(from.left + 24, max(from.left + 24, paper.right)).toDouble(),
          from.bottom,
        ),
        MarkupAlign.right => Rect.fromLTRB(
          (from.left + _drag.dx).clamp(min(from.right - 24, paper.left), from.right - 24).toDouble(),
          from.top,
          from.right,
          from.bottom,
        ),
        MarkupAlign.center => Rect.fromCenter(
          center: from.center,
          width: (from.width + 2 * _drag.dx)
              .clamp(24, max(24, 2 * min(from.center.dx - paper.left, paper.right - from.center.dx)))
              .toDouble(),
          height: from.height,
        ),
      };
    });
  }

  Future<void> _land(Future<void> Function(Rect from, Rect to) change) async {
    final from = _from, to = _to;
    if (from == null || to == null) return;
    setState(() => _guides = const []);
    if ((to.topLeft - from.topLeft).distance + (to.bottomRight - from.bottomRight).distance > 2) {
      await change(from, to);
    }
    if (!mounted) return;
    _dropLook();
    setState(() => _from = _to = null);
    stayInSight();
  }

  Future<void> _landMove() => _land((from, to) {
    final spot = _spot!, a = spot.toPage(from.topLeft), b = spot.toPage(to.topLeft);
    return model.move(b.x - a.x, b.y - a.y);
  });

  // Showing -----------------------------------------------------------------------------------------------------------

  /// Where [part] is right now, which may be on its way somewhere.
  Rect _place(EditPart part, PageSpot spot) {
    final box = spot.box(part.rect), from = _from, to = _to;
    if (from == null || to == null) return box.shift(model.nudged * spot.zoom);
    return to.size == from.size ? box.shift(to.topLeft - from.topLeft) : to;
  }

  EditPart? _under(Offset? at) {
    if (at == null || model.isPlacing || model.isBusy) return null;
    final spot = PageSpot.under(viewer.pdf, at);
    return spot == null ? null : model.partAt(spot, at);
  }

  void _hover(Offset? at) {
    if (_from != null || _under(at) == _under(_mouse) && (at == null) == (_mouse == null)) {
      _mouse = at;
    } else {
      setState(() => _mouse = at);
    }
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    // A finger isn't over anything once it is gone.
    onPointerDown: (e) => e.kind == PointerDeviceKind.touch ? _hover(null) : null,
    child: MouseRegion(
      opaque: false,
      hitTestBehavior: HitTestBehavior.translucent,
      cursor: model.isPlacing ? SystemMouseCursors.precise : MouseCursor.defer,
      onHover: (e) => _hover(e.localPosition),
      onExit: (_) => _hover(null),
      child: Stack(clipBehavior: Clip.none, children: _frames(context)),
    ),
  );

  List<Widget> _frames(BuildContext context) {
    final typing = model.typing, spot = _spot, river = context.palette.river;
    final picks = typing != null || spot == null ? const <EditPart>[] : model.picks;
    var over = _from == null ? _under(_mouse) : null;
    if (over != null && (picks.contains(over) || identical(over.text, typing?.block))) over = null;
    final overSpot = over == null ? null : PageSpot.of(viewer.pdf, over.page);

    Widget grab(EditPart part, Rect box, {required bool isPicked}) {
      final canType = part.text?.canType ?? false;
      return PickGrab(
        key: ObjectKey(part.key),
        viewer: viewer,
        box: box,
        cursor: canType && !isPicked ? SystemMouseCursors.text : SystemMouseCursors.move,
        onStart: (_) => _begin(part),
        onDrag: _move,
        onEnd: _landMove,
        onTap: (d) => model.tapAt(
          _local(d.globalPosition),
          opens: d.kind == PointerDeviceKind.mouse,
          adds: addsToPicks,
          on: part,
        ),
        onHold: (d) {
          HapticFeedback.selectionClick();
          model.tapAt(_local(d.globalPosition), adds: true, on: part);
        },
        onMenu: (at) => showEditMenu(viewer, at, on: part),
      );
    }

    final alone = picks.length == 1 ? picks.single : null, text = alone?.text;
    final frame = alone == null ? Rect.zero : _place(alone, spot!).inflate(4);
    // Only text that runs across the screen can be made wider there, and only where that moves words from line to line.
    final wraps = text != null && text.lines.length > 1 && cos(text.angle - spot!.turns * pi / 2) > 0.999;
    final onLeft = text?.align == MarkupAlign.right;
    return [
      if (_look != null && spot != null && !_isWidening)
        if ([for (final p in picks) (spot.box(p.rect), _place(p, spot))] case final moves
            when moves.any((m) => m.$1 != m.$2))
          Positioned.fill(
            child: IgnorePointer(child: CustomPaint(painter: _GhostPainter(_look!, moves))),
          ),
      if (_guides.isNotEmpty)
        Positioned.fill(
          child: IgnorePointer(child: CustomPaint(painter: GuidePainter(_guides, context.palette.roe))),
        ),
      if (over != null)
        Positioned.fromRect(
          rect: overSpot!.box(over.rect).inflate(3),
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: river.withValues(alpha: 0.08),
                border: Border.all(color: river, width: 1.5),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
          ),
        ),
      for (final p in picks) PickBorder(_place(p, spot!).inflate(4)),
      if (over != null) grab(over, overSpot!.box(over.rect).inflate(3), isPicked: false),
      for (final p in picks) grab(p, _place(p, spot!).inflate(4), isPicked: true),
      if (wraps)
        PickHandle(
          // Clear of the last letters.
          at: onLeft ? frame.centerLeft - const Offset(7, 0) : frame.centerRight + const Offset(7, 0),
          label: l10n.changeWidth,
          isBar: true,
          onStart: () => _hold(widens: true),
          onDrag: (d) => _widen(text.align, d),
          onEnd: () => _land((_, to) => model.setWidth(to.width / spot.zoom)),
        ),
      if (alone?.picture != null)
        for (final c in const [Alignment.topLeft, Alignment.topRight, Alignment.bottomLeft, Alignment.bottomRight])
          PickHandle(
            at: c.withinRect(frame),
            label: l10n.resize,
            onStart: _hold,
            onDrag: (d) => _resize(c, d),
            onEnd: () => _land((_, to) => model.resize(spot!.boxToPage(to))),
          ),
    ];
  }

  Offset _local(Offset global) => (context.findRenderObject()! as RenderBox).globalToLocal(global);
}

/// Fades what is being moved where it was, and draws it where it is going.
class _GhostPainter extends CustomPainter {
  _GhostPainter(this.look, this.moves);
  final ui.Image look;
  final List<(Rect from, Rect to)> moves;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = look.width / size.width, veil = Paint()..color = Colors.white.withValues(alpha: 0.7);
    for (final (from, _) in moves) {
      canvas.drawRect(from.inflate(2), veil);
    }
    for (final (from, to) in moves) {
      final r = from.inflate(2);
      final part = Rect.fromLTRB(r.left * scale, r.top * scale, r.right * scale, r.bottom * scale);
      canvas.drawImageRect(look, part, to.inflate(2), Paint()..filterQuality = FilterQuality.medium);
    }
  }

  @override
  bool shouldRepaint(_GhostPainter old) => old.look != look || old.moves != moves;
}
