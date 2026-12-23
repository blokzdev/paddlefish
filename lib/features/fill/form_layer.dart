import 'package:material_ui/material_ui.dart';

import '../../engine/engine.dart';
import '../../ui/feedback.dart';
import '../../ui/sheet.dart';
import '../../ui/takes_focus.dart';
import '../../ui/tokens.dart';
import '../viewer/page_spot.dart';
import '../viewer/viewer_model.dart';
import 'fill_model.dart';
import 'signature_sheet.dart';

/// Shows where a form can be filled in, and takes the typing. Taps reach it through the pages underneath.
class FormLayer extends StatelessWidget {
  const FormLayer({super.key, required this.viewer});
  final ViewerModel viewer;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([viewer.pdf, viewer.form]),
    builder: (context, _) {
      final pdf = viewer.pdf, form = viewer.form;
      if (!pdf.isLaidOut || !form.hasFields) return const SizedBox.shrink();
      final screen = Offset.zero & pdf.viewSize, spots = <int, PageSpot?>{};
      final shown = <(PdfField, Rect, double)>[];
      for (final f in viewer.session.fields.where((f) => f.isFillable)) {
        final spot = spots.putIfAbsent(f.page, () => PageSpot.of(pdf, f.page));
        final box = spot?.box(f.rect);
        if (box != null && box.overlaps(screen)) shown.add((f, box, spot!.zoom));
      }
      final current = form.current;
      return Stack(
        clipBehavior: Clip.hardEdge,
        children: [
          for (final (f, box, zoom) in shown)
            if (identical(f, current) && f.type == FieldType.text)
              Positioned.fromRect(
                key: ValueKey(('typing', f.name, f.page, f.rect)),
                rect: box.inflate(1.5),
                child: _FieldEditor(form: form, field: f, zoom: zoom),
              )
            else
              Positioned.fromRect(
                rect: box,
                child: _FieldTint(field: f, current: identical(f, current), onTap: () => useField(context, viewer, f)),
              ),
        ],
      );
    },
  );
}

/// Does what tapping [field] should: types, ticks, chooses or signs.
Future<void> useField(BuildContext context, ViewerModel viewer, PdfField field) async {
  final form = viewer.form;
  if (viewer.mode != ViewerMode.fill) viewer.enter(ViewerMode.fill);
  switch (field.type) {
    case FieldType.text:
      form.go(field);
    case FieldType.checkbox || FieldType.radio:
      form.leave();
      await form.toggle(field);
    case FieldType.dropdown || FieldType.list:
      form.leave();
      if (field.options.isEmpty) return say(context, 'This field has nothing to choose from.');
      final spot = PageSpot.of(viewer.pdf, field.page), corner = viewer.pdf.localToGlobal(Offset.zero);
      final pick = await showChoices<int>(
        context,
        from: spot == null || corner == null ? null : spot.box(field.rect).shift(corner),
        title: field.label,
        choices: [
          for (final (i, option) in field.options.indexed)
            SheetChoice(
              i,
              field.selected.contains(i) ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
              option.isEmpty ? '(blank)' : option,
            ),
        ],
      );
      if (pick == null) return;
      final off = field.type == FieldType.list && field.selected.contains(pick);
      await form.fill(field, FieldChange.option(pick, checked: !off));
    case FieldType.signature:
      form.leave();
      await sign(context, viewer, into: field);
    case FieldType.button:
      break;
  }
}

/// A light wash over an empty field. It lets touches through; [onTap] is for screen readers.
class _FieldTint extends StatelessWidget {
  const _FieldTint({required this.field, required this.current, required this.onTap});
  final PdfField field;
  final bool current;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final needed = field.required && field.isEmpty, palette = context.palette;
    final toggles = field.type == FieldType.checkbox || field.type == FieldType.radio;
    return Semantics(
      label: needed ? '${field.label}, required' : field.label,
      value: toggles || field.password ? null : field.value,
      checked: toggles ? field.checked : null,
      inMutuallyExclusiveGroup: field.type == FieldType.radio,
      textField: field.type == FieldType.text,
      button: !toggles && field.type != FieldType.text,
      onTap: onTap,
      child: CustomPaint(
        painter: _TintPainter(
          wash: palette.river.withValues(alpha: 0.12),
          edge: current || needed ? palette.roe : null,
          width: current ? 2 : 1,
        ),
      ),
    );
  }
}

class _TintPainter extends CustomPainter {
  _TintPainter({required this.wash, required this.edge, required this.width});
  final Color wash;
  final Color? edge;
  final double width;

  @override
  void paint(Canvas canvas, Size size) {
    final box = RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(2));
    canvas.drawRRect(box, Paint()..color = wash);
    if (edge == null) return;
    canvas.drawRRect(
      box,
      Paint()
        ..color = edge!
        ..style = PaintingStyle.stroke
        ..strokeWidth = width,
    );
  }

  @override
  bool? hitTest(Offset position) => false;

  @override
  bool shouldRepaint(_TintPainter old) => old.wash != wash || old.edge != edge || old.width != width;
}

class _FieldEditor extends StatelessWidget {
  const _FieldEditor({required this.form, required this.field, required this.zoom});
  final FillModel form;
  final PdfField field;
  final double zoom;

  @override
  Widget build(BuildContext context) {
    final size = FillModel.sizeOf(field) * zoom, many = field.multiline;
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: context.palette.roe, width: 1.5),
        borderRadius: BorderRadius.circular(3),
      ),
      padding: EdgeInsets.symmetric(horizontal: 2 * zoom, vertical: many ? 2 * zoom : 0),
      alignment: many ? Alignment.topLeft : Alignment.centerLeft,
      child: Semantics(
        label: field.label,
        child: TakesFocus(
          builder: (focus) => TextField(
            controller: form.text,
            focusNode: focus,
            obscureText: field.password,
            maxLines: many ? null : 1,
            expands: many,
            textAlignVertical: many ? TextAlignVertical.top : null,
            keyboardType: many ? TextInputType.multiline : null,
            textInputAction: many ? TextInputAction.newline : TextInputAction.next,
            // Next moves on and takes the keyboard with it.
            onEditingComplete: () {},
            onSubmitted: many ? null : (_) => form.step(1),
            cursorColor: context.palette.roe,
            style: TextStyle(fontFamily: 'Noto Sans', fontSize: size, height: 1.2, color: const Color(0xFF1B2A30)),
            decoration: const InputDecoration(
              isCollapsed: true,
              filled: false,
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              contentPadding: EdgeInsets.zero,
            ),
          ),
        ),
      ),
    );
  }
}
