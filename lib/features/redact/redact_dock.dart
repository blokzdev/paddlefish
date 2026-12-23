import 'package:material_ui/material_ui.dart';

import '../../engine/engine.dart';
import '../../ui/dock.dart';
import '../../ui/feedback.dart';
import '../../ui/keys.dart';
import '../../ui/sheet.dart';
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
    final viewer = context.viewer, model = viewer.redact, marked = model.spots.length, picked = model.picked;
    if (picked != null) return _pickedDock(context, viewer, picked);
    return Dock(
      id: 'redact',
      onDone: () => _done(context, viewer),
      above: marked == 0 ? _Hint(model.tool, isReading: viewer.reader.isReading(viewer.page)) : _Marked(viewer),
      children: [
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
          icon: Icons.insert_drive_file_outlined,
          label: 'Page',
          name: model.wholePage(viewer.page) == null ? 'Mark the whole page' : 'Take the page off',
          onPressed: () => model.toggleWhole(viewer.page),
        ),
      ],
    );
  }

  /// What can be done with one box.
  Widget _pickedDock(BuildContext context, ViewerModel viewer, RedactSpot spot) {
    final model = viewer.redact;
    return Dock(
      id: 'redact-picked',
      onDone: () => model.pick(null),
      children: [
        if (!spot.isBox)
          DockButton(
            icon: Icons.done_all_rounded,
            label: 'Everywhere',
            name: 'Mark these words everywhere',
            onPressed: () => _markEverywhere(context, model, spot),
          )
        else if (viewer.session.pageCount > 1)
          DockButton(
            icon: Icons.copy_all_rounded,
            label: 'Every page',
            name: 'Mark this place on every page',
            onPressed: () {
              model.onEveryPage(spot);
              say(context, 'Marked on every page', action: 'Undo', onAction: viewer.undo);
            },
          ),
        DockButton(
          icon: Icons.close_rounded,
          label: 'Take off',
          keys: 'Delete',
          name: 'Take the box off',
          onPressed: () => model.remove(spot),
        ),
      ],
    );
  }

  Future<void> _markEverywhere(BuildContext context, RedactModel model, RedactSpot spot) async {
    final others = await model.othersLike(spot);
    model.add(others);
    if (!context.mounted) return;
    say(
      context,
      others.isEmpty
          ? 'Nowhere else in this document'
          : 'Marked in ${count(others.length, 'more place')}. The same person or thing may also go by another name.',
    );
  }

  void _done(BuildContext context, ViewerModel viewer) {
    final marked = viewer.redact.spots.length, stays = Navigator.of(context).context;
    viewer.enter(ViewerMode.read);
    if (marked == 0) return;
    say(
      stays,
      '${count(marked, 'place is', 'places are')} marked, but nothing is removed yet.',
      action: 'Redact',
      onAction: () => applyRedactions(stays, viewer),
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint(this.tool, {required this.isReading});
  final RedactTool tool;
  final bool isReading;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: Gap.l, vertical: Gap.m),
    child: Text(
      tool == RedactTool.text && isReading
          ? 'Reading the words on this page…'
          : tool == RedactTool.text
          ? '${hasKeyboard ? 'Click' : 'Tap'} a word, or ${hasKeyboard ? 'drag' : 'swipe'} over more, to mark it.'
          : 'Drag a box over anything to mark it.',
      style: context.text.bodyMedium,
    ),
  );
}

/// How much is marked, and the button that everything here leads to.
class _Marked extends StatelessWidget {
  const _Marked(this.viewer);
  final ViewerModel viewer;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(Gap.xs, Gap.xs, Gap.s, Gap.xs),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: TextButton(
            onPressed: () => showMarked(context, viewer),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    '${count(viewer.redact.spots.length, 'place')} marked',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const Icon(Icons.expand_less_rounded, size: 20),
              ],
            ),
          ),
        ),
        const SizedBox(width: Gap.s),
        FilledButton(onPressed: () => applyRedactions(context, viewer), child: const Text('Redact')),
      ],
    ),
  );
}

