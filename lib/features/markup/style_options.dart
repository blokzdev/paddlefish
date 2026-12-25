import 'package:material_ui/material_ui.dart';

import '../../engine/engine.dart';
import '../../l10n/l10n.dart';
import '../../ui/dock.dart';
import '../../ui/feedback.dart';
import '../../ui/keys.dart';
import '../../ui/labeled_slider.dart';
import '../../ui/tokens.dart';
import 'markup_model.dart';
import 'tools.dart';

/// Colour, thickness and the like for whatever is in hand. Shows only what that thing uses. A tool that comes in several
/// kinds starts with those and its colors; the rest is behind a button.
class StyleOptions extends StatelessWidget {
  const StyleOptions({super.key, required this.model});
  final MarkupModel model;

  @override
  Widget build(BuildContext context) {
    final type = model.styledType, style = model.style, tool = model.tool;
    final picked = model.selected, tick = picked == null ? null : MarkupModel.tickIn(picked);
    final kind = tick ?? tool, variants = model.typing == null && kind != null ? kind.group.tools : const <MarkTool>[];
    final pale = type == MarkupType.highlight || type == MarkupType.marker || type == MarkupType.note;
    final hasMore = variants.length > 1 && type != null && type.hasStroke && kind?.group != ToolGroup.ticks;
    final sliders = type != null && type.hasStroke && kind?.group != ToolGroup.ticks && (!hasMore || model.isAdjusting);
    final kinds = [
      if (variants.length > 1)
        for (final t in variants)
          DockButton(
            icon: t.icon,
            label: t.label,
            selected: t == kind,
            onPressed: () => t == kind
                ? null
                : tick == null
                ? model.take(t)
                : model.turnTick(picked!, t),
          ),
      if (hasMore) ...[
        const DockDivider(),
        DockButton(
          icon: Icons.tune_rounded,
          label: l10n.adjust,
          selected: model.isAdjusting,
          onPressed: model.toggleAdjusting,
        ),
      ],
    ];
    // On a phone on its side they lie side by side, so that they don't cover half the page.
    final isLow = context.isLow, isTogether = isLow && kinds.isNotEmpty && type != null && type != MarkupType.text;
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: isLow ? 580 : 420),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Gap.xs),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (kinds.isNotEmpty && !isTogether) OptionRow(kinds),
            if (type != null && style != null) ...[
              if (type == MarkupType.text) ..._textRows(context, style),
              OptionRow([
                if (isTogether) ...[...kinds, const DockDivider()],
                for (final c in pale ? highlighterColors : (type == MarkupType.signature ? signatureInks : inkColors))
                  InkSwatch(
                    color: c,
                    selected: c == style.color,
                    onTap: () => model.restyle(style.copyWith(color: c)),
                  ),
              ]),
              if (sliders)
                Flex(
                  direction: isLow ? Axis.horizontal : Axis.vertical,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final slider in [
                      _slider(
                        label: l10n.thickness,
                        value: style.width,
                        min: type == MarkupType.marker ? 6 : 0.5,
                        max: type == MarkupType.marker ? 36 : 12,
                        show: (v) => '${v.toStringAsFixed(v < 10 ? 1 : 0)} pt',
                        onDone: (v) => model.restyle(style.copyWith(width: v)),
                      ),
                      _slider(
                        label: l10n.opacity,
                        value: style.opacity,
                        min: 0.1,
                        max: 1,
                        show: (v) => '${(v * 100).round()}%',
                        onDone: (v) => model.restyle(style.copyWith(opacity: v)),
                      ),
                    ])
                      isLow ? Expanded(child: slider) : slider,
                  ],
                ),
              if (type.isShape && sliders)
                SizedBox(
                  height: 48,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: Gap.l),
                    child: MergeSemantics(
                      child: Row(
                        children: [
                          Expanded(child: Text(l10n.fillColor, style: context.text.bodyMedium)),
                          Switch(
                            value: style.filled,
                            onChanged: (v) => model.restyle(style.copyWith(filled: v)),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  /// Only touches the document once, when let go.
  Widget _slider({
    required String label,
    required double value,
    required double min,
    required double max,
    required String Function(double) show,
    required ValueChanged<double> onDone,
  }) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: Gap.l),
    child: LabeledSlider(label: label, value: value, min: min, max: max, show: show, onDone: onDone),
  );

  List<Widget> _textRows(BuildContext context, ToolStyle style) => [
    OptionRow([
      for (final (font, label) in [
        (MarkupFont.sans, 'Sans'),
        (MarkupFont.serif, 'Serif'),
        (MarkupFont.hand, l10n.hand),
      ])
        OptionPill(
          selected: style.font == font,
          label: label,
          onTap: () => model.restyle(style.copyWith(font: font)),
          child: Text(
            label,
            style: TextStyle(
              fontFamily: switch (font) {
                MarkupFont.sans => 'Noto Sans',
                MarkupFont.serif => 'Noto Serif',
                MarkupFont.hand => 'Caveat',
              },
              fontSize: font == MarkupFont.hand ? 20 : 15,
              color: context.colors.onSurface,
            ),
          ),
        ),
      const DockDivider(),
      SizeStepper(
        size: style.fontSize,
        onChanged: (size) => model.restyle(style.copyWith(fontSize: size)),
      ),
      IconButton(
        tooltip: switch (style.align) {
          MarkupAlign.left => l10n.alignedLeft,
          MarkupAlign.center => l10n.centered,
          MarkupAlign.right => l10n.alignedRight,
        },
        onPressed: () => model.restyle(
          style.copyWith(align: MarkupAlign.values[(style.align.index + 1) % MarkupAlign.values.length]),
        ),
        icon: Icon(switch (style.align) {
          MarkupAlign.left => Icons.format_align_left_rounded,
          MarkupAlign.center => Icons.format_align_center_rounded,
          MarkupAlign.right => Icons.format_align_right_rounded,
        }),
      ),
    ]),
  ];
}

/// Makes text smaller or larger, in the steps people know. A tap on the size itself takes any other.
class SizeStepper extends StatelessWidget {
  const SizeStepper({super.key, required this.size, this.was, required this.onChanged});
  final double size;

  /// The size to start with, which is one of the steps too, so there is a way back to it.
  final double? was;
  final ValueChanged<double> onChanged;

  static const _sizes = [
    ...[6.0, 7.0, 8.0, 9.0, 10.0, 11.0, 12.0, 13.0, 14.0, 16.0, 18.0, 20.0, 22.0, 24.0, 28.0, 32.0, 36.0, 40.0, 48.0],
    ...[56.0, 64.0, 72.0, 96.0],
  ];

  static String _show(double size) => (size * 2).round() % 2 == 0 ? '${size.round()}' : size.toStringAsFixed(1);

  static double? _read(String typed) {
    final size = double.tryParse(typed.trim().replaceAll(',', '.'));
    return size != null && size >= 4 && size <= 200 ? size : null;
  }

  Future<void> _ask(BuildContext context) async {
    final typed = await askText(
      context,
      title: l10n.textSize,
      action: l10n.setSize,
      initial: _show(size),
      keyboard: const TextInputType.numberWithOptions(decimal: true),
      check: (typed) => _read(typed) == null ? l10n.textSizeRange : null,
    );
    if (typed != null) onChanged(_read(typed)!);
  }

  @override
  Widget build(BuildContext context) {
    // Documents have sizes such as 11.96, which is 12 to anyone looking.
    final sizes = [
      for (final s in _sizes)
        if (was == null || (s - was!).abs() > 0.5) s,
      ?was,
    ]..sort();
    final smaller = sizes.where((s) => s < size - 0.3).lastOrNull;
    final larger = sizes.where((s) => s > size + 0.3).firstOrNull;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: l10n.smallerText,
          onPressed: smaller == null ? null : () => onChanged(smaller),
          icon: const Icon(Icons.text_decrease_rounded),
        ),
        Semantics(
          button: true,
          label: l10n.textSizeIs(_show(size)),
          excludeSemantics: true,
          onTap: () => _ask(context),
          child: InkWell(
            onTap: () => _ask(context),
            borderRadius: BorderRadius.circular(Corner.s),
            child: Container(
              constraints: const BoxConstraints(minWidth: 40, minHeight: 48),
              alignment: Alignment.center,
              child: Text(_show(size), style: context.text.labelLarge),
            ),
          ),
        ),
        IconButton(
          tooltip: l10n.largerText,
          onPressed: larger == null ? null : () => onChanged(larger),
          icon: const Icon(Icons.text_increase_rounded),
        ),
      ],
    );
  }
}

