import 'dart:async';

import 'package:flutter/services.dart' show LengthLimitingTextInputFormatter;
import 'package:material_ui/material_ui.dart';

import '../../engine/engine.dart';
import '../../l10n/l10n.dart';
import '../../ui/feedback.dart';
import '../../ui/follows_caret.dart';
import '../../ui/takes_focus.dart';
import '../../ui/tokens.dart';
import '../markup/tools.dart';
import '../viewer/page_spot.dart';
import '../viewer/pick_frame.dart';
import '../viewer/viewer_model.dart';
import 'fill_model.dart';
import 'option_sheet.dart';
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
        // A field that is being typed in stays, even out of sight, or the keyboard would go and with it the next words.
        final isTyped = form.isTyping && identical(f, form.current);
        if (box != null && (isTyped || box.overlaps(screen))) shown.add((f, box, spot!.zoom));
      }
      final current = form.current;
      return Stack(
        clipBehavior: Clip.hardEdge,
        children: [
          for (final (f, box, zoom) in shown)
            if (identical(f, current) && form.isTyping)
              Positioned.fromRect(
                // One editor moves from field to field, so the keyboard stays and no key is lost on the way.
                key: const ValueKey('typing'),
                rect: box.inflate(1.5),
                child: _FieldSpot(
                  viewer: viewer,
                  field: f,
                  child: _FieldEditor(form: form, field: f, zoom: zoom),
                ),
              )
            else
              Positioned.fromRect(
                rect: box,
                child: _FieldTint(
                  field: f,
                  current: identical(f, current),
                  needed: f.required && form.isBlank(f),
                  wantsSignature: form.wantsSignature(f) && form.isBlank(f),
                  onTap: () => useField(context, viewer, f),
                ),
              ),
        ],
      );
    },
  );
}

/// Does what tapping [field] should: types, ticks, chooses or signs.
Future<void> useField(BuildContext context, ViewerModel viewer, PdfField field) async {
  viewer.fillField();
  final form = viewer.form..go(field, still: true);
  if (form.isTyping) return;
  // One choice out of several stays until another is made. The dock can clear it.
  if (field.type == FieldType.radio && field.checked && !form.isLone(field)) return;
  await actOn(context, viewer, field);
}

/// Does what the dock offers for the field in hand.
Future<void> actOn(BuildContext context, ViewerModel viewer, PdfField field) async {
  final form = viewer.form;
  switch (field.type) {
    case _ when form.wantsSignature(field):
      await sign(context, viewer, into: field);
    case FieldType.text:
      if (field.rules.hint == FieldHint.date) await _pickDate(context, form, field);
    case FieldType.checkbox || FieldType.radio:
      await form.toggle(field);
    case FieldType.dropdown || FieldType.list:
      if (field.options.isEmpty) return say(context, l10n.thisFieldNoOptions);
      final spot = PageSpot.of(viewer.pdf, field.page), corner = viewer.pdf.localToGlobal(Offset.zero);
      final pick = await pickOption(
        context,
        from: spot == null || corner == null ? null : spot.box(field.rect).shift(corner),
        title: field.label,
        options: field.options,
        selected: field.selected,
      );
      if (pick == null) return;
      final off = field.type == FieldType.list && field.selected.contains(pick);
      await form.fill(field, FieldChange.option(pick, checked: !off));
    case FieldType.button || FieldType.signature:
      break;
  }
}

Future<void> _pickDate(BuildContext context, FillModel form, PdfField field) async {
  final day = await showDatePicker(
    context: context,
    initialDate: field.rules.read(form.text.text) ?? DateTime.now(),
    firstDate: DateTime(1900),
    lastDate: DateTime(DateTime.now().year + 50),
  );
  if (day != null && context.mounted) await form.write(field, writtenDate(context, day, field));
}

/// [day] as [field] wants it, or as people here write it.
String writtenDate(BuildContext context, DateTime day, [PdfField? field]) =>
    field?.rules.write(day) ?? MaterialLocalizations.of(context).formatShortDate(day);

/// Uses a tool meant for plain pages on a form's own [field]: a tick ticks the box instead of being drawn over it. False
/// if the two have nothing to do with each other.
bool fillWith(BuildContext context, ViewerModel viewer, MarkTool tool, PdfField field) {
  final form = viewer.form, isTyped = field.type == FieldType.text && !form.wantsSignature(field);
  switch (tool.group) {
    case ToolGroup.ticks when field.type == FieldType.checkbox || field.type == FieldType.radio:
      unawaited(form.toggle(field));
    case ToolGroup.date when isTyped:
      viewer.markup.take(null);
      unawaited(form.write(field, writtenDate(context, DateTime.now(), field)));
    case ToolGroup.text:
      viewer.markup.take(null);
      unawaited(useField(context, viewer, field));
    case ToolGroup.sign when form.wantsSignature(field):
      unawaited(signField(viewer, field));
    default:
      return false;
  }
  return true;
}

