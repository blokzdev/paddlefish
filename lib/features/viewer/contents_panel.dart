import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart' hide PdfPoint, PdfRect;

import '../../ui/feedback.dart';
import '../../ui/following_list.dart';
import '../../ui/keys.dart';
import '../../ui/sheet.dart';
import '../../ui/tokens.dart';
import '../markup/marks_list.dart';
import 'bar_room.dart';
import 'view_options.dart' show organizePages;
import 'viewer_model.dart';

/// Contents over the pages, for screens that have no room beside them. A card at [from] if there is space for one.
Future<void> showContentsSheet(BuildContext context, {Rect? from}) {
  final viewer = context.viewer;
  return showSheet<void>(
    context,
    from: from,
    width: 360,
    builder: (context) => ViewerScope(
      viewer: viewer,
      child: UntilWide(
        onWide: () => viewer.panel ? null : viewer.togglePanel(),
        // As tall whatever it lists, or its tabs would move as they are tapped.
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: context.isRoomy ? 640 : double.infinity),
          child: FractionallySizedBox(
            heightFactor: context.isRoomy ? 1 : 0.86,
            child: ContentsPanel(onPicked: () => Navigator.pop(context)),
          ),
        ),
      ),
    ),
  );
}

/// Ways around the document: its chapters, pictures of its pages, the reader's bookmarks, and marks.
class ContentsPanel extends StatelessWidget {
  const ContentsPanel({super.key, this.onPicked});
  final VoidCallback? onPicked;

  @override
  Widget build(BuildContext context) {
    final viewer = context.viewer, chapters = viewer.chapters ?? const [];
    // Chapters are the best way in, but many documents have none.
    final tabs = [
      for (final t in ContentsTab.values)
        if (t != ContentsTab.chapters || chapters.isNotEmpty) t,
    ];
    final tab = tabs.contains(viewer.contentsTab) ? viewer.contentsTab! : tabs.first;
    void go(VoidCallback move) {
      viewer.moves.jump(move);
      onPicked?.call();
    }

    return Column(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(Gap.m, onPicked == null ? Gap.m : 0, Gap.m, Gap.m),
          child: Segments(options: {for (final t in tabs) t: t.label}, value: tab, onChanged: viewer.showTab),
        ),
        Expanded(
          child: switch (tab) {
            ContentsTab.chapters => _Chapters(go: go),
            ContentsTab.pages => Column(
              children: [
                Expanded(child: _Pages(go: go)),
                Divider(height: 1, color: context.palette.hairline),
                SafeArea(
                  top: false,
                  child: TextButton.icon(
                    onPressed: () {
                      final page = viewer.desk.currentContext!;
                      onPicked?.call();
                      organizePages(page, viewer);
                    },
                    icon: const Icon(Icons.grid_view_rounded),
                    label: const Text('Organize pages'),
                  ),
                ),
              ],
            ),
            ContentsTab.bookmarks => _Bookmarks(go: go),
            ContentsTab.marks => MarksList(go: go),
          },
        ),
      ],
    );
  }
}

typedef _Go = void Function(VoidCallback move);

class _Pages extends StatefulWidget {
  const _Pages({required this.go});
  final _Go go;

  @override
  State<_Pages> createState() => _PagesState();
}

class _PagesState extends State<_Pages> {
  ScrollController? _scroll;
  int? _shown;

  @override
  void dispose() {
    _scroll?.dispose();
    super.dispose();
  }

  /// Keeps the page being read in sight.
  void _follow(double row, double tile) {
    final position = _scroll!.position;
    if (row >= position.pixels && row + tile <= position.pixels + position.viewportDimension) return;
    final to = (row - position.viewportDimension / 3).clamp(0.0, position.maxScrollExtent);
    MediaQuery.disableAnimationsOf(context)
        ? _scroll!.jumpTo(to)
        : _scroll!.animateTo(to, duration: Motion.quick, curve: Motion.curve);
  }

