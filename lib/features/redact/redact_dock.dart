import 'package:collection/collection.dart';
import 'package:material_ui/material_ui.dart';

import '../../engine/engine.dart';
import '../../l10n/l10n.dart';
import '../../ui/dock.dart';
import '../../ui/feedback.dart';
import '../../ui/keys.dart';
import '../../ui/sheet.dart';
import '../../ui/tokens.dart';
import '../viewer/viewer_model.dart';
import 'find_sheet.dart';
import 'redact_model.dart';

/// "1 box", "4 boxes".
class RedactDock extends StatelessWidget {
  const RedactDock({super.key});

  @override
  Widget build(BuildContext context) {
    final viewer = context.viewer, model = viewer.redact, marked = model.spots.length, picked = model.picked;
    if (picked != null) return _pickedDock(context, viewer, picked);
    return Dock(
      id: 'redact',
      onDone: () => _done(context, viewer),
      above: marked == 0 ? DockHint(_hint(viewer)) : _Marked(viewer),
      children: [
        DockButton(icon: Icons.manage_search_rounded, label: l10n.find, onPressed: () => showFind(context, viewer)),
        DockButton(
          icon: Icons.text_fields_rounded,
          label: l10n.text,
          selected: model.tool == RedactTool.text,
          onPressed: () => model.tool = RedactTool.text,
        ),
        DockButton(
          icon: Icons.crop_square_rounded,
          label: l10n.area,
          selected: model.tool == RedactTool.area,
          onPressed: () => model.tool = RedactTool.area,
        ),
        DockButton(
          icon: Icons.insert_drive_file_outlined,
          label: l10n.page,
          name: model.wholePage(viewer.moves.largest) == null ? l10n.markTheWholePage : l10n.unmarkThePage,
          onPressed: () => model.toggleWhole(viewer.moves.largest),
        ),
      ],
    );
  }

  static String _hint(ViewerModel viewer) {
    if (viewer.redact.tool == RedactTool.area) return l10n.dragMarkArea;
    if (viewer.reader.isReading(viewer.page)) return l10n.recognizingThisPage;
    return l10n.markWords(way);
  }

  /// What can be done with one box.
  Widget _pickedDock(BuildContext context, ViewerModel viewer, RedactSpot spot) {
    final model = viewer.redact;
    return Dock(
      id: 'redact-picked',
      onClose: () => model.pick(null),
      children: [
        if (!spot.isBox)
          DockButton(
            icon: Icons.done_all_rounded,
            label: l10n.markAll,
            name: l10n.markTheseWordsEverywhere,
            onPressed: () => _markEverywhere(context, model, spot),
          )
        else if (viewer.session.pageCount > 1)
          DockButton(
            icon: Icons.copy_all_rounded,
            label: l10n.allPages,
            name: l10n.markPlaceEveryPage,
            onPressed: () {
              model.onEveryPage(spot);
              say(context, l10n.markedOnEveryPage, action: l10n.undo, onAction: viewer.undo);
            },
          ),
        DockButton(
          icon: Icons.remove_circle_outline_rounded,
          label: l10n.unmark,
          keys: 'Delete',
          name: l10n.unmarkThisPlace,
          onPressed: () => model.remove(spot),
        ),
      ],
    );
  }

  Future<void> _markEverywhere(BuildContext context, RedactModel model, RedactSpot spot) async {
    final others = await model.othersLike(spot);
    model.add(others);
    if (!context.mounted) return;
    say(context, others.isEmpty ? l10n.noOtherOccurrences : l10n.markedMore(others.length));
  }

  void _done(BuildContext context, ViewerModel viewer) {
    final marked = viewer.redact.spots.length, stays = Navigator.of(context).context;
    viewer.enter(ViewerMode.read);
    if (marked == 0) return;
    say(stays, l10n.markedNotRedacted(marked), action: l10n.redact, onAction: () => applyRedactions(stays, viewer));
  }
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
                    l10n.placesMarked(viewer.redact.spots.length),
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
        FilledButton(onPressed: () => applyRedactions(context, viewer), child: Text(l10n.redact)),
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
  final report = await attemptSlowly(context, l10n.redacting, viewer.redact.apply);
  if (report == null) return false;
  viewer.enter(ViewerMode.read);
  if (context.mounted) await _showReport(context, viewer, report, boxes);
  return true;
}

