import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../engine/paper.dart';
import '../../l10n/l10n.dart';
import '../../ui/feedback.dart';
import '../../ui/tokens.dart';

/// Lets the user pull the corners to where the paper is in a photo. Closes with them.
class CornersPage extends StatefulWidget {
  const CornersPage({super.key, required this.photo, required this.corners, this.found});
  final String photo;
  final Corners corners;

  /// Where the paper was found, if it was.
  final Corners? found;

  static Route<Corners> route(String photo, Corners corners, {Corners? found}) => MaterialPageRoute(
    builder: (_) => CornersPage(photo: photo, corners: corners, found: found),
  );

  @override
  State<CornersPage> createState() => _CornersPageState();
}

class _CornersPageState extends State<CornersPage> {
  ui.Image? _photo;
  Object? _trouble;
  late Corners _corners = widget.corners;

  /// Which corners are being pulled: one, or the two of a side.
  List<int> _grip = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  Future<void> _open() async {
    setState(() => _trouble = null);
    try {
      final buffer = await ui.ImmutableBuffer.fromFilePath(File(widget.photo).absolute.path);
      final codec = await ui.instantiateImageCodecWithSize(
        buffer,
        getTargetSize: (w, h) {
          final scale = min(1.0, 2400 / max(w, h));
          return ui.TargetImageSize(width: (w * scale).round(), height: (h * scale).round());
        },
      );
      final photo = (await codec.getNextFrame()).image;
      codec.dispose();
      if (!mounted) return photo.dispose();
      setState(() => _photo = photo);
    } on Object catch (e) {
      if (mounted) setState(() => _trouble = e);
    }
  }

  @override
  void dispose() {
    _photo?.dispose();
    super.dispose();
  }

  void _grab(Offset at, Size size) {
    const reach = 44.0;
    final on = [for (final c in _corners) Offset(c.x * size.width, c.y * size.height)];
    var nearest = reach;
    var grip = const <int>[];
    for (var i = 0; i < 4; i++) {
      final next = (i + 1) % 4;
      // A corner wins over the side beside it.
      for (final (spot, which, more) in [
        (on[i], [i], 0.0),
        ((on[i] + on[next]) / 2, [i, next], 8.0),
      ]) {
        final away = (spot - at).distance + more;
        if (away < nearest) (nearest, grip) = (away, which);
      }
    }
    setState(() => _grip = grip);
  }

  void _pull(Offset by, Size size) {
    if (_grip.isEmpty) return;
    final next = [
      for (final (i, c) in _corners.indexed)
        _grip.contains(i)
            ? Point((c.x + by.dx / size.width).clamp(0.0, 1.0), (c.y + by.dy / size.height).clamp(0.0, 1.0))
            : c,
    ];
    if (isSheet(next)) setState(() => _corners = next);
  }

  void _done() => Navigator.pop(context, _corners);

  static List<String> get _names => [
    l10n.topLeftCorner,
    l10n.topRightCorner,
    l10n.bottomRightCorner,
    l10n.bottomLeftCorner,
  ];
  static final _ways = {
    LogicalKeyboardKey.arrowLeft: const Offset(-1, 0),
    LogicalKeyboardKey.arrowRight: const Offset(1, 0),
    LogicalKeyboardKey.arrowUp: const Offset(0, -1),
    LogicalKeyboardKey.arrowDown: const Offset(0, 1),
  };

