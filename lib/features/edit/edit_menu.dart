import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../ui/sheet.dart';
import '../markup/markup_dock.dart';
import '../viewer/page_spot.dart';
import '../viewer/viewer_model.dart';
import 'edit_model.dart';

/// What a right-click offers while editing: things to do with the part under it, or to add there. [on] is the part whose
/// frame was clicked.
Future<void> showEditMenu(ViewerModel viewer, Offset at, {EditPart? on}) async {
  final context = viewer.desk.currentContext!, model = viewer.edit;
  await model.finishTyping();
  if (!context.mounted) return;
  final local = viewer.pdf.globalToLocal(at) ?? Offset.zero, spot = PageSpot.under(viewer.pdf, local);
  final part = (spot == null ? null : model.partAt(spot, local)) ?? on;
  if (part == null) {
    model.pick(null);
  } else if (!model.picks.contains(part)) {
    model.pick(part);
  }
  final paper = spot == null ? null : model.paperOf(spot);
  final choice = await showChoices<Function()>(
    context,
    from: at & Size.zero,
    width: 260,
    choices: [
      if (model.picks.length > 1)
        SheetChoice(model.delete, Icons.delete_outline_rounded, l10n.delete)
      else if (part?.text case final text?) ...[
        if (text.canType) SheetChoice(() => model.startTyping(at: spot?.toPage(local)), Icons.edit_outlined, l10n.edit),
        SheetChoice(() => model.options ? null : model.toggleOptions(), Icons.palette_outlined, l10n.style),
        SheetChoice(model.delete, Icons.delete_outline_rounded, l10n.delete),
      ] else if (part != null) ...[
        SheetChoice(() => replacePicture(context, viewer, part), Icons.image_search_rounded, l10n.replace),
        SheetChoice(model.turn, Icons.rotate_right_rounded, l10n.rotate),
        SheetChoice(model.delete, Icons.delete_outline_rounded, l10n.delete),
      ] else ...[
        if (spot != null) SheetChoice(() => model.startNew(spot, local), Icons.text_fields_rounded, l10n.addTextHere),
        SheetChoice(() => addPicture(context, viewer, at: local), Icons.add_photo_alternate_outlined, l10n.addPicture),
        if (paper != null) SheetChoice(() => model.pick(paper), Icons.wallpaper_rounded, l10n.selectThePagePicture),
      ],
    ],
  );
  if (choice != null && context.mounted) await choice();
}

/// Adds a picture from this device [at] a place on the screen, or in the middle of it.
Future<void> addPicture(BuildContext context, ViewerModel viewer, {Offset? at}) async {
  final picture = await choosePicture(context);
  if (picture == null) return;
  final landing = landingPlace(viewer, picture.width / picture.height, 220, at: at);
  if (landing == null) return;
  final (spot, box) = landing;
  await viewer.edit.addPicture(spot.number, picture, spot.boxToPage(box), turns: spot.turns);
}

Future<void> replacePicture(BuildContext context, ViewerModel viewer, EditPart part) async {
  final picture = await choosePicture(context);
  if (picture != null) await viewer.edit.swap(picture, turns: PageSpot.of(viewer.pdf, part.page)?.turns ?? 0);
}