/// Choices side by side, that scroll when there are more than fit.
class OptionRow extends StatelessWidget {
  const OptionRow(this.children, {super.key});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => FadingEdges(
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: Gap.s),
      child: Row(mainAxisSize: MainAxisSize.min, children: children),
    ),
  );
}

class OptionPill extends StatelessWidget {
  const OptionPill({super.key, required this.selected, required this.label, required this.onTap, required this.child});
  final bool selected;
  final String label;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    label: label,
    excludeSemantics: true,
    onTap: onTap,
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(Corner.m),
      child: Container(
        height: 48,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: Gap.m),
        decoration: BoxDecoration(
          color: selected ? context.colors.primaryContainer : null,
          borderRadius: BorderRadius.circular(Corner.m),
        ),
        child: child,
      ),
    ),
  );
}

class InkSwatch extends StatelessWidget {
  const InkSwatch({super.key, required this.color, required this.selected, required this.onTap});
  final int color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    label: colorName(color),
    child: InkResponse(
      onTap: onTap,
      radius: 24,
      child: SizedBox.square(
        dimension: 48,
        child: Center(
          // A ring with a gap shows around every color, including ones close to its own.
          child: Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: selected ? context.colors.onSurface : Colors.transparent, width: 2),
            ),
            child: Container(
              width: 26,
              height: 26,
              decoration: BoxDecoration(
                color: Color(0xFF000000 | color),
                shape: BoxShape.circle,
                // Black ink has to show on a dark sheet, and white on a light one.
                border: Border.all(
                  color: context.isDark ? context.palette.quiet : context.palette.quiet.withValues(alpha: 0.5),
                  width: context.isDark ? 1.5 : 1,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// What to do with the tool in hand. Its options are one tap away.
class ToolHint extends StatelessWidget {
  const ToolHint({super.key, required this.model, required this.tool});
  final MarkupModel model;
  final MarkTool tool;

  @override
  Widget build(BuildContext context) => OptionRow([
    if (tool.group == ToolGroup.ticks)
      for (final t in tool.group.tools)
        DockButton(icon: t.icon, label: t.label, selected: t == tool, onPressed: () => model.take(t, quietly: true))
    else
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: Gap.s),
        child: SizedBox(
          height: 48,
          child: Center(
            child: Text(switch (tool) {
              MarkTool.date => l10n.placeDate(way),
              MarkTool.note => l10n.placeComment(way),
              _ => l10n.placeText(way),
            }, style: context.text.bodyMedium),
          ),
        ),
      ),
    const DockDivider(),
    DockButton(icon: Icons.palette_outlined, label: l10n.style, onPressed: model.showOptions),
  ]);
}
