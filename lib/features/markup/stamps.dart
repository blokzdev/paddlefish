import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../ui/feedback.dart';
import '../../ui/tokens.dart';

class Stamp {
  const Stamp(this.words, this.color);
  final String words;
  final int color;
}

const _green = 0x1F7A4D, _red = 0xC4321F, _blue = 0x1D5FBF;
const _stamps = [
  Stamp('Approved', _green),
  Stamp('Rejected', _red),
  Stamp('Draft', _blue),
  Stamp('Final', _green),
  Stamp('Confidential', _red),
  Stamp('Urgent', _red),
  Stamp('Reviewed', _blue),
  Stamp('Paid', _green),
  Stamp('Copy', _blue),
  Stamp('Void', _red),
];

/// Lets the reader pick a stamp or write their own.
Future<Stamp?> pickStamp(BuildContext context) async {
  final picked = await showModalBottomSheet<Stamp>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (context) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.xl),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Stamp', style: context.text.titleLarge),
            const SizedBox(height: Gap.l),
            Wrap(
              spacing: Gap.m,
              runSpacing: Gap.m,
              children: [
                for (final s in _stamps)
                  Material(
                    // Stamps land on paper, so show them on paper.
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(Corner.s),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(Corner.s),
                      onTap: () => Navigator.pop(context, s),
                      child: Padding(
                        padding: const EdgeInsets.all(Gap.s),
                        child: Semantics(
                          button: true,
                          label: s.words,
                          child: CustomPaint(painter: _StampPainter(s), size: Size(_StampPainter.widthOf(s, 32), 32)),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: Gap.l),
            TextButton.icon(
              onPressed: () => Navigator.pop(context, const Stamp('', _blue)),
              icon: const Icon(Icons.edit_outlined),
              label: const Text('Write your own'),
            ),
          ],
        ),
      ),
    ),
  );
  if (picked == null || picked.words.isNotEmpty || !context.mounted) return picked;
  final words = await askText(context, title: 'Your stamp', action: 'Use', hint: 'Received');
  return words == null || words.trim().isEmpty ? null : Stamp(words.trim(), _blue);
}

/// Draws [stamp] as a see-through PNG, sharp enough to print.
Future<({Uint8List bytes, Size size})> drawStamp(Stamp stamp) async {
  const height = 240.0;
  final size = Size(_StampPainter.widthOf(stamp, height), height);
  final recorder = ui.PictureRecorder();
  _StampPainter(stamp).paint(Canvas(recorder), size);
  final picture = recorder.endRecording();
  final image = await picture.toImage(size.width.round(), size.height.round());
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  picture.dispose();
  image.dispose();
  return (bytes: png!.buffer.asUint8List(), size: size);
}

class _StampPainter extends CustomPainter {
  const _StampPainter(this.stamp);
  final Stamp stamp;

  static TextPainter _words(Stamp s, double height) => TextPainter(
    text: TextSpan(
      text: s.words.toUpperCase(),
      style: TextStyle(
        fontFamily: 'Bricolage Grotesque',
        fontWeight: FontWeight.w700,
        fontSize: height * 0.5,
        letterSpacing: height * 0.03,
        height: 1,
        color: Color(0xFF000000 | s.color),
      ),
    ),
    textDirection: TextDirection.ltr,
    maxLines: 1,
  )..layout();

  static double widthOf(Stamp s, double height) {
    final words = _words(s, height), width = words.width + height * 0.7;
    words.dispose();
    return width;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final h = size.height, color = Color(0xFF000000 | stamp.color);
    final box = RRect.fromRectAndRadius((Offset.zero & size).deflate(h * 0.05), Radius.circular(h * 0.2));
    canvas
      ..drawRRect(box, Paint()..color = color.withValues(alpha: 0.10))
      ..drawRRect(
        box,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = h * 0.07,
      );
    _words(stamp, h)
      ..paint(canvas, Offset(h * 0.35, h * 0.24))
      ..dispose();
  }

  @override
  bool shouldRepaint(_StampPainter old) => old.stamp != stamp;
}
