import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../ui/tokens.dart';
import '../viewer/page_spot.dart';
import '../viewer/page_touch.dart';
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
        final screen = Offset.zero & pdf.viewSize, draft = model.draft.value;
        return Stack(
          clipBehavior: Clip.hardEdge,
          fit: StackFit.expand,
          children: [
            for (final s in model.spots)
              for (final (i, box) in s.boxes.indexed)
                if (PageSpot.of(pdf, s.page)?.box(box) case final r? when r.overlaps(screen))
                  Positioned.fromRect(
                    rect: r,
                    child: Semantics(
                      button: true,
                      label: i > 0 ? null : 'Marked for redaction${s.words.isEmpty ? '' : ': ${s.words}'}',
                      onTapHint: active ? 'take the box off' : 'review',
                      onTap: () => active ? model.remove(s) : viewer.enter(ViewerMode.redact),
                      child: const _Box(),
                    ),
                  ),
            if (draft != null)
              for (final box in draft.boxes)
                if (PageSpot.of(pdf, draft.page)?.box(box) case final r?)
                  Positioned.fromRect(rect: r, child: const _Box()),
            if (active)
              PageTouch(
                pdf: pdf,
                cursor: model.tool == RedactTool.text ? SystemMouseCursors.text : SystemMouseCursors.precise,
                onStart: (s) => unawaited(model.loadText(s.spot.number)),
                onMove: (s) => s.travelled > 6 ? model.drag(s.spot, s.from, s.at) : null,
                onCancel: () => model.draft.value = null,
                onEnd: (s) {
                  if (s.travelled > 6) return unawaited(model.drop(s.spot, s.from, s.at));
                  model.draft.value = null;
                  if (model.spotAt(s.at) case final spot?) model.remove(spot);
                },
              ),
          ],
        );
      },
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
