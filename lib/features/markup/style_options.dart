import 'package:material_ui/material_ui.dart';

import '../../engine/engine.dart';
import '../../ui/dock.dart';
import '../../ui/tokens.dart';
import 'markup_model.dart';
import 'tools.dart';

/// Colour, thickness and the like for whatever is in hand. Shows only what that thing uses.
class StyleOptions extends StatelessWidget {
  const StyleOptions({super.key, required this.model});
  final MarkupModel model;

  @override
  Widget build(BuildContext context) {
    final type = model.styledType, style = model.style, tool = model.tool;
    final variants = model.typing == null && model.selected == null && tool != null ? tool.group.tools : const [];
    final pale = type == MarkupType.highlight || type == MarkupType.marker || type == MarkupType.note;
    final sliders = type != null && type.hasStroke && tool?.group != ToolGroup.ticks;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Gap.xs),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (variants.length > 1)
              OptionRow([
                for (final t in variants)
                  DockButton(
                    icon: t.icon,
                    label: t.label,
                    selected: t == tool,
                    onPressed: () => t == tool ? null : model.take(t),
                  ),
              ]),
            if (type != null && style != null) ...[
              if (type == MarkupType.text) ..._textRows(context, style),
              OptionRow([
                for (final c in pale ? highlighterColors : inkColors)
                  InkSwatch(
                    color: c,
                    selected: c == style.color,
                    onTap: () => model.restyle(style.copyWith(color: c)),
                  ),
              ]),
              if (sliders)
                _Slider(
                  label: 'Thickness',
                  value: style.width,
                  min: type == MarkupType.marker ? 6 : 0.5,
                  max: type == MarkupType.marker ? 36 : 12,
                  show: '${style.width.toStringAsFixed(style.width < 10 ? 1 : 0)} pt',
                  onChanged: (v) => model.restyle(style.copyWith(width: v)),
                ),
              if (sliders)
                _Slider(
                  label: 'Opacity',
                  value: style.opacity,
                  min: 0.1,
                  max: 1,
                  show: '${(style.opacity * 100).round()}%',
                  onChanged: (v) => model.restyle(style.copyWith(opacity: v)),
                ),
              if (type.isShape)
                SizedBox(
                  height: 48,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: Gap.l),
                    child: Row(
                      children: [
                        Expanded(child: Text('Fill', style: context.text.bodyMedium)),
                        Switch(
                          value: style.filled,
                          onChanged: (v) => model.restyle(style.copyWith(filled: v)),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _textRows(BuildContext context, ToolStyle style) => [
    OptionRow([
      for (final (font, label) in const [
        (MarkupFont.sans, 'Sans'),
        (MarkupFont.serif, 'Serif'),
        (MarkupFont.hand, 'Hand'),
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
          MarkupAlign.left => 'Aligned left',
          MarkupAlign.center => 'Centered',
          MarkupAlign.right => 'Aligned right',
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

/// Makes text smaller or larger, in the steps people know.
class SizeStepper extends StatelessWidget {
  const SizeStepper({super.key, required this.size, required this.onChanged});
  final double size;
  final ValueChanged<double> onChanged;

  static const _sizes = [6.0, 8.0, 9.0, 10.0, 11.0, 12.0, 14.0, 16.0, 18.0, 20.0, 24.0, 28.0, 36.0, 48.0, 64.0, 96.0];

  @override
  Widget build(BuildContext context) {
    // Documents have sizes such as 11.96, which is 12 to anyone looking.
    final smaller = _sizes.where((s) => s < size - 0.3).lastOrNull;
    final larger = _sizes.where((s) => s > size + 0.3).firstOrNull;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: 'Smaller text',
          onPressed: smaller == null ? null : () => onChanged(smaller),
          icon: const Icon(Icons.text_decrease_rounded),
        ),
        SizedBox(
          width: 28,
          child: Text('${size.round()}', textAlign: TextAlign.center, style: context.text.labelLarge),
        ),
        IconButton(
          tooltip: 'Larger text',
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
  Widget build(BuildContext context) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    padding: const EdgeInsets.symmetric(horizontal: Gap.s),
    child: Row(mainAxisSize: MainAxisSize.min, children: children),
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
        dimension: 44,
        child: Center(
          child: AnimatedContainer(
            duration: Motion.quick,
            width: selected ? 34 : 26,
            height: selected ? 34 : 26,
            decoration: BoxDecoration(
              color: Color(0xFF000000 | color),
              shape: BoxShape.circle,
              border: Border.all(
                color: selected ? context.palette.roe : context.palette.hairline,
                width: selected ? 3 : 1,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Changes the picture as it slides, but only touches the document once, when let go.
class _Slider extends StatefulWidget {
  const _Slider({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.show,
    required this.onChanged,
  });
  final String label, show;
  final double value, min, max;
  final ValueChanged<double> onChanged;

  @override
  State<_Slider> createState() => _SliderState();
}

class _SliderState extends State<_Slider> {
  double? _live;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: Gap.l, right: Gap.l),
    child: Row(
      children: [
        SizedBox(width: 72, child: Text(widget.label, style: context.text.bodyMedium)),
        Expanded(
          child: Slider(
            value: (_live ?? widget.value).clamp(widget.min, widget.max),
            min: widget.min,
            max: widget.max,
            label: widget.label,
            onChanged: (v) => setState(() => _live = v),
            onChangeEnd: (v) {
              widget.onChanged(v);
              setState(() => _live = null);
            },
          ),
        ),
        SizedBox(
          width: 48,
          child: Text(widget.show, textAlign: TextAlign.end, style: context.text.labelMedium),
        ),
      ],
    ),
  );
}