  /// A corner by itself, for those who move it with the arrow keys.
  Widget _corner(int i, Size size) {
    const reach = 24.0;
    return Positioned(
      left: _corners[i].x * size.width - reach,
      top: _corners[i].y * size.height - reach,
      width: reach * 2,
      height: reach * 2,
      child: Focus(
        onFocusChange: (has) {
          final byKey = FocusManager.instance.highlightMode == FocusHighlightMode.traditional;
          setState(() => _grip = has && byKey ? [i] : const []);
        },
        onKeyEvent: (_, event) {
          final way = _ways[event.logicalKey];
          if (way == null || event is KeyUpEvent) return KeyEventResult.ignored;
          _pull(way * (HardwareKeyboard.instance.isShiftPressed ? 8 : 1), size);
          return KeyEventResult.handled;
        },
        child: Semantics(label: _names[i], hint: l10n.movesWithArrowKeys, child: const SizedBox.expand()),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.pop(context),
      if (_photo != null) const SingleActivator(LogicalKeyboardKey.enter): _done,
    },
    child: Focus(autofocus: true, child: _page(context)),
  );

  Widget _page(BuildContext context) {
    final photo = _photo, trouble = _trouble, window = MediaQuery.sizeOf(context);
    final isBeside = window.width > window.height;
    return Scaffold(
      backgroundColor: context.palette.desk,
      appBar: AppBar(
        leading: IconButton(
          tooltip: l10n.close,
          onPressed: () => Navigator.pop(context),
          icon: const Icon(Icons.close_rounded),
        ),
        title: Text(l10n.corners),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: Gap.m),
            child: FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
              onPressed: photo == null ? null : _done,
              child: Text(l10n.done),
            ),
          ),
        ],
      ),
      body: Flex(
        direction: isBeside ? Axis.horizontal : Axis.vertical,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) {
                if (trouble != null) {
                  return Notice(
                    icon: Icons.report_gmailerrorred_rounded,
                    title: l10n.thisPhotoCannotOpened,
                    body: explain(trouble),
                    actions: [FilledButton(onPressed: _open, child: Text(l10n.tryAgain))],
                  );
                }
                if (photo == null) return const Center(child: CircularProgressIndicator());
                const edge = Gap.xl;
                final size = applyBoxFit(
                  BoxFit.contain,
                  Size(photo.width.toDouble(), photo.height.toDouble()),
                  Size(box.maxWidth - edge * 2, box.maxHeight - edge * 2),
                ).destination;
                return Center(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onPanDown: (d) => _grab(d.localPosition - const Offset(edge, edge), size),
                    onPanUpdate: (d) => _pull(d.delta, size),
                    onPanEnd: (_) => setState(() => _grip = const []),
                    onPanCancel: () => setState(() => _grip = const []),
                    child: Padding(
                      padding: const EdgeInsets.all(edge),
                      child: Semantics(
                        label: l10n.thePhotoWithFrameAround,
                        image: true,
                        child: CustomPaint(
                          painter: _CornersPainter(
                            photo,
                            _corners,
                            _grip,
                            context.palette.roe,
                            beside: (box.maxWidth - size.width) / 2,
                          ),
                          child: SizedBox.fromSize(
                            size: size,
                            child: Stack(
                              clipBehavior: Clip.none,
                              children: [for (var i = 0; i < 4; i++) _corner(i, size)],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          _choices(context, isBeside ? Axis.vertical : Axis.horizontal),
        ],
      ),
    );
  }

  Widget _choices(BuildContext context, Axis axis) => Material(
    color: context.colors.surface,
    child: SafeArea(
      top: false,
      left: axis == Axis.horizontal,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Gap.l, vertical: Gap.s),
        child: Wrap(
          direction: axis,
          alignment: WrapAlignment.center,
          spacing: Gap.s,
          children: [
            if (widget.found case final found?)
              TextButton.icon(
                onPressed: _corners == found ? null : () => setState(() => _corners = found),
                icon: const Icon(Icons.document_scanner_outlined),
                label: Text(l10n.automatic),
              ),
            TextButton.icon(
              onPressed: _corners == wholePhoto ? null : () => setState(() => _corners = wholePhoto),
              icon: const Icon(Icons.crop_free_rounded),
              label: Text(l10n.wholePhoto),
            ),
          ],
        ),
      ),
    ),
  );
}

class _CornersPainter extends CustomPainter {
  const _CornersPainter(this.photo, this.corners, this.grip, this.color, {required this.beside});
  final ui.Image photo;
  final Corners corners;
  final List<int> grip;
  final Color color;

  /// How much room there is on each side of the photo.
  final double beside;

  @override
  void paint(Canvas canvas, Size size) {
    final whole = Offset.zero & size;
    final from = Rect.fromLTWH(0, 0, photo.width.toDouble(), photo.height.toDouble());
    final on = [for (final c in corners) Offset(c.x * size.width, c.y * size.height)];
    final sharp = Paint()..filterQuality = FilterQuality.medium;
    canvas.drawImageRect(photo, from, whole, sharp);
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeJoin = StrokeJoin.round;
    final sheet = Path()..addPolygon(on, true);
    canvas
      ..drawPath(
        Path.combine(PathOperation.difference, Path()..addRect(whole), sheet),
        Paint()..color = const Color(0x80101A1C),
      )
      ..drawPath(sheet, line);
    final white = Paint()..color = Colors.white;
    for (final (i, spot) in on.indexed) {
      final next = on[(i + 1) % 4], along = next - spot, middle = (spot + next) / 2;
      final half = along / max(1, along.distance) * 10;
      canvas
        ..drawLine(
          middle - half,
          middle + half,
          Paint()
            ..color = color
            ..strokeWidth = 7
            ..strokeCap = StrokeCap.round,
        )
        ..drawCircle(spot, 10, Paint()..color = color)
        ..drawCircle(spot, 7, white);
    }
    if (grip case [final only]) _drawGlass(canvas, size, on[only], from, line, sharp);
  }

  /// What lies under the finger, larger and out of its way.
  void _drawGlass(Canvas canvas, Size size, Offset spot, Rect from, Paint line, Paint sharp) {
    const zoom = 2.5;
    final radius = min(58.0, size.shortestSide * 0.3), isLeft = spot.dx < size.width / 2;
    // Beside the photo it covers nothing, if there is room.
    final middle = beside > radius * 2 + Gap.xl
        ? Offset(isLeft ? size.width + radius + Gap.xl : -radius - Gap.xl, spot.dy.clamp(radius, size.height - radius))
        : Offset(
            isLeft ? size.width - radius : radius,
            spot.dy < radius * 3 && size.height > radius * 5 ? size.height - radius : radius,
          );
    final glass = Path()..addOval(Rect.fromCircle(center: middle, radius: radius));
    canvas
      ..drawShadow(glass, Colors.black, 6, false)
      ..drawPath(glass, Paint()..color = const Color(0xFF101A1C))
      ..save()
      ..clipPath(glass)
      ..translate(middle.dx - spot.dx * zoom, middle.dy - spot.dy * zoom)
      ..scale(zoom)
      ..drawImageRect(photo, from, Offset.zero & size, sharp)
      ..drawPath(
        Path()..addPolygon([for (final c in corners) Offset(c.x * size.width, c.y * size.height)], true),
        Paint()
          ..color = line.color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2 / zoom,
      )
      ..restore()
      ..drawPath(
        glass,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3,
      );
  }

  @override
  bool shouldRepaint(_CornersPainter old) =>
      old.photo != photo || old.corners != corners || old.grip != grip || old.color != color || old.beside != beside;
}
