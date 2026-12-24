import 'package:material_ui/material_ui.dart';

import 'tokens.dart';

/// A slider with its name before it and its value after it, with room for both at any text size.
///
/// What it changes follows the finger when there is an [onChanged]. [onDone] gets the value once, when let go.
class LabeledSlider extends StatefulWidget {
  const LabeledSlider({
    super.key,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.show,
    this.onChanged,
    this.onDone,
  });

  final String label;
  final double value, min, max;
  final String Function(double value) show;
  final ValueChanged<double>? onChanged, onDone;

  @override
  State<LabeledSlider> createState() => _LabeledSliderState();
}

class _LabeledSliderState extends State<LabeledSlider> {
  double? _live;

  @override
  Widget build(BuildContext context) {
    final value = (_live ?? widget.value).clamp(widget.min, widget.max);
    final scale = MediaQuery.textScalerOf(context);
    return Row(
      children: [
        ConstrainedBox(
          constraints: BoxConstraints(minWidth: scale.scale(72)),
          child: ExcludeSemantics(child: Text(widget.label, style: context.text.bodyMedium)),
        ),
        Expanded(
          child: Slider(
            value: value,
            min: widget.min,
            max: widget.max,
            label: widget.label,
            semanticFormatterCallback: widget.show,
            onChanged: (v) {
              setState(() => _live = v);
              widget.onChanged?.call(v);
            },
            onChangeEnd: (v) {
              widget.onDone?.call(v);
              setState(() => _live = null);
            },
          ),
        ),
        SizedBox(
          width: scale.scale(44),
          child: ExcludeSemantics(
            child: Text(
              widget.show(value),
              textAlign: TextAlign.end,
              maxLines: 1,
              softWrap: false,
              style: context.text.labelMedium,
            ),
          ),
        ),
      ],
    );
  }
}