  @override
  Widget build(BuildContext context) {
    final viewer = context.viewer, session = viewer.session;
    return LayoutBuilder(
      builder: (context, box) {
        final columns = (box.maxWidth / 150).floor().clamp(2, 5);
        final tile = 152 + PagePreview.labelHeight(context);
        final row = (viewer.page - 1) ~/ columns * tile;
        final scroll = _scroll ??= ScrollController(
          initialScrollOffset: (row - box.maxHeight / 3).clamp(
            0,
            ((session.pageCount / columns).ceil() * tile - box.maxHeight).clamp(0, double.infinity),
          ),
        );
        if (_shown != null && _shown != viewer.page) {
          WidgetsBinding.instance.addPostFrameCallback((_) => mounted && scroll.hasClients ? _follow(row, tile) : null);
        }
        _shown = viewer.page;
        return GridView.builder(
          controller: scroll,
          padding: EdgeInsets.fromLTRB(Gap.l, Gap.xs, Gap.l, Gap.xl + MediaQuery.paddingOf(context).bottom),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisExtent: tile,
            crossAxisSpacing: Gap.m,
          ),
          itemCount: session.pageCount,
          itemBuilder: (context, i) => PagePreview(
            document: session.document,
            number: i + 1,
            current: i + 1 == viewer.page,
            marked: viewer.bookmarks.contains(i + 1),
            onTap: () => widget.go(() => viewer.moves.goTo(i + 1)),
          ),
        );
      },
    );
  }
}

/// A small picture of one page with its number underneath.
class PagePreview extends StatelessWidget {
  const PagePreview({
    super.key,
    required this.document,
    required this.number,
    required this.onTap,
    this.current = false,
    this.marked = false,
  });
  final PdfDocument document;
  final int number;
  final bool current, marked;
  final VoidCallback onTap;

  static double labelHeight(BuildContext context) => MediaQuery.textScalerOf(context).scale(20) + Gap.s;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: current,
    label: 'Page $number${marked ? ', bookmarked' : ''}',
    excludeSemantics: true,
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(Corner.s),
      child: Column(
        // Short pages stand on their number, so it is clear which one it belongs to.
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Flexible(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(Gap.xs, Gap.xs, Gap.xs, 0),
              child: AspectRatio(
                aspectRatio: document.pages[number - 1].width / document.pages[number - 1].height,
                child: Container(
                  foregroundDecoration: BoxDecoration(
                    border: Border.all(
                      color: current ? context.palette.roe : context.palette.hairline,
                      width: current ? 3 : 1,
                    ),
                  ),
                  color: Colors.white,
                  child: PdfPageView(
                    document: document,
                    pageNumber: number,
                    maximumDpi: 100,
                    decoration: const BoxDecoration(color: Colors.white),
                  ),
                ),
              ),
            ),
          ),
          SizedBox(
            height: labelHeight(context),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: Gap.s),
                  decoration: BoxDecoration(
                    color: current ? context.colors.secondaryContainer : null,
                    borderRadius: BorderRadius.circular(Corner.s),
                  ),
                  child: Text(
                    '$number',
                    style: context.text.labelMedium!.copyWith(
                      color: current ? context.colors.onSecondaryContainer : context.palette.quiet,
                    ),
                  ),
                ),
                if (marked) Icon(Icons.bookmark_rounded, size: 16, color: context.palette.roe),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

class _Chapters extends StatefulWidget {
  const _Chapters({required this.go});
  final _Go go;

  @override
  State<_Chapters> createState() => _ChaptersState();
}

