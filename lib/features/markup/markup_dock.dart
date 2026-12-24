import 'dart:io';
import 'dart:typed_data';

import 'package:collection/collection.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/files.dart';
import '../../core/services.dart';
import '../../engine/engine.dart';
import '../../engine/pictures.dart';
import '../../ui/dock.dart';
import '../../ui/feedback.dart';
import '../../ui/sheet.dart';
import '../../ui/tokens.dart';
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
        above: !context.isCramped || model.options ? StyleOptions(model: model) : null,
        children: [
          DockButton(icon: Dock.doneIcon, label: 'Done', selected: true, onPressed: model.finishText),
          if (context.isCramped) ...[
            const DockDivider(),
            DockButton(
              icon: Icons.palette_outlined,
              label: 'Style',
              selected: model.options,
              onPressed: model.toggleOptions,
            ),
          ],
        ],
      );
    }
    if (picked != null) return _pickedDock(context, viewer, picked);
    final tool = model.tool;
    return Dock(
      id: 'markup',
      onDone: () => viewer.enter(ViewerMode.read),
      above: tool == null
          ? null
          : model.options
          ? StyleOptions(model: model)
          : tool == MarkTool.note
          ? ToolHint(model: model, tool: tool)
          : null,
      children: [
        for (final group in ToolGroup.markup)
          Builder(
            builder: (context) {
              final on = tool?.group == group, shown = on ? tool! : model.lastIn(group);
              return DockButton(
                icon: shown.icon,
                label: group.tools.length > 1 && on ? shown.label : group.label,
                selected: on,
                tint: shown.type == null ? null : Color(0xFF000000 | model.styleOf(shown).color),
                onPressed: () => model.take(shown, quietly: shown == MarkTool.note),
              );
            },
          ),
        DockButton(
          icon: Icons.add_photo_alternate_outlined,
          label: 'Insert',
          onOpen: (at) => _insert(context, viewer, from: at),
        ),
        // Where people on a phone look first for a way to black something out. Larger screens show it beside this
        // dock's own button.
        if (!context.isRoomy)
          DockButton(
            icon: Icons.visibility_off_outlined,
            label: 'Redact',
            onPressed: () => viewer.enter(ViewerMode.redact),
          ),
      ],
    );
  }

  Widget _pickedDock(BuildContext context, ViewerModel viewer, Markup m) {
    final model = viewer.markup;
    final styled = _hasStyle(m);
    return Dock(
      id: 'picked',
      onDone: () => model.select(null),
      above: model.options && styled
          ? StyleOptions(model: model)
          : m.hasComment
          ? _Words(m, onTap: () => editComment(context, viewer, m))
          : null,
      children: [
        if (m.type == MarkupType.text)
          DockButton(icon: Icons.edit_outlined, label: 'Edit', onPressed: () => model.startText(m, existing: true))
        else if (m.type != MarkupType.stamp)
          DockButton(
            icon: _isTheirs(viewer, m)
                ? Icons.reply_rounded
                : m.text.isEmpty
                ? Icons.add_comment_outlined
                : Icons.edit_outlined,
            label: _isTheirs(viewer, m)
                ? 'Reply'
                : m.text.isEmpty
                ? 'Comment'
                : 'Edit',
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

  Future<void> _insert(BuildContext context, ViewerModel viewer, {required Rect from}) async {
    viewer.markup.take(null);
    final choice = await showChoices<String>(
      context,
      from: from,
      title: 'Insert',
      choices: const [
        SheetChoice('picture', Icons.image_outlined, 'Picture', detail: 'From this device'),
        SheetChoice('stamp', Icons.approval_outlined, 'Stamp', detail: 'Approved, Draft, Paid and more'),
      ],
    );
    if (!context.mounted || choice == null) return;
    if (choice == 'stamp') {
      final stamp = await pickStamp(context, viewer.settings);
      if (stamp == null) return;
      final drawn = await drawStamp(stamp);
      await placePicture(viewer, drawn.bytes, drawn.size, width: drawn.size.aspectRatio * 40, stamp: stamp);
      return;
    }
    final picture = await choosePicture(context);
    if (picture == null || !context.mounted) return;
    final size = Size(picture.width.toDouble(), picture.height.toDouble());
    await attempt(context, () => placePicture(viewer, picture.bytes, size, width: 220));
  }
}

/// What a note or comment says, to read without opening anything.
class _Words extends StatelessWidget {
  const _Words(this.mark, {required this.onTap});
  final Markup mark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final date = mark.modified, by = mark.author;
    final from = [
      if (by.isNotEmpty) by,
      if (date != null) MaterialLocalizations.of(context).formatShortDate(date.toLocal()),
    ].join(' · ');
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 280, maxWidth: 420, maxHeight: 220),
      child: InkWell(
        onTap: onTap,
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: Gap.l, vertical: Gap.m),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(mark.text, style: context.text.bodyLarge),
              if (from.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: Gap.xs),
                  child: Text(from, style: context.text.bodySmall!.copyWith(color: context.palette.quiet)),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// What can be done with a mark, as a menu.
List<SheetChoice<Function()>> markChoices(BuildContext context, ViewerModel viewer, Markup m) {
  final model = viewer.markup;
  return [
    if (m.type == MarkupType.text)
      SheetChoice(() => model.startText(m, existing: true), Icons.edit_outlined, 'Edit text')
    else if (m.type != MarkupType.stamp)
      SheetChoice(
        () => editComment(context, viewer, m),
        Icons.comment_outlined,
        _isTheirs(viewer, m)
            ? 'Reply'
            : m.type == MarkupType.note
            ? 'Edit note'
            : m.text.isEmpty
            ? 'Add a comment'
            : 'Edit comment',
      ),
    if (_hasStyle(m)) SheetChoice(model.showOptions, Icons.palette_outlined, 'Change style'),
    if (m.isRebuildable && m.type.canMove) SheetChoice(() => model.duplicate(m), Icons.copy_rounded, 'Duplicate'),
    SheetChoice(() => model.delete([m]), Icons.delete_outline_rounded, 'Delete'),
  ];
}

/// Whether there is a style to change. Pictures have none, but a signature that was drawn has its ink.
bool _hasStyle(Markup m) => m.type != MarkupType.other && (!m.type.isPicture || m.strokes.isNotEmpty);

/// Whether someone else made this mark. Their words stay theirs: nobody should be able to put others under their name.
bool _isTheirs(ViewerModel viewer, Markup m) => m.author.isNotEmpty && m.author != viewer.settings.author;

/// Adds the reader's answer below what someone else wrote, where every PDF app shows it.
Future<void> _reply(BuildContext context, ViewerModel viewer, Markup m) async {
  final me = viewer.settings.author;
  final said = await askComment(context, title: 'Reply', note: m.text.isEmpty ? m.author : '${m.author}: ${m.text}');
  if (said.isEmpty) return;
  await viewer.markup.comment(m, [if (m.text.isNotEmpty) m.text, '${me.isEmpty ? 'Reply' : me}: $said'].join('\n\n'));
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

/// The middle of the page the reader is looking at, or the place they pointed [at], for something [width] points wide or
/// as much as fits.
(PageSpot, Rect)? landingPlace(ViewerModel viewer, double aspect, double width, {Offset? at}) {
  final spot = (at == null ? null : PageSpot.under(viewer.pdf, at)) ?? PageSpot.of(viewer.pdf, viewer.page);
  if (spot == null) return null;
  final seen = spot.rect.intersect(Offset.zero & viewer.pdf.viewSize), room = spot.rect.size * 0.8;
  // Never so large that its corners are out of sight, however far the page is zoomed in.
  final w = [width * spot.zoom, room.width, room.height * aspect, seen.width * 0.7, seen.height * 0.5 * aspect].min;
  return (spot, spot.keepIn(Rect.fromCenter(center: at ?? seen.center, width: w, height: w / aspect)));
}

/// Puts a picture in the middle of what the reader is looking at, [width] points wide, ready to be moved.
Future<void> placePicture(ViewerModel viewer, Uint8List bytes, Size size, {required double width, Stamp? stamp}) async {
  final landing = landingPlace(viewer, size.aspectRatio, width);
  if (landing == null) return;
  final (spot, box) = landing;
  await viewer.markup.add(
    Markup(
      id: Markup.newId(),
      type: stamp == null ? MarkupType.image : MarkupType.stamp,
      page: spot.number,
      rect: spot.boxToPage(box),
      text: stamp?.words ?? '',
      color: stamp?.color ?? 0,
      image: bytes,
      author: viewer.settings.author,
      modified: DateTime.now(),
      turns: spot.turns,
    ),
    pick: true,
  );
}

Future<void> editComment(BuildContext context, ViewerModel viewer, Markup m) async {
  if (_isTheirs(viewer, m)) return _reply(context, viewer, m);
  final text = await askComment(context, note: m.author.isEmpty ? null : m.author, initial: m.text);
  if (text != m.text) await viewer.markup.comment(m, text);
}
