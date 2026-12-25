import 'package:material_ui/material_ui.dart';

import '../../engine/engine.dart';
import '../../l10n/l10n.dart';
import '../../ui/dock.dart';
import '../../ui/keys.dart';
import '../../ui/tokens.dart';
import '../markup/style_options.dart';
import '../markup/tools.dart';
import '../viewer/viewer_model.dart';
import 'fill_model.dart';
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
      onDone: () => viewer.enter(ViewerMode.read),
      above: tool == null
          ? null
          : model.options
          ? StyleOptions(model: model)
          : tool == MarkTool.sign
          ? DockHint(l10n.placeSignature(way))
          : ToolHint(model: model, tool: tool),
      children: [
        if (form.hasFields)
          DockButton(
            icon: Icons.checklist_rounded,
            label: l10n.nextField,
            keys: 'Tab',
            onPressed: () {
              model.take(null);
              form.goToBlank();
            },
          ),
        DockButton(
          icon: MarkTool.sign.icon,
          label: MarkTool.sign.label,
          selected: tool == MarkTool.sign,
          onPressed: () => sign(context, viewer),
        ),
        for (final group in _groups)
          Builder(
            builder: (context) {
              final on = tool?.group == group, shown = on ? tool! : model.lastIn(group);
              return DockButton(
                icon: shown.icon,
                label: shown.label,
                selected: on,
                tint: Color(0xFF000000 | model.styleOf(shown).color),
                onPressed: () => model.take(shown, quietly: true),
              );
            },
          ),
      ],
    );
  }

  Widget _fieldDock(BuildContext context, ViewerModel viewer, PdfField field) {
    final form = viewer.form, isTicked = field.checked, isPicked = field.type == FieldType.radio && isTicked;
    // Icons show how things are. Words say what a tap does.
    final (icon, label) = switch (field.type) {
      _ when form.wantsSignature(field) => (MarkTool.sign.icon, MarkTool.sign.label),
      FieldType.checkbox when isTicked => (Icons.check_box_rounded, l10n.uncheck),
      FieldType.checkbox => (Icons.check_box_outline_blank_rounded, l10n.checkBox),
      FieldType.radio when isPicked => (Icons.radio_button_checked_rounded, l10n.clearChoice),
      FieldType.radio => (Icons.radio_button_off_rounded, l10n.choose),
      FieldType.dropdown || FieldType.list => (Icons.arrow_drop_down_circle_outlined, l10n.choose),
      _ when field.rules.hint == FieldHint.date => (Icons.today_rounded, l10n.calendar),
      _ => (null, ''),
    };
    return Dock(
      id: 'field',
      onDone: viewer.leaveField,
      children: [
        DockButton(
          icon: Icons.keyboard_arrow_up_rounded,
          label: l10n.previousField,
          keys: 'Shift Tab',
          compact: true,
          onPressed: () => form.step(-1),
        ),
        DockButton(
          icon: Icons.keyboard_arrow_down_rounded,
          label: l10n.nextField,
          keys: 'Tab',
          compact: true,
          onPressed: () => form.step(1),
        ),
        _About(form: form, field: field, isAlone: icon == null),
        if (icon != null)
          DockButton(
            icon: icon,
            label: label,
            keys: hasKeyboard && !form.isTyping && !isPicked ? 'Space' : null,
            onPressed: () => actOn(context, viewer, field),
          ),
        if (field.type == FieldType.text && form.wantsSignature(field) && form.isBlank(field))
          DockButton(icon: Icons.keyboard_rounded, label: l10n.type, onPressed: () => form.typeInstead(field)),
      ],
    );
  }
}

/// Which field this is, and what's worth knowing about it.
class _About extends StatelessWidget {
  const _About({required this.form, required this.field, required this.isAlone});
  final FillModel form;
  final PdfField field;

  /// Whether nothing comes after it, which leaves it more room.
  final bool isAlone;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: form.text,
    builder: (context, _) {
      final typed = form.text.text, isAnswered = form.isTyping && typed.trim().isNotEmpty;
      // What is being typed counts already.
      int count(List<PdfField> fields) => fields.where((f) => !(isAnswered && f.name == field.name)).length;
      final needed = count(form.missing),
          left = count(form.blanks),
          // This one says so itself.
          wrong = form.doubtful
              .where((f) => f.name != field.name)
              .length,
          over = form.overflows,
          most = field.maxLength,
          written = form.isTyping ? typed : field.value;
      // A date is only half there for as long as it is shorter than it should be, unless it can't become one.
      final pattern = field.rules.datePattern, isOff = !pattern.contains('mmm') && typed.contains(RegExp('[A-Za-z]'));
      final isHalf = form.isTyping && typed.length < pattern.length && !isOff;
      final doubt = isHalf ? null : field.rules.doubt(written, counts: form.isNumber(field));
      // Whether what it says is about other fields.
      var isElsewhere = false;
      String elsewhere(String status) {
        isElsewhere = true;
        return status;
      }

      final status = switch (field.rules.datePattern) {
        _ when over => l10n.tooLongToDisplay,
        _ when doubt != null => doubt,
        _ when form.isTyping && most != null && most - typed.length < 6 => l10n.charactersOf(typed.length, most),
        final pattern when form.isTyping && typed.isEmpty && pattern.isNotEmpty => field.rules.dateHint,
        _ when needed > 0 => elsewhere(l10n.requiredLeft(needed)),
        _ when left > 0 => elsewhere(l10n.emptyLeft(left)),
        _ => wrong == 0 ? l10n.formComplete : elsewhere(l10n.toCorrect(wrong)),
      };
      final isWrong = over || doubt != null;
      final onward = !isWrong && isElsewhere;
      final about = Padding(
        padding: const EdgeInsets.symmetric(horizontal: Gap.s),
        child: ConstrainedBox(
          // Always as wide, whatever it says, or the arrows would move away from under someone's finger.
          constraints: const BoxConstraints(minHeight: 48).tighten(
            width: switch ((MediaQuery.sizeOf(context).width >= 480, isAlone)) {
              (true, true) => 260,
              (true, false) => 200,
              (false, true) => 190,
              (false, false) => 136,
            },
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                field.label,
                // Two lines of large text are taller than the dock.
                maxLines: MediaQuery.textScalerOf(context).scale(10) > 11.5 ? 1 : 2,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: context.text.labelLarge!.copyWith(height: 1.15),
              ),
              Text(
                status,
                maxLines: 1,
                style: context.text.bodySmall!.copyWith(
                  color: isWrong
                      ? context.colors.error
                      : onward
                      ? context.colors.primary
                      : null,
                ),
              ),
            ],
          ),
        ),
      );
      return !onward
          ? about
          : Tooltip(
              message: l10n.goNextField,
              excludeFromSemantics: true,
              child: Semantics(
                button: true,
                onTapHint: l10n.hintNextField,
                child: InkWell(borderRadius: BorderRadius.circular(Corner.m), onTap: form.goOn, child: about),
              ),
            );
    },
  );
}
