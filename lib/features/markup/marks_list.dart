import 'package:material_ui/material_ui.dart';

import '../../engine/engine.dart';
import '../../l10n/l10n.dart';
import '../../ui/feedback.dart';
import '../../ui/tokens.dart';
import '../viewer/viewer_model.dart';
import 'text_lines.dart';
import 'tools.dart';

/// Every mark in the document, in page order, with what it says or covers.
class MarksList extends StatefulWidget {
  const MarksList({super.key, required this.go});
  final void Function(VoidCallback move) go;

  @override
  State<MarksList> createState() => _MarksListState();
}

class _MarksListState extends State<MarksList> {
  List<(Markup, String)>? _marks;
  Object? _error;
  int _revision = -1, _generation = -1;

  /// Reads page by page, so a long document fills in as it goes.
  Future<void> _load(ViewerModel viewer) async {
    final session = viewer.session, revision = _revision;
    final found = <(Markup, String)>[];
    try {
      for (var page = 1; page <= session.pageCount; page++) {
        final marks = [...await session.loadMarks(page)]..sort((a, b) => b.rect.top.compareTo(a.rect.top));
        for (final m in marks) {
          final covered = m.type.isTextMark ? wordsUnder(await viewer.markup.loadText(page), m.quads) : '';
          found.add((m, covered));
        }
        if (!mounted || revision != _revision) return;
        if (marks.isNotEmpty) setState(() => _marks = [...found]);
      }
      setState(() => _marks = found);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final viewer = context.viewer, session = viewer.session;
    if (_revision != session.revision || _generation != session.generation) {
      _revision = session.revision;
      _generation = session.generation;
      _load(viewer);
    }
    if (_error != null) {
      return Notice(
        icon: Icons.error_outline_rounded,
        title: l10n.theAnnotationsCouldNotLoaded,
        body: explain(_error!),
      );
    }
    final marks = _marks;
    if (marks == null) return const Center(child: CircularProgressIndicator());
    if (marks.isEmpty) {
      return Notice(
        icon: Icons.draw_outlined,
        title: l10n.noAnnotationsYet,
        body: l10n.highlightsDrawingsCommentsListedHere,
      );
    }
    return ListView.builder(
      padding: EdgeInsets.only(bottom: Gap.xl + MediaQuery.paddingOf(context).bottom),
      itemCount: marks.length,
      itemBuilder: (context, i) {
        final (m, covered) = marks[i];
        final heading = i == 0 || marks[i - 1].$1.page != m.page;
        final words = m.text.isNotEmpty ? m.text : covered, date = m.modified;
        final details = [
          if (words.isNotEmpty) m.type.label,
          if (m.author.isNotEmpty) m.author,
          if (date != null) MaterialLocalizations.of(context).formatShortDate(date),
        ].join(' · ');
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (heading)
              Padding(
                padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.l, Gap.xl, Gap.xs),
                child: Text(
                  l10n.pageNumber(m.page),
                  style: context.text.labelMedium!.copyWith(color: context.palette.quiet),
                ),
              ),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: Gap.xl),
              leading: Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: Color(0xFF000000 | m.color).withValues(alpha: 0.28),
                  borderRadius: BorderRadius.circular(Corner.s),
                ),
                child: Icon(_iconOf(m.type), size: 20),
              ),
              title: Text(
                words.isEmpty ? m.type.label : words,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: context.text.bodyMedium,
              ),
              subtitle: details.isEmpty
                  ? null
                  : Text([if (m.hasComment && covered.isNotEmpty) '“${_short(covered)}”', details].join('\n')),
              onTap: () => widget.go(() {
                viewer.moves.reveal(m.page, m.rect);
                viewer.markup.select(m);
              }),
            ),
          ],
        );
      },
    );
  }

  static String _short(String words) => words.length > 80 ? '${words.substring(0, 80).trimRight()}…' : words;

  static IconData _iconOf(MarkupType type) => switch (type) {
    MarkupType.stamp => Icons.approval_outlined,
    MarkupType.signature => Icons.gesture_rounded,
    _ => MarkTool.forType(type)?.icon ?? Icons.image_outlined,
  };
}
