import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../ui/feedback.dart';
import '../../ui/tokens.dart';
import 'page_moves.dart';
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
  Look? _from;

  void _drop() {
    if (_from case final from?) context.viewer.moves.leftFrom(from);
    setState(() => _drag = _from = null);
  }

  @override
  Widget build(BuildContext context) {
    final viewer = context.viewer, count = viewer.session.pageCount;
    if (count < 2) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, box) {
        final travel = box.maxHeight - widget.top - widget.bottom - _height;
        if (travel < 40) return const SizedBox.shrink();
        final at = (_drag ?? (viewer.page - 1) / (count - 1)).clamp(0.0, 1.0);
        final pages = viewer.moves.pair(_drag == null ? viewer.page : (at * (count - 1)).round() + 1);
        final first = pages.first, last = pages.last;
        final shown = first == last ? '$first' : '$first–$last';
        return Stack(
          children: [
            AnimatedPositioned(
              duration: _drag == null && !MediaQuery.disableAnimationsOf(context) ? Motion.quick : Duration.zero,
              curve: Motion.curve,
              right: 0,
              top: widget.top + travel * at,
              height: _height,
              child: Semantics(
                container: true,
                slider: true,
                label: l10n.page,
                value: l10n.nOf(shown, count),
                increasedValue: last < count ? l10n.nOf('${last + 1}', count) : null,
                decreasedValue: first > 1 ? l10n.nOf('${first - 1}', count) : null,
                onIncrease: last < count ? () => viewer.moves.step(1) : null,
                onDecrease: first > 1 ? () => viewer.moves.step(-1) : null,
                onTap: () => askPage(context, viewer),
                onTapHint: l10n.hintGoToPage,
                excludeSemantics: true,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => askPage(context, viewer),
                  onVerticalDragStart: (_) => setState(() {
                    _drag = at;
                    _from = viewer.moves.look();
                  }),
                  onVerticalDragUpdate: (d) {
                    setState(() => _drag = (_drag! + d.delta.dy / travel).clamp(0.0, 1.0));
                    final target = (_drag! * (count - 1)).round() + 1;
                    if (target != viewer.page) viewer.moves.goTo(target, duration: Duration.zero);
                  },
                  onVerticalDragEnd: (_) => _drop(),
                  onVerticalDragCancel: _drop,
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
  final count = viewer.session.pageCount;
  int? read(String typed) => switch (int.tryParse(typed.trim())) {
    final n? when n >= 1 && n <= count => n,
    _ => null,
  };
  final typed = await askText(
    context,
    title: l10n.goToPage,
    hint: '1 to $count',
    action: l10n.go,
    keyboard: TextInputType.number,
    check: (typed) => read(typed) == null ? l10n.enterFromTo(count) : null,
  );
  if (typed != null) viewer.moves.jump(() => viewer.moves.goTo(read(typed)!));
}
