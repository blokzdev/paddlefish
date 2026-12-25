import 'dart:async';
import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../ui/feedback.dart';
import '../../ui/tokens.dart';
import '../viewer/page_spot.dart';
import '../viewer/page_touch.dart';
import '../viewer/pick_frame.dart';
import '../viewer/viewer_model.dart';
import 'redact_model.dart';

/// Shows what is marked for redaction, in every mode, so a box is never mistaken for the real thing.
class RedactLayer extends StatelessWidget {
  const RedactLayer({super.key, required this.viewer});
  final ViewerModel viewer;

  @override
  Widget build(BuildContext context) {
    final model = viewer.redact, pdf = viewer.pdf;
    return ListenableBuilder(
      listenable: Listenable.merge([pdf, model, model.draft]),
      builder: (context, _) {
        final active = viewer.mode == ViewerMode.redact;
        if (!pdf.isLaidOut || (!active && model.spots.isEmpty)) return const SizedBox.shrink();
        final screen = Offset.zero & pdf.viewSize, draft = model.draft.value, picked = model.picked;
        final home = picked == null ? null : PageSpot.of(pdf, picked.page);
        return Stack(
          clipBehavior: Clip.hardEdge,
          fit: StackFit.expand,
          children: [
            for (final s in model.spots)
              for (final (i, box) in s.boxes.indexed)
                // While a box is dragged, the draft stands in for it.
                if (draft == null || s != picked)
                  if (PageSpot.of(pdf, s.page)?.box(box) case final r? when r.overlaps(screen))
                    Positioned.fromRect(
                      rect: r.inflate(1.5),
                      child: Semantics(
                        button: true,
                        selected: s == picked,
                        label: i > 0
                            ? null
                            : s.words.isEmpty
                            ? l10n.markedForRedaction
                            : l10n.markedReads(s.words),
                        onTapHint: l10n.hintPick,
                        onTap: () {
                          if (!active) viewer.enter(ViewerMode.redact);
                          model.pick(s);
                        },
                        child: const _Box(),
                      ),
                    ),
            for (final (page, box) in model.caught)
              if (PageSpot.of(pdf, page)?.box(box) case final r? when r.overlaps(screen))
                Positioned.fromRect(
                  rect: r.inflate(1.5),
                  child: const IgnorePointer(child: _Box()),
                ),
            if (draft != null)
              for (final box in draft.boxes)
                if (PageSpot.of(pdf, draft.page)?.box(box) case final r?)
                  Positioned.fromRect(rect: r.inflate(1.5), child: const _Box()),
            if (active) _Touch(viewer: viewer),
            if (active && picked != null && home != null)
              picked.isBox
                  ? _BoxFrame(key: ObjectKey(picked), viewer: viewer, spot: picked, home: home)
                  : IgnorePointer(
                      child: Stack(children: [for (final box in picked.boxes) PickBorder(home.box(box).inflate(4))]),
                    ),
          ],
        );
      },
    );
  }
}

/// Turns swipes and taps into marks.
class _Touch extends StatefulWidget {
  const _Touch({required this.viewer});
  final ViewerModel viewer;

  @override
  State<_Touch> createState() => _TouchState();
}

class _TouchState extends State<_Touch> {
  ViewerModel get viewer => widget.viewer;
  RedactModel get model => viewer.redact;

  /// Waits a moment after a tap, in case a second one follows.
  Timer? _tap;
  DateTime _tappedAt = DateTime(0);
  Offset _tapped = Offset.zero;

  @override
  void dispose() {
    _tap?.cancel();
    super.dispose();
  }

  void _end(PageStroke s) {
    if (s.travelled > 6) {
      if (s.travelled > 40 && s.kind == PointerDeviceKind.touch && viewer.settings.isNews('two fingers')) {
        say(context, l10n.useTwoFingersMoveZoom);
      }
      return unawaited(_offerMore(model.drop(s.spot, s.from, s.at)));
    }
    model.draft.value = null;
    final now = DateTime.now(), byMouse = s.kind == PointerDeviceKind.mouse;
    final isSecond = now.difference(_tappedAt) < kDoubleTapTimeout && (s.at - _tapped).distance < 40;
    _tapped = s.at;
    _tappedAt = isSecond ? DateTime(0) : now;
    if (isSecond) {
      if (byMouse) return;
      // Twice enlarges the page, as it does while reading.
      _tap?.cancel();
      model.pick(null);
      return unawaited(viewer.moves.zoomAt(viewer.pdf.localToDocument(s.at)));
    }
    if (model.spotAt(s.at) case final spot?) return model.pick(spot == model.picked ? null : spot);
    if (model.picked != null) return model.pick(null);
    void mark() => unawaited(_offerMore(model.markWord(s.spot, s.at)));
    byMouse ? mark() : _tap = Timer(kDoubleTapTimeout, mark);
  }