/// Removes everything marked and says how it went. False if it failed.
Future<bool> applyRedactions(BuildContext context, ViewerModel viewer) async {
  // The dock this came from closes on the way, so talk through something that stays.
  context = Navigator.of(context).context;
  ScaffoldMessenger.of(context).hideCurrentSnackBar();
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
  if (report.attachments > 0 || report.trimmed.isNotEmpty || report.pictured.isNotEmpty) {
    return _showReport(context, viewer, report, 0);
  }
  viewer.sayDone(context, 'Hidden details removed. Save to finish.');
}

/// Says what is gone after redacting [boxes] places, or only removing hidden details.
Future<void> _showReport(BuildContext context, ViewerModel viewer, RedactionReport report, int boxes) {
  final pages = report.pictured, elsewhere = report.elsewhere, trimmed = report.trimmed;
  final painted = report.painted.length, onPictures = report.painted.toSet().toList(), unsearched = report.unsearched;
  return showSheet<void>(
    context,
    builder: (sheet) => SheetBody(
      title: boxes == 0 ? 'Hidden details removed' : 'Redacted ${count(boxes, 'place')}',
      children: [
        if (boxes > painted)
          _Line(
            Icons.verified_outlined,
            'Checked',
            'Paddlefish read the document again and found no text left under the boxes.',
            color: sheet.palette.good,
          ),
        // Nothing here may look settled that only the reader can judge.
        if (painted > 0)
          _Line(
            Icons.visibility_outlined,
            'Take a look at ${_pages(onPictures)}',
            '${painted == 1 ? 'One box covers' : '$painted boxes cover'} part of a picture. That part is gone for good, '
                'but only you can see whether it was enough.',
            color: sheet.palette.roeText,
          ),
        if (unsearched.isNotEmpty)
          _Line(
            Icons.image_search_rounded,
            "Pictures weren't searched",
            'Make sure that what you removed is not in a picture on ${_pages(unsearched)} as well.',
            color: sheet.palette.roeText,
          ),
        _Line(
          Icons.info_outline_rounded,
          boxes == 0 ? 'About the file' : 'Hidden details removed too',
          report.attachments == 0
              ? 'Author, dates and other things the file said about itself.'
              : 'Author, dates, and ${count(report.attachments, 'attached file')}.',
        ),
        if (trimmed.isNotEmpty)
          _Line(
            Icons.crop_rounded,
            'Beyond the edges',
            'Whatever was cropped off or hidden outside ${_pages(trimmed)}.',
          ),
        if (pages.isNotEmpty)
          _Line(
            Icons.image_outlined,
            pages.length == 1 ? 'Page ${pages.single} is now a picture' : '${_cap(_pages(pages))} are now pictures',
            'Parts could not be removed one by one. They look the same, but their text can no longer be selected.',
          ),
        if (elsewhere.isNotEmpty) ...[
          _Line(
            Icons.error_outline_rounded,
            elsewhere.length == 1 ? 'Some of it appears elsewhere' : '${elsewhere.length} things appear elsewhere',
            elsewhere.entries
                .take(4)
                .map((e) => '"${e.key}" on page ${e.value.take(5).join(', ')}${e.value.length > 5 ? ' and more' : ''}')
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
          child: Text(boxes == 0 ? 'Save a copy' : 'Save a redacted copy'),
        ),
        const SizedBox(height: Gap.s),
        TextButton(onPressed: () => Navigator.pop(sheet), child: const Text('Keep working')),
      ],
    ),
  );
}

/// "page 3", "pages 3, 5 and 9", or "30 pages".
String _pages(List<int> pages) => switch (pages) {
  [final one] => 'page $one',
  _ when pages.length > 8 => '${pages.length} pages',
  _ => 'pages ${pages.take(pages.length - 1).join(', ')} and ${pages.last}',
};

String _cap(String s) => s[0].toUpperCase() + s.substring(1);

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
