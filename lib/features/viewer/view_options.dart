import 'package:material_ui/material_ui.dart';

import '../../core/services.dart';
import '../../core/settings.dart';
import '../../ui/feedback.dart';
import '../../ui/sheet.dart';
import '../../ui/tokens.dart';
import '../pages/organize_page.dart';
import '../tools/tools_sheet.dart';
import 'viewer_model.dart';

/// How pages look and turn.
Future<void> showViewOptions(BuildContext context) {
  final settings = context.services.settings;
  return showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (context) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.xl),
        child: ListenableBuilder(
          listenable: settings,
          builder: (context, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Layout', style: context.text.titleMedium),
              const SizedBox(height: Gap.s),
              Segments(
                options: {for (final v in PageLayout.values) v: v.label},
                value: settings.layout,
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
              const SizedBox(height: Gap.s),
              Text('Only changes what you see here, not the document.', style: context.text.bodySmall),
            ],
          ),
        ),
      ),
    ),
  );
}

const _toolsHint = 'Crop, watermark, password, split, export and more';

Future<void> organizePages(BuildContext context, ViewerModel viewer) async {
  if (await viewer.finishTyping() && context.mounted) await Navigator.push(context, OrganizePage.route(viewer));
}

/// Everything about the document as a whole.
Future<void> showViewerMenu(BuildContext context) async {
  final viewer = context.viewer, session = viewer.session;
  final choice = await showChoices<Future<void> Function()>(
    context,
    title: session.source.title,
    choices: [
      if (session.isDirty) SheetChoice(() async => viewer.startSearch(), Icons.search_rounded, 'Search in document'),
      viewer.isBookmarked
          ? SheetChoice(() async => viewer.toggleBookmark(), Icons.bookmark_rounded, 'Remove bookmark from this page')
          : SheetChoice(() async => viewer.toggleBookmark(), Icons.bookmark_outline_rounded, 'Bookmark this page'),
      SheetChoice(() => organizePages(context, viewer), Icons.grid_view_rounded, 'Organize pages'),
      if (!context.isWide) ...[
        SheetChoice(
          () async => viewer.enter(ViewerMode.edit),
          Icons.edit_note_rounded,
          'Edit text and pictures',
          detail: 'Change what is on the page',
        ),
        SheetChoice(
          () async => viewer.enter(ViewerMode.redact),
          Icons.visibility_off_outlined,
          'Redact',
          detail: 'Remove private details for good',
        ),
      ],
      SheetChoice(() => showTools(context, viewer), Icons.construction_rounded, 'Tools', detail: _toolsHint),
      SheetChoice(() => viewer.share(context), Icons.ios_share_rounded, 'Share'),
      if (context.services.files.canPrint) SheetChoice(() => viewer.print(context), Icons.print_outlined, 'Print'),
      SheetChoice(() => viewer.saveCopy(context), Icons.save_as_outlined, 'Save a copy'),
      SheetChoice(() => _showDetails(context, viewer), Icons.info_outline_rounded, 'Document details'),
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
  await showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (context) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.xl),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Document details', style: context.text.titleLarge),
            const SizedBox(height: Gap.m),
            for (final (label, value) in [
              ('File', session.source.name),
              ('Pages', '${session.pageCount}, first is ${inches(first.width)} × ${inches(first.height)} in'),
              ('Password', session.isLocked ? 'Yes' : 'No'),
              ...details.entries.map((e) => (e.key, e.value)),
            ])
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 96,
                      child: Text(label, style: context.text.bodyMedium!.copyWith(color: context.palette.quiet)),
                    ),
                    Expanded(child: SelectableText(value, style: context.text.bodyMedium)),
                  ],
                ),
              ),
          ],
        ),
      ),
    ),
  );
}
