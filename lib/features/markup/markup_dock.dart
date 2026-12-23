import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../core/files.dart';
import '../../core/services.dart';
import '../../engine/engine.dart';
import '../../engine/pictures.dart';
import '../../ui/dock.dart';
import '../../ui/feedback.dart';
import '../../ui/sheet.dart';
import '../viewer/page_spot.dart';
import '../viewer/viewer_model.dart';
import 'comment_sheet.dart';
import 'stamps.dart';
import 'style_options.dart';
import 'tools.dart';

/// The dock while marking up: the tools, or the actions for the mark that's picked.
class MarkupDock extends StatelessWidget {
  const MarkupDock({super.key});

  @override
  Widget build(BuildContext context) {
    final viewer = context.viewer, model = viewer.markup, picked = model.selected;
    if (model.typing != null) {
      return Dock(
        id: 'typing',
        above: StyleOptions(model: model),
        children: [DockButton(icon: Icons.check_rounded, label: 'Done', selected: true, onPressed: model.finishText)],
      );
    }
    if (picked != null) return _pickedDock(context, viewer, picked);
    final tool = model.tool;
    return Dock(
      id: 'markup',
      above: model.options && tool != null ? StyleOptions(model: model) : null,
      children: [
        DockButton(
          icon: Icons.close_rounded,
          label: 'Close tools',
          compact: true,
          onPressed: () => viewer.enter(ViewerMode.read),
        ),
        const DockDivider(),
        for (final group in ToolGroup.markup)
          Builder(
            builder: (context) {
              final shown = model.lastIn(group), on = tool?.group == group;
              return DockButton(
                icon: shown.icon,
                label: group.tools.length > 1 && on ? shown.label : group.label,
                selected: on,
                tint: shown.type == null ? null : Color(0xFF000000 | model.styleOf(shown).color),
                onPressed: () => model.take(on ? tool : shown),
              );
            },
          ),
        DockButton(
          icon: Icons.add_photo_alternate_outlined,
          label: 'Insert',
          onPressed: () => _insert(context, viewer),
        ),
      ],
    );
  }

  Widget _pickedDock(BuildContext context, ViewerModel viewer, Markup m) {
    final model = viewer.markup;
    final styled = m.type != MarkupType.other && !m.type.isPicture;
    return Dock(
      id: 'picked',
      above: model.options && styled ? StyleOptions(model: model) : null,
      children: [
        DockButton(icon: Icons.close_rounded, label: 'Done', onPressed: () => model.select(null)),
        const DockDivider(),
        if (m.type == MarkupType.text)
          DockButton(icon: Icons.edit_outlined, label: 'Edit', onPressed: () => model.startText(m, existing: true))
        else
          DockButton(
            icon: m.text.isEmpty ? Icons.add_comment_outlined : Icons.comment_outlined,
            label: m.type == MarkupType.note ? 'Read' : 'Comment',
            onPressed: () => editComment(context, viewer, m),
          ),
        if (styled)
          DockButton(
            icon: Icons.palette_outlined,
            label: 'Style',
            selected: model.options,
            onPressed: model.toggleOptions,
          ),
        if (m.isRebuildable && m.type.canMove)
          DockButton(icon: Icons.copy_rounded, label: 'Duplicate', onPressed: () => model.duplicate(m)),
        DockButton(icon: Icons.delete_outline_rounded, label: 'Delete', onPressed: () => model.delete([m])),
      ],
    );
  }

  Future<void> _insert(BuildContext context, ViewerModel viewer) async {
    viewer.markup.take(null);
    final choice = await showChoices<String>(
      context,
      from: context.place,
      title: 'Insert',
      choices: const [
        SheetChoice('picture', Icons.image_outlined, 'Picture', detail: 'From this device'),
        SheetChoice('stamp', Icons.approval_outlined, 'Stamp', detail: 'Approved, Draft, Paid and more'),
      ],
    );
    if (!context.mounted || choice == null) return;
    if (choice == 'stamp') {
      final stamp = await pickStamp(context);
      if (stamp == null) return;
      final drawn = await drawStamp(stamp);
      await placePicture(viewer, drawn.bytes, drawn.size, width: drawn.size.aspectRatio * 40);
      return;
    }
    final picture = await choosePicture(context);
    if (picture == null || !context.mounted) return;
    final size = Size(picture.width.toDouble(), picture.height.toDouble());
    await attempt(context, () => placePicture(viewer, picture.bytes, size, width: 220));
  }
}

/// Asks for a picture from this device. Null if the user backed out or it can't be read, which they've been told.
Future<Picture?> choosePicture(BuildContext context) => attempt<Picture?>(context, () async {
  final services = context.services;
  final sources = await services.files.pick(FileKind.image);
  if (sources.isEmpty) return null;
  final path = services.folders.workFile();
  await services.files.fetch(sources.first, path);
  final picture = await preparePicture(await File(path).readAsBytes());
  if (picture == null) throw const EngineException("Paddlefish can't read this kind of picture.");
  return picture;
});

/// The middle of the page the reader is looking at, for something [width] points wide or as much as fits.
(PageSpot, Rect)? landingPlace(ViewerModel viewer, double aspect, double width) {
  final spot = PageSpot.of(viewer.pdf, viewer.page);
  if (spot == null) return null;
  final seen = spot.rect.intersect(Offset.zero & viewer.pdf.viewSize), room = spot.rect.size * 0.8;
  final w = min(width * spot.zoom, min(room.width, room.height * aspect));
  return (spot, spot.keepIn(Rect.fromCenter(center: seen.center, width: w, height: w / aspect)));
}

/// Puts a picture in the middle of what the reader is looking at, [width] points wide, ready to be moved.
Future<void> placePicture(ViewerModel viewer, Uint8List bytes, Size size, {required double width}) async {
  final landing = landingPlace(viewer, size.aspectRatio, width);
  if (landing == null) return;
  final (spot, box) = landing;
  await viewer.markup.add(
    Markup(
      id: Markup.newId(),
      type: MarkupType.image,
      page: spot.number,
      rect: spot.boxToPage(box),
      image: bytes,
      author: viewer.settings.author,
      modified: DateTime.now(),
      turns: spot.turns,
    ),
    pick: true,
  );
}

Future<void> editComment(BuildContext context, ViewerModel viewer, Markup m) async {
  final text = await askComment(
    context,
    title: m.type == MarkupType.note ? 'Note' : 'Comment',
    by: m.author.isEmpty ? null : m.author,
    initial: m.text,
    action: 'Save',
  );
  if (text != null && text != m.text) await viewer.markup.comment(m, text);
}
