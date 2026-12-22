import 'package:material_ui/material_ui.dart';

import '../../engine/engine.dart';
import '../../ui/dock.dart';
import '../../ui/tokens.dart';
import '../markup/style_options.dart';
import '../markup/tools.dart';
import '../viewer/viewer_model.dart';
import 'form_layer.dart';
import 'signature_sheet.dart';

/// The dock while filling in: tools for any page, or the way through a form's fields.
class FillDock extends StatelessWidget {
  const FillDock({super.key});

  static const _groups = [ToolGroup.text, ToolGroup.ticks, ToolGroup.date];

  @override
  Widget build(BuildContext context) {
    final viewer = context.viewer, form = viewer.form, model = viewer.markup;
    if (form.current case final field?) return _fieldDock(context, viewer, field);
    final tool = model.tool;
    return Dock(
      id: 'fill',
      above: model.options && tool != null ? StyleOptions(model: model) : null,
      children: [
        DockButton(
          icon: Icons.close_rounded,
          label: 'Close tools',
          compact: true,
          onPressed: () => viewer.enter(ViewerMode.read),
        ),
        const DockDivider(),
        if (form.hasFields)
          DockButton(icon: Icons.checklist_rounded, label: 'Fields', onPressed: () => _step(viewer, 1)),
        DockButton(icon: Icons.gesture_rounded, label: 'Sign', onPressed: () => sign(context, viewer)),
        for (final group in _groups)
          Builder(
            builder: (context) {
              final shown = model.lastIn(group), on = tool?.group == group;
              return DockButton(
                icon: shown.icon,
                label: shown.label,
                selected: on,
                tint: Color(0xFF000000 | model.styleOf(shown).color),
                onPressed: () => model.take(on ? tool : shown),
              );
            },
          ),
      ],
    );
  }

  void _step(ViewerModel viewer, int by) {
    viewer.markup.take(null);
    viewer.form.step(by);
  }

  Widget _fieldDock(BuildContext context, ViewerModel viewer, PdfField field) {
    final (at, of) = viewer.form.progress ?? (0, 0);
    final (icon, label) = switch (field.type) {
      FieldType.checkbox when field.checked => (Icons.check_box_outline_blank_rounded, 'Untick'),
      FieldType.checkbox => (Icons.check_box_rounded, 'Tick'),
      FieldType.radio => (Icons.radio_button_checked_rounded, 'Choose'),
      FieldType.dropdown || FieldType.list => (Icons.arrow_drop_down_circle_outlined, 'Choose'),
      FieldType.signature => (Icons.gesture_rounded, 'Sign'),
      _ => (null, ''),
    };
    return Dock(
      id: 'field',
      children: [
        DockButton(icon: Icons.keyboard_arrow_up_rounded, label: 'Previous', onPressed: () => _step(viewer, -1)),
        DockButton(icon: Icons.keyboard_arrow_down_rounded, label: 'Next', onPressed: () => _step(viewer, 1)),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Gap.s),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 120),
                child: Text(field.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: context.text.labelLarge),
              ),
              Text('$at of $of', style: context.text.bodySmall),
            ],
          ),
        ),
        if (icon != null)
          DockButton(
            icon: icon,
            label: label,
            onPressed: field.type == FieldType.checkbox || field.type == FieldType.radio
                // Stay on the field, so stepping carries on from here.
                ? () => viewer.form.toggle(field)
                : () => useField(context, viewer, field),
          ),
        const DockDivider(),
        DockButton(icon: Icons.check_rounded, label: 'Done', onPressed: viewer.form.leave),
      ],
    );
  }
}
