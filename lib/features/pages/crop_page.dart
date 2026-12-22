import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart' hide PdfPoint, PdfRect;

import '../../ui/feedback.dart';
import '../../ui/sheet.dart';
import '../../ui/tokens.dart';
import '../viewer/viewer_model.dart';

enum _Which { this_, all }

/// Trims pages with a frame the reader pulls into place.
class CropPage extends StatefulWidget {
  const CropPage({super.key, required this.viewer});
  final ViewerModel viewer;

  static Route<void> route(ViewerModel viewer) => MaterialPageRoute(builder: (_) => CropPage(viewer: viewer));

  @override
  State<CropPage> createState() => _CropPageState();
}

class _CropPageState extends State<CropPage> {
  static const _whole = Rect.fromLTRB(0, 0, 1, 1), _smallest = 0.08;
  late final _session = widget.viewer.session;
  late final _document = _session.document;
  late final _number = widget.viewer.page;

  /// What to keep, as fractions of the page.
  Rect _frame = _whole;
  _Which _which = _Which.this_;

  /// Which sides are being pulled: -1 for left or top, 1 for right or bottom. Both zero moves the whole frame.
  (int, int)? _grip;

  void _grab(Offset at, Size size) {
    final box = Rect.fromLTRB(
      _frame.left * size.width,
      _frame.top * size.height,
      _frame.right * size.width,
      _frame.bottom * size.height,
    );
    const reach = 32.0;
    int side(double v, double low, double high) {
      final toLow = (v - low).abs(), toHigh = (v - high).abs();
      if (min(toLow, toHigh) > reach) return 0;
      return toLow < toHigh ? -1 : 1;
    }

    final near = box.inflate(reach).contains(at);
    _grip = near ? (side(at.dx, box.left, box.right), side(at.dy, box.top, box.bottom)) : null;
  }

  void _pull(Offset by, Size size) {
    final grip = _grip;
    if (grip == null) return;
    final dx = by.dx / size.width, dy = by.dy / size.height, f = _frame;
    setState(() {
      if (grip == (0, 0)) {
        _frame = f.translate(dx.clamp(-f.left, 1 - f.right), dy.clamp(-f.top, 1 - f.bottom));
      } else {
        _frame = Rect.fromLTRB(
          grip.$1 < 0 ? (f.left + dx).clamp(0, f.right - _smallest) : f.left,
          grip.$2 < 0 ? (f.top + dy).clamp(0, f.bottom - _smallest) : f.top,
          grip.$1 > 0 ? (f.right + dx).clamp(f.left + _smallest, 1) : f.right,
          grip.$2 > 0 ? (f.bottom + dy).clamp(f.top + _smallest, 1) : f.bottom,
        );
      }
    });
  }

  /// Closes the frame around whatever is printed on the page.
  Future<void> _fit() async {
    final page = _document.pages[_number - 1];
    final small = 500 / max(page.width, page.height);
    final image = await page.render(
      fullWidth: page.width * small,
      fullHeight: page.height * small,
      backgroundColor: 0xFFFFFFFF,
    );
    if (image == null) return;
    final found = await compute(_inkIn, (image.pixels, image.width, image.height));
    image.dispose();
    if (!mounted) return;
    if (found == null) return say(context, 'This page is empty.');
    setState(() => _frame = found.inflate(0.02).intersect(_whole));
  }

  static Rect? _inkIn((Uint8List, int, int) m) {
    final (pixels, width, height) = m;
    var left = width, top = height, right = -1, bottom = -1;
    for (var y = 0, i = 0; y < height; y++) {
      for (var x = 0; x < width; x++, i += 4) {
        if (pixels[i] > 240 && pixels[i + 1] > 240 && pixels[i + 2] > 240) continue;
        left = min(left, x);
        right = max(right, x);
        top = min(top, y);
        bottom = max(bottom, y);
      }
    }
    if (right < 0) return null;
    return Rect.fromLTRB(left / width, top / height, (right + 1) / width, (bottom + 1) / height);
  }

