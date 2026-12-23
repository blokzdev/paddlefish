import 'package:material_ui/material_ui.dart';

import '../../engine/engine.dart';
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
      above: hint == null ? null : _Hint(hint),
      children: [
        DockButton(
          icon: Icons.text_fields_rounded,
          label: 'Add text',
          selected: model.isPlacing,
          onPressed: model.isBusy ? null : model.place,
        ),
        DockButton(
          icon: Icons.add_photo_alternate_outlined,
          label: 'Add picture',
          onPressed: model.isBusy ? null : () => addPicture(context, viewer),
        ),
      ],
    );
  }

  /// What to do next, for those who haven't done it yet or tried something that can't be done.
  static String? _hint(ViewerModel viewer) {
    final model = viewer.edit, tap = hasKeyboard ? 'Click' : 'Tap';
    if (model.isPlacing) return '$tap where the text should start.';
    final parts = model.partsOn(viewer.page);
    if (viewer.reader.isReading(viewer.page)) return 'Reading the words on this page…';
    if (parts == null) return 'Reading the page…';
    if (parts.texts.isEmpty) {
      if (viewer.reader.isBlank(viewer.page)) {
        return 'No words could be made out on this page. You can add text on top.';
      }
      if (parts.pictures.isEmpty) return 'Nothing here can be changed, but you can add to it.';
    }
    return switch (model.miss) {
      Miss.scan => 'No words could be made out there. You can add text on top.',
      Miss.empty => 'Nothing to change there. $tap something with a frame.',
      null => model.hasPicked ? null : '$tap text or a picture to change it.',
    };
  }

  static Widget _typingDock(ViewerModel viewer, EditModel model) => Dock(
    id: 'edit typing',
    above: model.options ? _TextOptions(model: model) : null,
    children: [
      DockButton(icon: Icons.close_rounded, label: 'Cancel', onPressed: model.isBusy ? null : viewer.cancelWords),
      _DoneButton(model: model, label: model.typing!.block == null ? 'Add' : 'Done', onPressed: viewer.finishWords),
      const DockDivider(),
      _styleButton(model),
    ],
  );

  static Widget _styleButton(EditModel model) =>
      DockButton(icon: Icons.palette_outlined, label: 'Style', selected: model.options, onPressed: model.toggleOptions);

  static Widget _pickedDock(BuildContext context, ViewerModel viewer) {
    final model = viewer.edit, busy = model.isBusy, part = model.picked, text = part?.text;
    return Dock(
      id: 'edit picked',
      above: part == null
          ? _Hint('${model.picks.length} picked. Drag one to move them all.')
          : model.options && text != null
          ? _TextOptions(model: model)
          : null,
      children: [
        _DoneButton(model: model, label: 'Done', onPressed: () => model.pick(null)),
        const DockDivider(),
        if (text != null) ...[
          if (text.canType)
            DockButton(icon: Icons.edit_outlined, label: 'Edit', onPressed: busy ? null : model.startTyping),
          _styleButton(model),
        ] else if (part != null) ...[
          DockButton(
            icon: Icons.image_search_rounded,
            label: 'Replace',
            onPressed: busy ? null : () => replacePicture(context, viewer, part),
          ),
          DockButton(icon: Icons.rotate_right_rounded, label: 'Rotate', onPressed: busy ? null : model.turn),
        ],
        DockButton(icon: Icons.delete_outline_rounded, label: 'Delete', onPressed: busy ? null : model.delete),
      ],
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: Gap.l, vertical: Gap.m),
    child: Semantics(
      liveRegion: true,
      child: Text(text, style: context.text.bodyMedium, textAlign: TextAlign.center),
    ),
  );
}

/// Turns into a spinner while the document is being changed.
class _DoneButton extends StatelessWidget {
  const _DoneButton({required this.model, required this.label, required this.onPressed});
  final EditModel model;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => model.isBusy
      ? Semantics(
          label: 'Changing the page',
          liveRegion: true,
          child: const SizedBox(
            width: 52,
            height: 48,
            child: Center(child: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.5))),
          ),
        )
      : DockButton(icon: Dock.doneIcon, label: label, selected: model.typing != null, onPressed: onPressed);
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
                toggle(Icons.format_bold_rounded, 'Bold', look.bold, look.copyWith(bold: !look.bold)),
                toggle(Icons.format_italic_rounded, 'Italic', look.italic, look.copyWith(italic: !look.italic)),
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
