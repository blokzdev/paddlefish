import 'package:material_ui/material_ui.dart';

import '../../engine/engine.dart';
import '../../l10n/l10n.dart';
import '../../ui/dock.dart';
import '../../ui/keys.dart';
import '../../ui/tokens.dart';
import '../markup/style_options.dart';
import '../viewer/viewer_model.dart';
import 'edit_menu.dart';
import 'edit_model.dart';

/// The dock while changing the page itself: what can be added, or the actions for what is picked.
class EditDock extends StatelessWidget {
  const EditDock({super.key});

  @override
  Widget build(BuildContext context) {
    final viewer = context.viewer, model = viewer.edit;
    if (model.typing != null) return _typingDock(viewer, model);
    if (model.picks.isNotEmpty) return _pickedDock(context, viewer);
    final hint = _hint(viewer);
    return Dock(
      id: 'edit',
      onDone: () => viewer.enter(ViewerMode.read),
      above: hint == null ? null : DockHint(hint),
      children: [
        DockButton(
          icon: Icons.text_fields_rounded,
          label: l10n.addText,
          selected: model.isPlacing,
          onPressed: model.isBusy ? null : model.place,
        ),
        DockButton(
          icon: Icons.add_photo_alternate_outlined,
          label: l10n.addPicture,
          onPressed: model.isBusy ? null : () => addPicture(context, viewer),
        ),
      ],
    );
  }

  /// What to do next, for those who haven't done it yet or tried something that can't be done.
  static String? _hint(ViewerModel viewer) {
    final model = viewer.edit;
    if (model.isPlacing) return l10n.placeText(way);
    final parts = model.partsOn(viewer.page);
    if (viewer.reader.isReading(viewer.page)) return l10n.recognizingThisPage;
    if (parts == null) return l10n.preparingThePage;
    if (parts.texts.isEmpty) {
      if (viewer.reader.isBlank(viewer.page)) {
        return l10n.noTextRecognizedPageText;
      }
      if (parts.pictures.isEmpty) return l10n.thisPageNothingEditText;
    }
    return switch (model.miss) {
      Miss.scan => l10n.noTextRecognizedThereText,
      Miss.empty => l10n.nothingToEditThere(way),
      null => model.hasPicked ? null : l10n.editHint(way),
    };
  }

  static Widget _typingDock(ViewerModel viewer, EditModel model) => Dock(
    id: 'edit typing',
    above: model.options ? _TextOptions(model: model) : null,
    children: [
      DockButton(icon: Icons.close_rounded, label: l10n.cancel, onPressed: model.isBusy ? null : viewer.cancelWords),
      model.isBusy
          ? const _Working()
          : DockButton(icon: Dock.doneIcon, label: l10n.done, selected: true, onPressed: viewer.finishWords),
      const DockDivider(),
      _styleButton(model),
    ],
  );

  static Widget _styleButton(EditModel model) => DockButton(
    icon: Icons.palette_outlined,
    label: l10n.style,
    selected: model.options,
    onPressed: model.toggleOptions,
  );

  static Widget _pickedDock(BuildContext context, ViewerModel viewer) {
    final model = viewer.edit, busy = model.isBusy, part = model.picked, text = part?.text;
    return Dock(
      id: 'edit picked',
      above: part == null
          ? DockHint(l10n.pickedToMove(model.picks.length))
          : model.options && text != null
          ? _TextOptions(model: model)
          : null,
      children: [
        busy
            ? const _Working()
            : DockButton(icon: Icons.close_rounded, label: l10n.deselect, onPressed: () => model.pick(null)),
        const DockDivider(),
        if (text != null) ...[
          if (text.canType)
            DockButton(icon: Icons.edit_outlined, label: l10n.edit, onPressed: busy ? null : model.startTyping),
          _styleButton(model),
        ] else if (part != null) ...[
          DockButton(
            icon: Icons.image_search_rounded,
            label: l10n.replace,
            onPressed: busy ? null : () => replacePicture(context, viewer, part),
          ),
          DockButton(icon: Icons.rotate_right_rounded, label: l10n.rotate, onPressed: busy ? null : model.turn),
        ],
        DockButton(icon: Icons.delete_outline_rounded, label: l10n.delete, onPressed: busy ? null : model.delete),
      ],
    );
  }
}

/// Takes the place of a button while the document is being changed.
class _Working extends StatelessWidget {
  const _Working();

  @override
  Widget build(BuildContext context) => Semantics(
    label: l10n.editingThePage,
    liveRegion: true,
    child: const SizedBox(
      width: 52,
      height: 48,
      child: Center(child: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.5))),
    ),
  );
}

/// Font, size and color of the text in hand.
class _TextOptions extends StatelessWidget {
  const _TextOptions({required this.model});
  final EditModel model;

  @override
  Widget build(BuildContext context) {
    final look = model.look;
    if (look == null) return const SizedBox.shrink();
    final canType = model.typing != null || (model.picked?.text?.canType ?? false);
    Widget toggle(IconData icon, String label, bool on, TextLook next) => IconButton(
      tooltip: label,
      isSelected: on,
      onPressed: () => model.restyle(next),
      style: IconButton.styleFrom(backgroundColor: on ? context.colors.primaryContainer : null),
      icon: Icon(icon),
    );
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Gap.xs),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Letters we can't read can't be written in another font either.
            if (canType)
              OptionRow([
                for (final (type, label) in const [
                  (Typeface.sans, 'Sans'),
                  (Typeface.serif, 'Serif'),
                  (Typeface.mono, 'Mono'),
                ])
                  OptionPill(
                    selected: look.type == type,
                    label: label,
                    onTap: () => model.restyle(look.copyWith(type: type)),
                    child: Text(
                      label,
                      style: TextStyle(fontFamily: type.family, fontSize: 15, color: context.colors.onSurface),
                    ),
                  ),
                const DockDivider(),
                toggle(Icons.format_bold_rounded, l10n.bold, look.bold, look.copyWith(bold: !look.bold)),
                toggle(Icons.format_italic_rounded, l10n.italic, look.italic, look.copyWith(italic: !look.italic)),
              ]),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(width: Gap.s),
                // The colors scroll, the size stays in reach.
                SizeStepper(
                  size: look.size,
                  was: model.was?.size,
                  onChanged: (size) => model.restyle(look.copyWith(size: size)),
                ),
                const DockDivider(),
                Flexible(
                  child: OptionRow([
                    for (final c in model.inks)
                      InkSwatch(
                        color: c,
                        selected: c == look.color,
                        onTap: () => model.restyle(look.copyWith(color: c)),
                      ),
                  ]),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