/// Takes out what the document says without showing it.
Future<void> removeHiddenDetails(BuildContext context, ViewerModel viewer) async {
  final report = await attemptSlowly(context, l10n.removingHiddenData, () => viewer.session.redact(null));
  if (report == null || !context.mounted) return;
  if (report.attachments > 0 || report.links > 0 || report.trimmed.isNotEmpty || report.pictured.isNotEmpty) {
    return _showReport(context, viewer, report, 0);
  }
  viewer.sayDone(context, l10n.hiddenDataRemovedSaveFinish);
}

/// Says what is gone after redacting [boxes] places, or only removing hidden details.
Future<void> _showReport(BuildContext context, ViewerModel viewer, RedactionReport report, int boxes) {
  final pages = report.pictured, elsewhere = report.elsewhere, trimmed = report.trimmed;
  final painted = report.painted.length, onPictures = report.painted.toSet().toList(), unsearched = report.unsearched;
  final also = [
    l10n.authorDatesOtherDocumentData,
    if (report.attachments > 0) l10n.attachedFiles(report.attachments),
    if (report.links > 0) l10n.redactedLinks(report.links),
    if (trimmed.isNotEmpty) l10n.trimmedOn(trimmed.length, pageList(trimmed)),
  ].join(' ');
  return showSheet<void>(
    context,
    builder: (sheet) => SheetBody(
      title: boxes == 0 ? l10n.hiddenDataRemoved : l10n.redactedPlaces(boxes),
      // In sight however long the report is, as nothing is saved yet.
      footer: FooterRow(
        aside: TextButton(onPressed: () => Navigator.pop(sheet), child: Text(l10n.close)),
        child: FilledButton(
          onPressed: () {
            Navigator.pop(sheet);
            viewer.saveCopy(context);
          },
          child: Text(boxes == 0 ? l10n.saveACopy : l10n.saveARedactedCopy, textAlign: TextAlign.center),
        ),
      ),
      children: [
        // What only the reader can judge comes first, and never looks settled.
        if (elsewhere.isNotEmpty) ...[
          _Line(
            Icons.error_outline_rounded,
            l10n.alsoFoundElsewhere,
            elsewhere.entries.take(4).map((e) => l10n.foundOn(e.value.length, pageList(e.value), e.key)).join('\n'),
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
                child: Text(l10n.markThese),
              ),
            ),
          ),
        ],
        if (painted > 0)
          _Line(
            Icons.visibility_outlined,
            l10n.checkPages(onPictures.length, pageList(onPictures)),
            painted == 1 ? l10n.partPictureRemovedMakeSure : l10n.pictureParts(painted),
            color: sheet.palette.roeText,
          ),
        if (unsearched.isNotEmpty)
          _Line(
            Icons.image_search_rounded,
            l10n.picturesDrawingsWereNotSearched,
            l10n.checkPicturesOn(unsearched.length, pageList(unsearched)),
            color: sheet.palette.roeText,
          ),
        if (boxes > painted)
          _Line(Icons.verified_outlined, l10n.verified, l10n.noTextRemainsRedactedPlaces, color: sheet.palette.good),
        _Line(Icons.info_outline_rounded, boxes == 0 ? l10n.removed : l10n.alsoRemoved, also),
        if (pages.isNotEmpty)
          _Line(
            Icons.image_outlined,
            l10n.becamePictures(pages.length, pageList(pages)),
            l10n.theTextPictureCannotSelected,
          ),
      ],
    ),
  );
}

/// "3", "3 to 5 and 9" written as "3–5 and 9", or as many as can be taken in at a glance "and 14 more".
String pageList(List<int> pages) {
  final runs = <(int, int)>[];
  for (final n in pages.sorted((a, b) => a - b)) {
    if (runs.lastOrNull case (final first, final last)? when n <= last + 1) {
      runs.last = (first, n);
    } else {
      runs.add((n, n));
    }
  }
  final shown = [
    for (final (first, last) in runs)
      ...last == first
          ? ['$first']
          : last == first + 1
          ? ['$first', '$last']
          : ['$first–$last'],
  ];
  if (shown.length == 1) return shown.single;
  if (shown.length <= 8) return l10n.andLast(shown.take(shown.length - 1).join(', '), shown.last);
  final told = runs.take(7).toList();
  return l10n.andMore(
    [for (final (first, last) in told) first == last ? '$first' : '$first–$last'].join(', '),
    pages.length - told.fold(0, (n, r) => n + r.$2 - r.$1 + 1),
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
