import 'package:flutter/semantics.dart' show SemanticsProperties;
import 'package:material_ui/material_ui.dart';

import '../../engine/engine.dart';
import '../../l10n/l10n.dart';
import '../../ui/tokens.dart';
import '../viewer/page_spot.dart';
import '../viewer/viewer_model.dart';
import 'edit_model.dart';
import 'part_frames.dart';
import 'type_over.dart';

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
      final screen = Offset.zero & pdf.viewSize, typing = model.typing;
      final typingSpot = typing == null ? null : PageSpot.of(pdf, typing.page);
      return Stack(
        clipBehavior: Clip.hardEdge,
        fit: StackFit.expand,
        children: [
          if (typing == null && !model.isPlacing)
            for (var n = 1; n <= pdf.pages.length; n++)
              if (PageSpot.of(pdf, n) case final spot? when spot.rect.overlaps(screen))
                if (model.partsOn(n) case final parts?)
                  CustomPaint(painter: _Outlines(spot, parts, context.palette.river, model.pick)),
          if (typingSpot != null && typing!.block != null) CoveredText(typing: typing, spot: typingSpot),
          PartFrames(viewer: viewer),
          if (typingSpot != null) TypeOver(key: ObjectKey(typing), viewer: viewer, typing: typing!, spot: typingSpot),
        ],
      );
    },
  );
}

/// A line around everything on a page that a tap can pick. Painted in one go, as a page may hold hundreds.
class _Outlines extends CustomPainter {
  _Outlines(this.spot, this.parts, this.color, this.pick);
  final PageSpot spot;
  final PageParts parts;
  final Color color;
  final void Function(EditPart) pick;

  @override
  void paint(Canvas canvas, Size size) {
    Paint pen(Color color, double width) => Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = width;
    // The light edge keeps the line in sight on dark paper and pictures.
    final edge = pen(Colors.white.withValues(alpha: 0.6), 2.5), line = pen(color.withValues(alpha: 0.7), 1);
    canvas.clipRect(Offset.zero & size);
    final pictures = parts.pictures.where((p) => !EditModel.isPaper(spot, p));
    for (final r in parts.texts.map((t) => t.rect).followedBy(pictures.map((p) => p.rect))) {
      final box = spot.box(r).inflate(2);
      if (!box.overlaps(Offset.zero & size)) continue;
      final frame = RRect.fromRectAndRadius(box, const Radius.circular(2));
      canvas
        ..drawRRect(frame, edge)
        ..drawRRect(frame, line);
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
      for (final t in parts.texts) ?describe(t.rect, l10n.textReads(t.text), EditPart(spot.number, text: t)),
      for (final p in parts.pictures) ?describe(p.rect, l10n.picture, EditPart(spot.number, picture: p)),
    ];
  };

  @override
  bool shouldRepaint(_Outlines old) => old.spot.rect != spot.rect || old.parts != parts || old.color != color;
}
