import 'package:material_ui/material_ui.dart';

import '../../core/services.dart';
import '../../core/settings.dart';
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
                title: const Text('Reader view'),
                subtitle: Text(
                  'Text only, in any size',
                  style: context.text.bodySmall!.copyWith(color: context.colors.onPrimaryContainer),
                ),
                onTap: () => Navigator.pop(context, true),
              ),
            ),
            const SizedBox(height: Gap.xl),
            if (roomy) ...[
              Text('Zoom', style: context.text.titleMedium),
              const SizedBox(height: Gap.s),
              _ZoomRow(viewer),
              const SizedBox(height: Gap.xl),
            ],
            Text('Layout', style: context.text.titleMedium),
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
            Text('Page color', style: context.text.titleMedium),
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
              tooltip: withKeys('Smaller', 'Ctrl −'),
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
              tooltip: withKeys('Larger', 'Ctrl +'),
              onPressed: () => moves.zoom(1),
              icon: const Icon(Icons.add_rounded),
            ),
          ],
        ),
        const SizedBox(height: Gap.s),
        Row(
          children: [
            for (final (label, keys, fit) in [
              ('Fit width', 'Ctrl 2', moves.fit),
              ('Fit page', 'Ctrl 0', () => moves.fit(whole: true)),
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
      if (redo) SheetChoice(() => attempt(context, viewer.redo), Icons.redo_rounded, 'Redo'),
      if (search) SheetChoice(() async => viewer.search.open(), Icons.search_rounded, 'Search in document'),
      if (bookmark)
        viewer.isBookmarked
            ? SheetChoice(() async => viewer.toggleBookmark(), Icons.bookmark_rounded, 'Remove bookmark')
            : SheetChoice(() async => viewer.toggleBookmark(), Icons.bookmark_outline_rounded, 'Add bookmark'),
      SheetChoice(() => organizePages(context, viewer), Icons.grid_view_rounded, 'Organize pages'),
      if (!context.isRoomy)
        SheetChoice(() async => viewer.enter(ViewerMode.redact), Icons.visibility_off_outlined, 'Redact'),
      SheetChoice(
        () => showTools(context, viewer, from: from),
        Icons.construction_rounded,
        'Tools',
        detail: 'Crop, watermark, password, ${session.pageCount > 1 ? 'split' : 'smaller copy'} and more',
      ),
      SheetChoice(() => viewer.share(context), Icons.ios_share_rounded, 'Share'),
      if (context.services.files.canPrint) SheetChoice(() => viewer.print(context), Icons.print_outlined, 'Print'),
      SheetChoice(() => viewer.saveCopy(context), Icons.save_as_outlined, 'Save a copy'),
      SheetChoice(() => _showDetails(context, viewer), Icons.info_outline_rounded, 'Properties'),
      if (hasKeyboard) SheetChoice(() => showShortcuts(context), Icons.keyboard_outlined, 'Keyboard shortcuts'),
    ],
  );
  if (choice != null && context.mounted) await choice();
}

Future<void> _showDetails(BuildContext context, ViewerModel viewer) async {
  final session = viewer.session;
  final details = await attempt(context, () => session.engine.readDetails(session.document));
  if (details == null || !context.mounted) return;
  final first = session.document.pages.first;
  String inches(double points) => (points / 72).toStringAsFixed(1);
  await showSheet<void>(
    context,
    builder: (context) => SheetBody(
      title: 'Properties',
      children: [
        SelectionArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (label, value) in [
                ('File', session.source.name),
                if (session.source.folder case final folder?) ('Location', folder),
                ('Size', session.source.isNew ? '${fileSize(session.size)}, not saved' : fileSize(session.size)),
                ('Pages', '${session.pageCount}'),
                ('Page size', '${inches(first.width)} × ${inches(first.height)} in'),
                ('Password', session.needsPassword ? 'Yes' : 'No'),
                for (final MapEntry(:key, :value) in details.entries)
                  (key, key == 'Created' ? _day(context, value) : value),
              ])
                _Detail(label, value),
            ],
          ),
        ),
      ],
    ),
  );
}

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