  /// Says if what was just marked is in other places too.
  Future<void> _offerMore(Future<RedactSpot?> marking) async {
    final spot = await marking;
    if (spot == null || !_isTelling(spot.words)) return;
    final others = await model.othersLike(spot);
    if (!mounted || others.isEmpty || model.spots.lastOrNull == null || !model.spots.contains(spot)) return;
    say(
      context,
      l10n.alsoIn(others.length, spot.words),
      action: others.length == 1 ? l10n.markIt : l10n.markAll,
      onAction: () => model.add(others),
    );
  }

  /// Names and numbers, not "the" or half a page.
  static bool _isTelling(String words) =>
      words.length <= 60 && words.contains(RegExp(r'\p{Lu}|\d{3}|@', unicode: true)) && words.length > 2;

  @override
  Widget build(BuildContext context) => PageTouch(
    pdf: viewer.pdf,
    reach: 20,
    cursor: model.tool == RedactTool.text ? SystemMouseCursors.text : SystemMouseCursors.precise,
    onStart: (s) => unawaited(model.loadText(s.spot.number)),
    onMove: (s) => s.travelled > 6 ? model.drag(s.spot, s.from, s.at) : null,
    onCancel: () => model.draft.value = null,
    onMenu: (at) {
      final box = context.findRenderObject()! as RenderBox;
      if (model.spotAt(box.globalToLocal(at)) case final spot?) model.pick(spot);
    },
    onEnd: _end,
  );
}

/// Frame and handles around a box that was drawn. Drag the middle to move it, a corner to change it.
class _BoxFrame extends StatefulWidget {
  const _BoxFrame({super.key, required this.viewer, required this.spot, required this.home});
  final ViewerModel viewer;
  final RedactSpot spot;
  final PageSpot home;

  @override
  State<_BoxFrame> createState() => _BoxFrameState();
}

class _BoxFrameState extends State<_BoxFrame> with WidgetsBindingObserver, AboveDock {
  Offset _drag = Offset.zero;
  Rect? _now;

  @override
  ViewerModel get viewer => widget.viewer;
  RedactModel get model => viewer.redact;
  PageSpot get home => widget.home;
  Rect get _box => home.box(widget.spot.boxes.single);

  @override
  Rect? boxOn(RenderBox desk) => _now == null ? _box : null;

  void _begin() => _drag = Offset.zero;

  void _show(Rect box) {
    setState(() => _now = box);
    model.draft.value = model.reshaped(widget.spot, home, box);
  }

  void _move(DragUpdateDetails d) {
    _drag += d.delta;
    _show(home.keepIn(_box.shift(_drag)));
  }

  void _resize(Alignment corner, DragUpdateDetails d) {
    _drag += d.delta;
    final fixed = Alignment(-corner.x, -corner.y).withinRect(_box), at = home.clamp(corner.withinRect(_box) + _drag);
    final size = Offset(max(6, (at.dx - fixed.dx) * corner.x), max(6, (at.dy - fixed.dy) * corner.y));
    _show(Rect.fromPoints(fixed, fixed + Offset(size.dx * corner.x, size.dy * corner.y)));
  }

  void _land() {
    final to = _now;
    model.draft.value = null;
    if (to == null) return;
    setState(() => _now = null);
    model.replace(widget.spot, model.reshaped(widget.spot, home, to));
  }

  @override
  Widget build(BuildContext context) {
    final box = (_now ?? _box).inflate(4);
    final grab = Rect.fromCenter(center: box.center, width: max(44, box.width), height: max(44, box.height));
    Widget handle(Offset at, Alignment corner) =>
        PickHandle(at: at, label: l10n.resize, onStart: _begin, onDrag: (d) => _resize(corner, d), onEnd: _land);
    return Stack(
      children: [
        PickBorder(box),
        PickGrab(
          viewer: viewer,
          box: box,
          onStart: (_) => _begin(),
          onDrag: _move,
          onEnd: _land,
          onTap: (_) => model.pick(null),
        ),
        // Handles on every corner would bury something small, so one stands beside it.
        if (_box.inflate(4).shortestSide < 44)
          handle(grab.bottomRight + const Offset(8, 8), Alignment.bottomRight)
        else
          for (final c in const [Alignment.topLeft, Alignment.topRight, Alignment.bottomLeft, Alignment.bottomRight])
            handle(c.withinRect(box), c),
      ],
    );
  }
}

/// See-through, so what's about to go can still be read.
class _Box extends StatelessWidget {
  const _Box();

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Colors.black.withValues(alpha: 0.3),
      border: Border.all(color: context.palette.roe, width: 1.5),
      borderRadius: BorderRadius.circular(2),
    ),
  );
}