  Future<void> _crop() async {
    final pages = _which == _Which.all ? [for (var n = 1; n <= _document.pages.length; n++) n] : [_number];
    final frame = _frame;
    final ok = await attemptSlowly(context, 'Cropping', () async {
      await _session.edit('Crop', (doc) => _session.engine.crop(doc, pages, frame), pages: pages.toSet());
      return true;
    });
    if (ok != null && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final page = _document.pages[_number - 1];
    return Scaffold(
      backgroundColor: context.palette.desk,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Close',
          onPressed: () => Navigator.pop(context),
          icon: const Icon(Icons.close_rounded),
        ),
        title: const Text('Crop'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: Gap.m),
            child: FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
              onPressed: _frame == _whole ? null : _crop,
              child: const Text('Crop'),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) {
                final size = applyBoxFit(
                  BoxFit.contain,
                  Size(page.width, page.height),
                  Size(box.maxWidth - Gap.xxl * 2, box.maxHeight - Gap.xxl * 2),
                ).destination;
                // The gesture area is larger than the page, so its very edges are easy to grab.
                return Center(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onPanDown: (d) => _grab(d.localPosition - const Offset(Gap.xxl, Gap.xxl), size),
                    onPanUpdate: (d) => _pull(d.delta, size),
                    child: Padding(
                      padding: const EdgeInsets.all(Gap.xxl),
                      child: SizedBox.fromSize(
                        size: size,
                        child: Semantics(
                          label: 'Page $_number',
                          value:
                              'Keeping ${(_frame.width * 100).round()}% of the width '
                              'and ${(_frame.height * 100).round()}% of the height',
                          excludeSemantics: true,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              PdfPageView(
                                document: _document,
                                pageNumber: _number,
                                decoration: const BoxDecoration(color: Colors.white),
                              ),
                              CustomPaint(painter: _FramePainter(_frame, context.palette.roe)),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          Material(
            color: context.colors.surface,
            child: SafeArea(
              top: false,
              child: Center(
                heightFactor: 1,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 520),
                  child: Padding(
                    padding: const EdgeInsets.all(Gap.l),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_document.pages.length > 1) ...[
                          Segments(
                            options: const {_Which.this_: 'This page', _Which.all: 'All pages'},
                            value: _which,
                            onChanged: (v) => setState(() => _which = v),
                          ),
                          const SizedBox(height: Gap.s),
                        ],
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Hides the edges without deleting what is there.',
                                style: context.text.bodySmall,
                              ),
                            ),
                            TextButton.icon(
                              onPressed: () => attempt(context, _fit),
                              icon: const Icon(Icons.fit_screen_outlined),
                              label: const Text('Trim margins'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FramePainter extends CustomPainter {
  const _FramePainter(this.frame, this.color);
  final Rect frame;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final box = Rect.fromLTRB(
      frame.left * size.width,
      frame.top * size.height,
      frame.right * size.width,
      frame.bottom * size.height,
    );
    canvas
      ..drawPath(
        Path()
          ..addRect(Offset.zero & size)
          ..addRect(box)
          ..fillType = PathFillType.evenOdd,
        Paint()..color = const Color(0x99101A1C),
      )
      ..drawRect(
        box,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    final thick = Paint()
      ..color = color
      ..strokeWidth = 6
      ..strokeCap = StrokeCap.round;
    const arm = 18.0;
    for (final (corner, sx, sy) in [
      (box.topLeft, 1, 1),
      (box.topRight, -1, 1),
      (box.bottomLeft, 1, -1),
      (box.bottomRight, -1, -1),
    ]) {
      canvas
        ..drawLine(corner, corner.translate(arm * sx, 0), thick)
        ..drawLine(corner, corner.translate(0, arm * sy), thick);
    }
    for (final (middle, across) in [
      (box.topCenter, true),
      (box.bottomCenter, true),
      (box.centerLeft, false),
      (box.centerRight, false),
    ]) {
      final half = across ? const Offset(arm / 2, 0) : const Offset(0, arm / 2);
      canvas.drawLine(middle - half, middle + half, thick);
    }
  }

  @override
  bool shouldRepaint(_FramePainter old) => old.frame != frame || old.color != color;
}