/// A light wash over an empty field. It lets touches through; [onTap] is for screen readers.
class _FieldTint extends StatelessWidget {
  const _FieldTint({
    required this.field,
    required this.current,
    required this.needed,
    required this.wantsSignature,
    required this.onTap,
  });
  final PdfField field;
  final bool current, needed, wantsSignature;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final toggles = field.type == FieldType.checkbox || field.type == FieldType.radio;
    return Semantics(
      label: needed ? '${field.label}, required' : field.label,
      value: toggles || field.password ? null : field.value,
      checked: toggles ? field.checked : null,
      inMutuallyExclusiveGroup: field.type == FieldType.radio,
      textField: field.type == FieldType.text && !wantsSignature,
      button: !toggles && (field.type != FieldType.text || wantsSignature),
      onTap: onTap,
      child: CustomPaint(
        painter: _TintPainter(
          wash: palette.river.withValues(alpha: 0.12),
          edge: current || needed ? palette.roe : null,
          width: current ? 2 : 1,
        ),
        // The page is white whatever the theme.
        child: wantsSignature
            ? IgnorePointer(
                child: Padding(
                  padding: const EdgeInsets.all(2),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Icon(MarkTool.sign.icon, size: 20, color: Palette.light.river),
                  ),
                ),
              )
            : null,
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

/// Keeps the field that is typed into, or the line in it if it is a tall one, in sight above the keyboard and the dock.
class _FieldSpot extends StatefulWidget {
  const _FieldSpot({required this.viewer, required this.field, required this.child});
  final ViewerModel viewer;
  final PdfField field;
  final Widget child;

  @override
  State<_FieldSpot> createState() => _FieldSpotState();
}

class _FieldSpotState extends State<_FieldSpot> with WidgetsBindingObserver, AboveDock {
  /// The cursor, measured from the corner of the field.
  Rect? _caret;

  @override
  ViewerModel get viewer => widget.viewer;

  @override
  Rect? boxOn(RenderBox desk) {
    final field = context.findRenderObject() as RenderBox?;
    if (field == null || !field.hasSize) return null;
    final caret = _caret, corner = field.localToGlobal(Offset.zero, ancestor: desk);
    return (field.size.height > 64 && caret != null ? caret.inflate(Gap.s) : Offset.zero & field.size).shift(corner);
  }

  @override
  void didUpdateWidget(_FieldSpot old) {
    super.didUpdateWidget(old);
    if (identical(old.field, widget.field)) return;
    _caret = null;
    stayInSight();
  }

  void _follow(Rect caret) {
    final pages = viewer.pdf.localToGlobal(Offset.zero);
    if (pages != null) viewer.moves.keepUp(caret.shift(-pages));
    _caret = caret.shift(-(context.findRenderObject()! as RenderBox).localToGlobal(Offset.zero));
    stayInSight();
  }

  @override
  Widget build(BuildContext context) => FollowsCaret(onMove: _follow, child: widget.child);
}

class _FieldEditor extends StatelessWidget {
  const _FieldEditor({required this.form, required this.field, required this.zoom});
  final FillModel form;
  final PdfField field;
  final double zoom;

  @override
  Widget build(BuildContext context) {
    final size = FillModel.sizeOf(field) * zoom, many = form.hasLines(field);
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
          again: form.place,
          builder: (focus) => TextField(
            controller: form.text,
            focusNode: focus,
            // Coming back from another window must not select everything, for the next key would wipe it.
            selectAllOnFocus: false,
            scrollPadding: const EdgeInsets.all(Gap.xs),
            obscureText: field.password,
            maxLines: many ? null : 1,
            expands: many,
            textAlignVertical: many ? TextAlignVertical.top : null,
            keyboardType: switch (field.rules.hint) {
              _ when many => TextInputType.multiline,
              FieldHint.date => TextInputType.datetime,
              _ when form.isNumber(field) => const TextInputType.numberWithOptions(decimal: true, signed: true),
              FieldHint.phone => TextInputType.phone,
              FieldHint.email => TextInputType.emailAddress,
              _ => TextInputType.text,
            },
            inputFormatters: [if (field.maxLength case final most?) LengthLimitingTextInputFormatter(most)],
            textInputAction: many ? TextInputAction.newline : TextInputAction.next,
            // Next moves on and takes the keyboard with it.
            onEditingComplete: () {},
            onSubmitted: many ? null : (_) => form.step(1),
            cursorColor: context.palette.roe,
            style: FillModel.typeface.copyWith(fontSize: size, color: const Color(0xFF1B2A30)),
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
