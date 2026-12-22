import 'package:material_ui/material_ui.dart';

import '../../engine/engine.dart';
import '../../ui/dock.dart';
import '../../ui/tokens.dart';
import '../markup/markup_dock.dart';
import '../markup/style_options.dart';
import '../markup/tools.dart';
import '../viewer/page_spot.dart';
import '../viewer/viewer_model.dart';
import 'edit_model.dart';

/// The dock while changing the page itself: what can be added, or the actions for what is picked.
class EditDock extends StatelessWidget {
  const EditDock({super.key});

  @override
  Widget build(BuildContext context) {
    final viewer = context.viewer, model = viewer.edit, picked = model.picked;
    if (model.typing case final typing?) {
      return Dock(
        id: 'edit typing',
        above: _TextOptions(model: model),
        children: [
          DockButton(icon: Icons.close_rounded, label: 'Cancel', onPressed: model.isBusy ? null : model.cancelTyping),
          _DoneButton(model: model, label: typing.block == null ? 'Add' : 'Done', onPressed: model.finishTyping),
        ],
      );
    }
    if (picked != null) return _pickedDock(context, viewer, picked);
    return Dock(
      id: 'edit',
      above: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Gap.l, vertical: Gap.m),
        child: Text(_hint(viewer), style: context.text.bodyMedium, textAlign: TextAlign.center),
      ),
      children: [
        DockButton(
          icon: Icons.close_rounded,
          label: 'Close edit',
          compact: true,
          onPressed: () => viewer.enter(ViewerMode.read),
        ),
        const DockDivider(),
        DockButton(
          icon: Icons.text_fields_rounded,
          label: 'Add text',
          selected: model.isPlacing,
          onPressed: model.isBusy ? null : model.place,
        ),
        DockButton(
          icon: Icons.add_photo_alternate_outlined,
          label: 'Add picture',
          onPressed: model.isBusy ? null : () => _addPicture(context, viewer),
        ),
      ],
    );
  }

  static String _hint(ViewerModel viewer) {
    if (viewer.edit.isPlacing) return 'Tap where the text should start.';
    final parts = viewer.edit.partsOn(viewer.page);
    if (parts == null) return 'Reading the page…';
    if (parts.texts.isNotEmpty) return 'Tap text or a picture to change it.';
    return parts.pictures.isEmpty
        ? 'Nothing here can be changed, but you can add to it.'
        : 'The words on this page are part of a picture. You can add text on top.';
  }

  Widget _pickedDock(BuildContext context, ViewerModel viewer, EditPart part) {
    final model = viewer.edit, busy = model.isBusy, text = part.text;
    return Dock(
      id: 'edit picked',
      above: model.options && text != null ? _TextOptions(model: model) : null,
      children: [
        _DoneButton(model: model, label: 'Done', onPressed: () => model.pick(null)),
        const DockDivider(),
        if (text != null) ...[
          if (text.canType)
            DockButton(icon: Icons.edit_outlined, label: 'Edit', onPressed: busy ? null : model.startTyping),
          DockButton(
            icon: Icons.palette_outlined,
            label: 'Style',
            selected: model.options,
            onPressed: model.toggleOptions,
          ),
        ] else ...[
          DockButton(
            icon: Icons.image_search_rounded,
            label: 'Replace',
            onPressed: busy ? null : () => _replace(context, viewer, part),
          ),
          DockButton(icon: Icons.rotate_right_rounded, label: 'Rotate', onPressed: busy ? null : model.turn),
        ],
        DockButton(icon: Icons.delete_outline_rounded, label: 'Delete', onPressed: busy ? null : model.delete),
      ],
    );
  }

  static Future<void> _addPicture(BuildContext context, ViewerModel viewer) async {
    final picture = await choosePicture(context);
    if (picture == null) return;
    final landing = landingPlace(viewer, picture.width / picture.height, 220);
    if (landing == null) return;
    final (spot, box) = landing;
    await viewer.edit.addPicture(spot.number, picture, spot.boxToPage(box), turns: spot.turns);
  }

  static Future<void> _replace(BuildContext context, ViewerModel viewer, EditPart part) async {
    final picture = await choosePicture(context);
    if (picture != null) {
      await viewer.edit.swap(picture, turns: PageSpot.of(viewer.pdf, part.page)?.turns ?? 0);
    }
  }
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
      : DockButton(icon: Icons.check_rounded, label: label, selected: model.typing != null, onPressed: onPressed);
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
    final original = model.typing?.block?.look.color ?? model.picked?.text?.look.color ?? look.color;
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
            OptionRow([
              SizeStepper(
                size: look.size,
                onChanged: (size) => model.restyle(look.copyWith(size: size)),
              ),
              const DockDivider(),
              for (final c in {original, 0x000000, ...inkColors})
                InkSwatch(
                  color: c,
                  selected: c == look.color,
                  onTap: () => model.restyle(look.copyWith(color: c)),
                ),
            ]),
          ],
        ),
      ),
    );
  }
}