class _ChaptersState extends State<_Chapters> {
  final _closed = <PdfOutlineNode>{};
  ViewerModel? _viewer;
  int? _current;
  List<ChapterRow> _rows = const [];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final viewer = context.viewer;
    _viewer?.pdf.removeListener(_scrolled);
    _viewer = viewer..pdf.addListener(_scrolled);
    _list();
  }

  @override
  void dispose() {
    _viewer?.pdf.removeListener(_scrolled);
    super.dispose();
  }

  void _list() {
    _rows = _viewer!.chapterRows(without: _closed);
    _current = _viewer!.chapterAt(_rows);
  }

  void _scrolled() {
    final now = _viewer!.chapterAt(_rows);
    if (now == _current) return;
    // The view can move while it is being laid out.
    WidgetsBinding.instance
      ..addPostFrameCallback((_) => mounted ? setState(() => _current = now) : null)
      ..scheduleFrame();
  }

  @override
  Widget build(BuildContext context) {
    final nested = _rows.any((r) => r.node.children.isNotEmpty);
    return FollowingList(
      count: _rows.length,
      follow: _current,
      padding: EdgeInsets.only(bottom: Gap.xl + MediaQuery.paddingOf(context).bottom),
      item: (context, i) {
        final (:node, :depth, :page, down: _) = _rows[i];
        final current = i == _current, open = !_closed.contains(node);
        return Semantics(
          button: page != null,
          selected: current,
          child: Material(
            color: current ? context.colors.primaryContainer : Colors.transparent,
            child: InkWell(
              onTap: page == null
                  ? null
                  : () => widget.go(() {
                      _viewer!.moves.follow(node.dest);
                      _scrolled(); // It may have been in sight.
                    }),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Padding(
                  padding: EdgeInsets.only(left: Gap.s + depth.clamp(0, 6) * Gap.l, right: Gap.l),
                  child: Row(
                    children: [
                      SizedBox.square(
                        dimension: nested ? 48 : Gap.l,
                        child: node.children.isEmpty
                            ? null
                            : IconButton(
                                tooltip: open ? 'Collapse' : 'Expand',
                                onPressed: () => setState(() {
                                  if (!_closed.remove(node)) _closed.add(node);
                                  _list();
                                }),
                                icon: Icon(open ? Icons.expand_more_rounded : Icons.chevron_right_rounded),
                              ),
                      ),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: Gap.s),
                          child: Text(
                            chapterTitle(node),
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: depth == 0 ? context.text.titleSmall : context.text.bodyMedium,
                          ),
                        ),
                      ),
                      if (page != null) ...[
                        const SizedBox(width: Gap.m),
                        Text('$page', semanticsLabel: 'Page $page', style: context.text.bodySmall),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _Bookmarks extends StatelessWidget {
  const _Bookmarks({required this.go});
  final _Go go;

  @override
  Widget build(BuildContext context) {
    final viewer = context.viewer, marks = viewer.bookmarks;
    if (marks.isEmpty) {
      return Notice(
        icon: Icons.bookmark_outline_rounded,
        title: 'No bookmarks yet',
        body: !viewer.canBookmark
            ? 'Save this PDF before adding bookmarks.'
            : BarRoom.of(context, viewer).bookmark
            ? 'To add one, ${tap.toLowerCase()} the bookmark icon at the top.'
            : 'To add one, open the menu and choose "Add bookmark".',
      );
    }
    return ListView(
      padding: EdgeInsets.only(bottom: Gap.xl + MediaQuery.paddingOf(context).bottom),
      children: [
        for (final page in marks)
          ListTile(
            key: ValueKey(page),
            contentPadding: const EdgeInsets.only(left: Gap.xl, right: Gap.s),
            leading: Icon(Icons.bookmark_rounded, color: context.palette.roe),
            title: Text('Page $page'),
            subtitle: _About(page),
            trailing: IconButton(
              tooltip: 'Remove bookmark on page $page',
              onPressed: () {
                viewer.toggleBookmark(page);
                say(context, 'Bookmark removed', action: 'Undo', onAction: () => viewer.toggleBookmark(page));
              },
              icon: const Icon(Icons.close_rounded),
            ),
            onTap: () => go(() => viewer.moves.goTo(page)),
          ),
      ],
    );
  }
}

/// A line that says what a page is about: the chapter it is in, or how it begins.
class _About extends StatefulWidget {
  const _About(this.page);
  final int page;

  @override
  State<_About> createState() => _AboutState();
}

class _AboutState extends State<_About> {
  late final Future<String> _line = _find();

  Future<String> _find() async {
    final viewer = context.viewer, rows = viewer.chapterRows();
    final chapter = rows.lastIndexWhere((r) => r.page != null && r.page! <= widget.page);
    if (chapter >= 0) return chapterTitle(rows[chapter].node);
    final text = await viewer.session.document.pages[widget.page - 1].loadText();
    return text?.fullText.split('\n').map((l) => l.trim()).firstWhere((l) => l.length > 2, orElse: () => '') ?? '';
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _line,
    builder: (context, line) =>
        Text(line.data?.isNotEmpty == true ? line.data! : ' ', maxLines: 1, overflow: TextOverflow.ellipsis),
  );
}
