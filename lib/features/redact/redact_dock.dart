import 'package:material_ui/material_ui.dart';

import '../../engine/engine.dart';
import '../../ui/dock.dart';
import '../../ui/feedback.dart';
import '../../ui/tokens.dart';
import '../viewer/viewer_model.dart';
import 'find_sheet.dart';
import 'redact_model.dart';

/// "1 box", "4 boxes".
String count(int n, String one, [String? many]) => '$n ${n == 1 ? one : many ?? '${one}s'}';

class RedactDock extends StatelessWidget {
  const RedactDock({super.key});

  @override
  Widget build(BuildContext context) {
    final viewer = context.viewer, model = viewer.redact, marked = model.spots.length;
    return Dock(
      id: 'redact',
      above: marked > 0
          ? null
          : Padding(
              padding: const EdgeInsets.symmetric(horizontal: Gap.l, vertical: Gap.m),
              child: Text(
                model.tool == RedactTool.text
                    ? 'Swipe over text to mark it. Tap a box to take it off.'
                    : 'Drag a box over anything. Tap a box to take it off.',
                style: context.text.bodyMedium,
              ),
            ),
      children: [
        DockButton(
          icon: Icons.close_rounded,
          label: 'Close redact',
          compact: true,
          onPressed: () => viewer.enter(ViewerMode.read),
        ),
        const DockDivider(),
        DockButton(icon: Icons.manage_search_rounded, label: 'Find', onPressed: () => showFind(context, viewer)),
        DockButton(
          icon: Icons.text_fields_rounded,
          label: 'Text',
          selected: model.tool == RedactTool.text,
          onPressed: () => model.tool = RedactTool.text,
        ),
        DockButton(
          icon: Icons.crop_square_rounded,
          label: 'Area',
          selected: model.tool == RedactTool.area,
          onPressed: () => model.tool = RedactTool.area,
        ),
        DockButton(
          icon: Icons.checklist_rounded,
          label: 'Marked',
          onPressed: marked == 0 ? null : () => showMarked(context, viewer),
        ),
        Padding(
          padding: const EdgeInsets.only(left: Gap.s),
          child: FilledButton(
            style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: Gap.l)),
            onPressed: marked == 0 ? null : () => applyRedactions(context, viewer),
            child: Text(marked == 0 ? 'Redact' : 'Redact $marked'),
          ),
        ),
      ],
    );
  }
}

/// Removes everything marked and says how it went. False if it failed.
Future<bool> applyRedactions(BuildContext context, ViewerModel viewer) async {
  // The dock this came from closes on the way, so talk through something that stays.
  context = Navigator.of(context).context;
  final boxes = viewer.redact.spots.length;
  final report = await attemptSlowly(context, 'Removing for good', viewer.redact.apply);
  if (report == null) return false;
  viewer.enter(ViewerMode.read);
  if (context.mounted) await _showReport(context, viewer, report, boxes);
  return true;
}

/// Takes out what the document says without showing it.
Future<void> removeHiddenDetails(BuildContext context, ViewerModel viewer) async {
  final report = await attemptSlowly(
    context,
    'Removing hidden details',
    () => viewer.session.redact(const Redaction({}), label: 'Remove hidden details'),
  );
  if (report == null || !context.mounted) return;
  final files = report.attachments;
  say(context, files == 0 ? 'Hidden details removed' : 'Hidden details removed, with ${count(files, 'attached file')}');
}

Future<void> _showReport(BuildContext context, ViewerModel viewer, RedactionReport report, int boxes) {
  final pages = report.pictured, elsewhere = report.elsewhere;
  return showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (sheet) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Redacted ${count(boxes, 'place')}', style: sheet.text.titleLarge),
            const SizedBox(height: Gap.m),
            _Line(
              Icons.verified_outlined,
              'Checked',
              'Paddlefish read the document again and found no text left under the boxes.',
              color: sheet.palette.good,
            ),
            _Line(
              Icons.visibility_off_outlined,
              'Hidden details removed too',
              report.attachments == 0
                  ? 'Author, dates and other things the file said about itself.'
                  : 'Author, dates, and ${count(report.attachments, 'attached file')}.',
            ),
            if (pages.isNotEmpty)
              _Line(
                Icons.image_outlined,
                pages.length == 1
                    ? 'Page ${pages.single} is now a picture'
                    : 'Pages ${pages.join(', ')} are now pictures',
                'Parts could not be removed one by one. They look the same, but their text can no longer be selected.',
              ),
            if (elsewhere.isNotEmpty) ...[
              _Line(
                Icons.error_outline_rounded,
                elsewhere.length == 1 ? 'Some of it appears elsewhere' : '${elsewhere.length} things appear elsewhere',
                elsewhere.entries
                    .take(4)
                    .map(
                      (e) => '"${e.key}" on page ${e.value.take(5).join(', ')}${e.value.length > 5 ? ' and more' : ''}',
                    )
                    .join('\n'),
                color: sheet.palette.roeText,
              ),
              Padding(
                padding: const EdgeInsets.only(left: 40, bottom: Gap.s),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton(
                    onPressed: () async {
                      Navigator.pop(sheet);
                      for (final words in elsewhere.keys) {
                        viewer.redact.add(await viewer.redact.findEvery(words));
                      }
                      viewer.enter(ViewerMode.redact);
                    },
                    child: const Text('Mark those too'),
                  ),
                ),
              ),
            ],
            const SizedBox(height: Gap.m),
            FilledButton(
              onPressed: () {
                Navigator.pop(sheet);
                viewer.saveCopy(context);
              },
              child: const Text('Save a copy'),
            ),
            const SizedBox(height: Gap.s),
            TextButton(onPressed: () => Navigator.pop(sheet), child: const Text('Keep working')),
          ],
        ),
      ),
    ),
  );
}

class _Line extends StatelessWidget {
  const _Line(this.icon, this.title, this.body, {this.color});
  final IconData icon;
  final String title, body;
  final Color? color;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: Gap.s),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: color ?? context.palette.quiet),
        const SizedBox(width: Gap.l),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: context.text.titleSmall),
              const SizedBox(height: 2),
              Text(body, style: context.text.bodyMedium!.copyWith(color: context.palette.quiet)),
            ],
          ),
        ),
      ],
    ),
  );
}
