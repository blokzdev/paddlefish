import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart';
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
  late final _number = widget.viewer.page;

  /// A copy of the page with nothing cropped off, so that what was hidden before can come back.
  PdfDocument? _copy;
  Object? _trouble;

  /// What shows now, and what is to show, as fractions of the whole page.
  Rect _before = _whole, _frame = _whole;
  _Which _which = _Which.this_;

  /// True while the frame is as "Trim margins" made it.
  bool _isFitted = false;

  /// Which sides are being pulled: -1 for left or top, 1 for right or bottom. Both zero moves the whole frame.
  (int, int)? _grip;

  @override
  void initState() {
    super.initState();
    _open();
  }

  Future<void> _open() async {
    setState(() => _trouble = null);
    try {
      final (copy, now) = await _session.openWhole(_number);
      if (!mounted) return unawaited(copy.dispose());
      setState(() {
        _copy = copy;
        // A hair off the edge is no crop.
        _before = _frame = _isWhole(now) ? _whole : now;
      });
    } on Object catch (e) {
      if (mounted) setState(() => _trouble = e);
    }
  }

  static bool _isWhole(Rect r) => r.left < 0.002 && r.top < 0.002 && r.right > 0.998 && r.bottom > 0.998;

  @override
  void dispose() {
    _copy?.dispose();
    super.dispose();
  }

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
      _isFitted = false;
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

  /// Closes the frame around whatever is printed on the pages it is for. False if that came to nothing.
  Future<bool> _fit() async {
    final count = _session.pageCount, forAll = _which == _Which.all && count > 1;
    final found = forAll
        ? await attemptInSteps(context, 'Looking at all pages', (progress) async {
            final found = await _session.findPrint([for (var n = 1; n <= count; n++) n], (page) {
              if (!progress.isStopped) progress.value = 'Page $page of $count';
              return !progress.isStopped;
            });
            return progress.isStopped ? null : (found,);
          })
        : await attempt(context, () async => (await _session.findPrint([_number], (_) => true),));
    if (found == null || !mounted) return false;
    final part = found.$1?.inflate(0.02).intersect(_whole);
    if (part == null) {
      say(context, forAll ? 'These pages are empty.' : 'This page is empty.');
    } else if (_isWhole(part)) {
      say(context, forAll ? 'Some pages have no margins to trim.' : 'This page has no margins to trim.');
    }
    setState(() {
      _frame = part ?? _whole;
      _isFitted = true;
    });
    return true;
  }

  /// Applies the frame to [which] pages. One that was fitted to other pages is fitted again, so that it hides nothing.
  Future<void> _choose(_Which which) async {
    final before = _which;
    setState(() => _which = which);
    if (_isFitted && !await _fit() && mounted) setState(() => _which = before);
  }

  Future<void> _crop() async {
    final pages = _which == _Which.all ? [for (var n = 1; n <= _session.pageCount; n++) n] : [_number];
    final frame = _frame;
    final ok = await attemptSlowly(context, 'Cropping', () async {
      await _session.edit('Crop', (doc) => _session.engine.crop(doc, pages, frame), pages: pages.toSet());
      return true;
    });
    if (ok != null && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final ready = _copy != null && (_which == _Which.all || _frame != _before);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.pop(context),
        if (ready) const SingleActivator(LogicalKeyboardKey.enter): _crop,
      },
      child: Focus(autofocus: true, child: _page(context, ready)),
    );
  }

  Widget _page(BuildContext context, bool ready) {
    final window = MediaQuery.sizeOf(context), isBeside = context.isRoomy && window.width > window.height;
    final copy = _copy, trouble = _trouble;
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
              onPressed: ready ? _crop : null,
              child: const Text('Crop'),
            ),
          ),
        ],
      ),
      // In a window wider than high the page needs all the height there is.
      body: Flex(
        direction: isBeside ? Axis.horizontal : Axis.vertical,
        crossAxisAlignment: isBeside ? CrossAxisAlignment.stretch : CrossAxisAlignment.center,
        children: [
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) {
                if (trouble != null) {
                  return Notice(
                    icon: Icons.report_gmailerrorred_rounded,
                    title: "This page won't open here",
                    body: explain(trouble),
                    actions: [FilledButton(onPressed: _open, child: const Text('Try again'))],
                  );
                }
                if (copy == null) return const Center(child: CircularProgressIndicator());
                final page = copy.pages.single;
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
                                document: copy,
                                pageNumber: 1,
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
                  constraints: BoxConstraints(maxWidth: isBeside ? 280 : 520),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(Gap.l),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_session.pageCount > 1) ...[
                          Segments(
                            options: const {_Which.this_: 'This page', _Which.all: 'All pages'},
                            value: _which,
                            onChanged: _choose,
                          ),
                          const SizedBox(height: Gap.s),
                        ],
                        Wrap(
                          alignment: WrapAlignment.center,
                          spacing: Gap.s,
                          children: [
                            TextButton.icon(
                              onPressed: copy == null ? null : _fit,
                              icon: const Icon(Icons.fit_screen_outlined),
                              label: const Text('Trim margins'),
                            ),
                            TextButton.icon(
                              onPressed: copy == null || _frame == _whole
                                  ? null
                                  : () => setState(() {
                                      _frame = _whole;
                                      _isFitted = false;
                                    }),
                              icon: const Icon(Icons.crop_free_rounded),
                              label: const Text('Whole page'),
                            ),
                          ],
                        ),
                        Text(
                          'What you crop off is hidden, not deleted. You can bring it back here.',
                          style: context.text.bodySmall,
                          textAlign: TextAlign.center,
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
