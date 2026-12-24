import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart' hide PdfPoint, PdfRect;

import 'page_spot.dart';

/// One finger, pen or mouse at work on a page.
class PageStroke {
  PageStroke(this.spot, this.from, this.kind) : at = from;
  final PageSpot spot;
  final PointerDeviceKind kind;

  /// Where it started and where it is, in the viewer's coordinates.
  final Offset from;
  Offset at;

  /// How far it has moved in all. Small means it was a tap.
  double travelled = 0;
}

/// Takes every touch over the pages. One finger works, two move the page. While a stylus is on the page, a hand resting
/// beside it does nothing.
class PageTouch extends StatefulWidget {
  const PageTouch({
    super.key,
    required this.pdf,
    required this.onStart,
    required this.onMove,
    required this.onEnd,
    required this.onCancel,
    this.onMenu,
    this.freehand = false,
    this.reach = 0,
    this.cursor = SystemMouseCursors.precise,
    this.child = const SizedBox.expand(),
  });
  final PdfViewerController pdf;
  final void Function(PageStroke stroke) onStart, onMove, onEnd;
  final VoidCallback onCancel;

  /// Told where on the screen the reader right-clicked.
  final ValueChanged<Offset>? onMenu;
  final MouseCursor cursor;

  /// Whether every move leaves a line. Once a stylus has been used, fingers then only move the page, so that a palm can't
  /// scribble.
  final bool freehand;

  /// How far off a page a touch may start and still count for it.
  final double reach;
  final Widget child;

  @override
  State<PageTouch> createState() => _PageTouchState();
}

class _PageTouchState extends State<PageTouch> {
  static bool _stylusSeen = false;
  static bool _isStylus(PointerDeviceKind kind) =>
      kind == PointerDeviceKind.stylus || kind == PointerDeviceKind.invertedStylus;

  final _down = <int, Offset>{};
  int? _working;
  PageStroke? _stroke;

  void _start(PointerDownEvent e) {
    if (e.kind == PointerDeviceKind.mouse && e.buttons != kPrimaryButton) {
      if (e.buttons == kSecondaryButton && _working == null) widget.onMenu?.call(e.position);
      return;
    }
    if (_isStylus(e.kind)) {
      _stylusSeen = true;
      if (_working != null) _cancel();
      _down.clear();
    } else if (_working != null && _isStylus(_stroke!.kind)) {
      return;
    }
    _down[e.pointer] = e.localPosition;
    if (_down.length > 1) return _cancel();
    if (widget.freehand && _stylusSeen && e.kind == PointerDeviceKind.touch) return;
    final spot = PageSpot.under(widget.pdf, e.localPosition, reach: widget.reach);
    if (spot == null) return;
    _working = e.pointer;
    widget.onStart(_stroke = PageStroke(spot, e.localPosition, e.kind));
  }

  void _move(PointerMoveEvent e) {
    final before = Map.of(_down);
    if (!before.containsKey(e.pointer)) return;
    _down[e.pointer] = e.localPosition;
    if (e.pointer == _working) {
      _stroke!
        ..travelled += (e.localPosition - before[e.pointer]!).distance
        ..at = e.localPosition;
      widget.onMove(_stroke!);
    } else {
      _drag(before);
    }
  }

  void _end(PointerEvent e) {
    _down.remove(e.pointer);
    if (e.pointer != _working) return;
    _working = null;
    if (e is PointerCancelEvent) return _cancel();
    widget.onEnd(_stroke!..at = e.localPosition);
  }

  void _cancel() {
    _working = null;
    widget.onCancel();
  }

  /// Moves and zooms the page to follow one or two fingers.
  void _drag(Map<int, Offset> before) {
    final pdf = widget.pdf, ids = _down.keys.take(2).toList();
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
    cursor: widget.cursor,
    child: Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _start,
      onPointerMove: _move,
      onPointerUp: _end,
      onPointerCancel: _end,
      // Wheels and touchpads still move and zoom the page.
      onPointerSignal: (e) =>
          GestureBinding.instance.pointerSignalResolver.register(e, widget.pdf.handlePointerSignalEvent),
      onPointerPanZoomStart: widget.pdf.handlePointerPanZoomEvent,
      onPointerPanZoomUpdate: widget.pdf.handlePointerPanZoomEvent,
      onPointerPanZoomEnd: widget.pdf.handlePointerPanZoomEvent,
      // Wins every touch, so the viewer underneath doesn't scroll or select while we work.
      child: RawGestureDetector(
        behavior: HitTestBehavior.translucent,
        gestures: {
          EagerGestureRecognizer: GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(
            EagerGestureRecognizer.new,
            (_) {},
          ),
        },
        child: widget.child,
      ),
    ),
  );
}
