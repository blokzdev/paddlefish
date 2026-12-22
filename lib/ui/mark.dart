import 'package:material_ui/material_ui.dart';

import 'tokens.dart';

/// The Paddlefish mark, drawn from the same shape as `tool/brand/mark.svg`.
class PaddlefishMark extends StatelessWidget {
  const PaddlefishMark({super.key, this.size = 32});
  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: CustomPaint(size: Size.square(size), painter: _MarkPainter(context.palette.river, context.palette.roe)),
  );
}

class _MarkPainter extends CustomPainter {
  const _MarkPainter(this.back, this.belly);
  final Color back, belly;

  static final _half = Path()
    ..moveTo(230, 0)
    ..cubicTo(96, 30, 76, 102, -16, 102)
    ..cubicTo(-74, 102, -106, 66, -122, 38)
    ..cubicTo(-142, 66, -172, 98, -220, 116)
    ..cubicTo(-218, 66, -204, 26, -170, 0)
    ..close();

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..translate(size.width / 2, size.height / 2)
      ..scale(size.width / 420)
      ..translate(4, -4)
      ..rotate(-0.733)
      ..drawPath(_half, Paint()..color = belly)
      ..scale(1, -1)
      ..drawPath(_half, Paint()..color = back);
  }

  @override
  bool shouldRepaint(_MarkPainter old) => back != old.back || belly != old.belly;
}
