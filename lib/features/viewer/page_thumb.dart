import 'package:material_ui/material_ui.dart';

import '../../ui/feedback.dart';
import '../../ui/tokens.dart';
import 'viewer_model.dart';

/// The page number at the edge of the screen. Drag it to fly through the document; tap it to type a page.
class PageThumb extends StatefulWidget {
  const PageThumb({super.key, required this.top, required this.bottom});
  final double top, bottom;

  @override
  State<PageThumb> createState() => _PageThumbState();
}

class _PageThumbState extends State<PageThumb> {
  static const _height = 48.0;
  double? _drag;

  @override
  Widget build(BuildContext context) {
    final viewer = context.viewer, count = viewer.session.pageCount;
    if (count < 2) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, box) {
        final travel = box.maxHeight - widget.top - widget.bottom - _height;
        if (travel < 40) return const SizedBox.shrink();
        final at = (_drag ?? (viewer.page - 1) / (count - 1)).clamp(0.0, 1.0);
        final shown = _drag == null ? viewer.page : (at * (count - 1)).round() + 1;
        return Stack(
          children: [
            AnimatedPositioned(
              duration: _drag == null && !MediaQuery.disableAnimationsOf(context) ? Motion.quick : Duration.zero,
              curve: Motion.curve,
              right: 0,
              top: widget.top + travel * at,
              height: _height,
              child: Semantics(
                slider: true,
                label: 'Page',
                value: '$shown of $count',
                increasedValue: shown < count ? '${shown + 1} of $count' : null,
                decreasedValue: shown > 1 ? '${shown - 1} of $count' : null,
                onIncrease: shown < count ? () => viewer.goTo(shown + 1) : null,
                onDecrease: shown > 1 ? () => viewer.goTo(shown - 1) : null,
                excludeSemantics: true,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => askPage(context, viewer),
                  onVerticalDragStart: (_) => setState(() => _drag = at),
                  onVerticalDragUpdate: (d) {
                    setState(() => _drag = (_drag! + d.delta.dy / travel).clamp(0.0, 1.0));
                    final target = (_drag! * (count - 1)).round() + 1;
                    if (target != viewer.page) viewer.pdf.goToPage(pageNumber: target, duration: Duration.zero);
                  },
                  onVerticalDragEnd: (_) => setState(() => _drag = null),
                  onVerticalDragCancel: () => setState(() => _drag = null),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(Gap.m, Gap.s, 0, Gap.s),
                    child: Container(
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(horizontal: Gap.m),
                      decoration: BoxDecoration(
                        color: _drag == null ? context.palette.raised : context.colors.primary,
                        border: Border.all(color: _drag == null ? context.palette.hairline : context.colors.primary),
                        borderRadius: const BorderRadius.horizontal(left: Radius.circular(Corner.l)),
                      ),
                      child: Text(
                        '$shown / $count',
                        style: context.text.labelMedium!.copyWith(
                          color: _drag == null ? context.colors.onSurface : context.colors.onPrimary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Asks for a page number and goes there.
Future<void> askPage(BuildContext context, ViewerModel viewer) async {
  final typed = await askText(
    context,
    title: 'Go to page',
    hint: '1 to ${viewer.session.pageCount}',
    action: 'Go',
    keyboard: TextInputType.number,
  );
  final number = int.tryParse(typed?.trim() ?? '');
  if (number != null) {
    viewer.goTo(number);
  } else if (typed != null && context.mounted) {
    say(context, 'Type a page number from 1 to ${viewer.session.pageCount}.');
  }
}
