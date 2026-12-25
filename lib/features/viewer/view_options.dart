import 'package:material_ui/material_ui.dart';

import '../../core/services.dart';
import '../../core/settings.dart';
import '../../l10n/l10n.dart';
import '../../ui/feedback.dart';
import '../../ui/keys.dart';
import '../../ui/sheet.dart';
import '../../ui/tokens.dart';
import '../pages/organize_page.dart';
import '../settings/shortcuts_sheet.dart';
import '../tools/exports.dart' show fileSize;
import '../tools/tools_sheet.dart';
import 'reader_page.dart';
import 'viewer_model.dart';

/// How pages look, turn and fit.
Future<void> showViewOptions(BuildContext context, {Rect? from}) async {
  final viewer = context.viewer, settings = viewer.settings, roomy = context.isRoomy;
  final app = Navigator.of(context, rootNavigator: true).context;
  final read = await showSheet<bool>(
    context,
    from: from,
    width: 380,
    // A sheet that chooses night should be dark with it.
    look: (on: settings, theme: () => settings.tone == PageTone.night ? darkTheme : Theme.of(app)),
    builder: (context) => ListenableBuilder(
      listenable: settings,
      builder: (context, _) {
        final screen = MediaQuery.sizeOf(context).width;
        return SheetBody(
          children: [
            Material(
              color: context.colors.primaryContainer,
              borderRadius: BorderRadius.circular(Corner.m),
              clipBehavior: Clip.antiAlias,
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: Gap.l),
                leading: Icon(Icons.article_outlined, color: context.colors.onPrimaryContainer),
                title: Text(l10n.readerView),
                subtitle: Text(
                  l10n.textOnlyAnySize,
                  style: context.text.bodySmall!.copyWith(color: context.colors.onPrimaryContainer),
                ),
                onTap: () => Navigator.pop(context, true),
              ),
            ),
            const SizedBox(height: Gap.xl),
            if (roomy) ...[
              Text(l10n.zoom, style: context.text.titleMedium),
              const SizedBox(height: Gap.s),
              _ZoomRow(viewer),
              const SizedBox(height: Gap.xl),
            ],
            Text(l10n.layout, style: context.text.titleMedium),
            const SizedBox(height: Gap.s),
            Segments(
              options: {
                for (final v in PageLayout.values)
                  if (v != PageLayout.spread || Settings.hasRoomForTwo(screen)) v: v.label,
              },
              value: settings.layoutIn(screen),
              onChanged: (v) => settings.layout = v,
            ),
            const SizedBox(height: Gap.xl),
            Text(l10n.pageColor, style: context.text.titleMedium),
            const SizedBox(height: Gap.s),
            Segments(
              options: {for (final v in PageTone.values) v: v.label},
              value: settings.tone,
              onChanged: (v) => settings.tone = v,
            ),
          ],
        );
      },
    ),
  );
  if (read == true && context.mounted) await openReader(context, viewer);
}

class _ZoomRow extends StatelessWidget {
  const _ZoomRow(this.viewer);
  final ViewerModel viewer;

  @override
  Widget build(BuildContext context) {
    final moves = viewer.moves;
    return Column(
      children: [
        Row(
          children: [
            IconButton(
              tooltip: withKeys(l10n.smaller, 'Ctrl −'),
              onPressed: () => moves.zoom(-1),
              icon: const Icon(Icons.remove_rounded),
            ),
            Expanded(
              child: ValueListenableBuilder(
                valueListenable: viewer.pdf,
                builder: (context, _, _) => Text(
                  '${(moves.scale * 100).round()}%',
                  textAlign: TextAlign.center,
                  style: context.text.titleMedium!.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
                ),
              ),
            ),
            IconButton(
              tooltip: withKeys(l10n.larger, 'Ctrl +'),
              onPressed: () => moves.zoom(1),
              icon: const Icon(Icons.add_rounded),
            ),
          ],
        ),
        const SizedBox(height: Gap.s),
        Row(
          children: [
            for (final (label, keys, fit) in [
              (l10n.fitWidth, 'Ctrl 2', moves.fit),
              (l10n.fitPage, 'Ctrl 0', () => moves.fit(whole: true)),
            ]) ...[
              if (keys != 'Ctrl 2') const SizedBox(width: Gap.s),
              Expanded(
                child: Tooltip(
                  message: withKeys(label, keys),
                  excludeFromSemantics: true,
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: Gap.s)),
                    onPressed: fit,
                    child: Text(label, textAlign: TextAlign.center),
                  ),
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

Future<void> organizePages(BuildContext context, ViewerModel viewer) async {
  if (await viewer.finishTyping() && context.mounted) await Navigator.push(context, OrganizePage.route(viewer));
}

/// Everything about the document as a whole, and what the top bar had no room for.
Future<void> showViewerMenu(
  BuildContext context, {
  Rect? from,
  bool search = false,
  bool bookmark = false,
  bool redo = false,
}) async {
  final viewer = context.viewer, session = viewer.session;
  final choice = await showChoices<Future<void> Function()>(
    context,
    from: from,
    // With enough room it opens right under the name.
    title: context.isRoomy ? null : session.source.title,
    choices: [
      if (redo) SheetChoice(() => attempt(context, viewer.redo), Icons.redo_rounded, l10n.redo),
      if (search) SheetChoice(() async => viewer.search.open(), Icons.search_rounded, l10n.searchInDocument),
      if (bookmark)
        viewer.isBookmarked
            ? SheetChoice(() async => viewer.toggleBookmark(), Icons.bookmark_rounded, l10n.removeBookmark)
            : SheetChoice(() async => viewer.toggleBookmark(), Icons.bookmark_outline_rounded, l10n.addBookmark),
      SheetChoice(() => organizePages(context, viewer), Icons.grid_view_rounded, l10n.organizePages),
      if (!context.isRoomy)
        SheetChoice(() async => viewer.enter(ViewerMode.redact), Icons.visibility_off_outlined, l10n.redact),
      SheetChoice(
        () => showTools(context, viewer, from: from),
        Icons.construction_rounded,
        l10n.tools,
        detail: session.pageCount > 1 ? l10n.toolsWithSplit : l10n.toolsWithCompress,
      ),
      SheetChoice(() => viewer.share(context), Icons.ios_share_rounded, l10n.share),
      if (context.services.files.canPrint) SheetChoice(() => viewer.print(context), Icons.print_outlined, l10n.print),
      SheetChoice(() => viewer.saveCopy(context), Icons.save_as_outlined, l10n.saveACopy),
      SheetChoice(() => _showDetails(context, viewer), Icons.info_outline_rounded, l10n.properties),
      if (hasKeyboard) SheetChoice(() => showShortcuts(context), Icons.keyboard_outlined, l10n.keyboardShortcuts),
    ],
  );
  if (choice != null && context.mounted) await choice();
}

Future<void> _showDetails(BuildContext context, ViewerModel viewer) async {
  final session = viewer.session;
  final details = await attempt(context, () => session.engine.readDetails(session.document));
  if (details == null || !context.mounted) return;
  final first = session.document.pages.first;
  await showSheet<void>(
    context,
    builder: (context) => SheetBody(
      title: l10n.properties,
      children: [
        SelectionArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (label, value) in [
                (l10n.file, session.source.name),
                if (session.source.folder case final folder?) (l10n.location, folder),
                (l10n.size, session.source.isNew ? l10n.sizeNotSaved(fileSize(session.size)) : fileSize(session.size)),
                (l10n.pages, '${session.pageCount}'),
                (l10n.pageSize, paperText(first.width, first.height)),
                (l10n.password, session.needsPassword ? l10n.yes : l10n.no),
                for (final MapEntry(:key, :value) in details.entries)
                  (_nameOf(key), key == 'Created' ? _day(context, value) : value),
              ])
                _Detail(label, value),
            ],
          ),
        ),
      ],
    ),
  );
}

/// What we call the details that [Engine.readDetails] finds.
String _nameOf(String detail) => switch (detail) {
  'Title' => l10n.title,
  'Author' => l10n.author,
  'Subject' => l10n.subject,
  'Keywords' => l10n.keywords,
  'Application' => l10n.application,
  'Created' => l10n.created,
  _ => detail,
};

String _day(BuildContext context, String written) {
  final day = DateTime.tryParse(written);
  return day == null ? written : MaterialLocalizations.of(context).formatShortDate(day);
}

class _Detail extends StatelessWidget {
  const _Detail(this.label, this.value);
  final String label, value;

  @override
  Widget build(BuildContext context) {
    final name = Text(label, style: context.text.bodyMedium!.copyWith(color: context.palette.quiet));
    final fact = Text(value, style: context.text.bodyMedium), column = MediaQuery.textScalerOf(context).scale(96);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: column > 140
          ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [name, fact])
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: column, child: name),
                Expanded(child: fact),
              ],
            ),
    );
  }
}
