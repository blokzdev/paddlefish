import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart' hide PdfPoint, PdfRect;

import '../../ui/feedback.dart';
import '../../ui/sheet.dart';
import '../../ui/tokens.dart';
import '../markup/marks_list.dart';
import 'viewer_model.dart';

/// Contents in a sheet, for narrow screens.
Future<void> showContentsSheet(BuildContext context) {
  final viewer = context.viewer;
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (context) => ViewerScope(
      viewer: viewer,
      child: FractionallySizedBox(heightFactor: 0.86, child: ContentsPanel(onPicked: () => Navigator.pop(context))),
    ),
  );
}

enum _Tab { pages, outline, bookmarks, marks }

/// Ways around the document: page pictures, its outline, and the reader's own bookmarks.
class ContentsPanel extends StatefulWidget {
  const ContentsPanel({super.key, this.onPicked});
  final VoidCallback? onPicked;

  @override
  State<ContentsPanel> createState() => _ContentsPanelState();
}

class _ContentsPanelState extends State<ContentsPanel> {
  var _tab = _Tab.pages;

  void _go(VoidCallback move) {
    move();
    widget.onPicked?.call();
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Padding(
        padding: EdgeInsets.fromLTRB(Gap.l, widget.onPicked == null ? Gap.m : 0, Gap.l, Gap.m),
        child: Segments(
          options: const {_Tab.pages: 'Pages', _Tab.outline: 'Outline', _Tab.bookmarks: 'Saved', _Tab.marks: 'Marks'},
          value: _tab,
          onChanged: (v) => setState(() => _tab = v),
        ),
      ),
      Expanded(
        child: switch (_tab) {
          _Tab.pages => _Pages(go: _go),
          _Tab.outline => _Outline(go: _go),
          _Tab.bookmarks => _Bookmarks(go: _go),
          _Tab.marks => MarksList(go: _go),
        },
      ),
    ],
  );
}

typedef _Go = void Function(VoidCallback move);

class _Pages extends StatefulWidget {
  const _Pages({required this.go});
  final _Go go;

  @override
  State<_Pages> createState() => _PagesState();
}

class _PagesState extends State<_Pages> {
  static const _tile = 176.0;
  ScrollController? _scroll;

  @override
  void dispose() {
    _scroll?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final viewer = context.viewer, session = viewer.session;
    return LayoutBuilder(
      builder: (context, box) {
        final columns = (box.maxWidth / 150).floor().clamp(2, 5);
        final scroll = _scroll ??= ScrollController(
          initialScrollOffset: ((viewer.page - 1) ~/ columns * _tile - box.maxHeight / 3).clamp(
            0,
            ((session.pageCount / columns).ceil() * _tile - box.maxHeight).clamp(0, double.infinity),
          ),
        );
        return GridView.builder(
          controller: scroll,
          padding: EdgeInsets.fromLTRB(Gap.l, Gap.xs, Gap.l, Gap.xl + MediaQuery.paddingOf(context).bottom),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisExtent: _tile,
            crossAxisSpacing: Gap.m,
          ),
          itemCount: session.pageCount,
          itemBuilder: (context, i) => PagePreview(
            document: session.document,
            number: i + 1,
            current: i + 1 == viewer.page,
            marked: viewer.bookmarks.contains(i + 1),
            onTap: () => widget.go(() => viewer.goTo(i + 1)),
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
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(Gap.xs),
              child: PdfPageView(
                document: document,
                pageNumber: number,
                maximumDpi: 100,
                decoration: BoxDecoration(
                  color: Colors.white,
                  border: Border.all(
                    color: current ? context.palette.roe : context.palette.hairline,
                    width: current ? 2.5 : 1,
                  ),
                ),
              ),
            ),
          ),
          SizedBox(
            height: 24,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  '$number',
                  style: context.text.labelSmall!.copyWith(
                    color: current ? context.palette.roeText : context.palette.quiet,
                    fontWeight: current ? FontWeight.w700 : null,
                  ),
                ),
                if (marked) Icon(Icons.bookmark_rounded, size: 14, color: context.palette.roe),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

class _Outline extends StatefulWidget {
  const _Outline({required this.go});
  final _Go go;

  @override
  State<_Outline> createState() => _OutlineState();
}

class _OutlineState extends State<_Outline> {
  PdfDocument? _document;
  Future<List<PdfOutlineNode>>? _outline;
  final _closed = <PdfOutlineNode>{};

  @override
  Widget build(BuildContext context) {
    final viewer = context.viewer;
    if (_document != viewer.session.document) {
      _document = viewer.session.document;
      _outline = _document!.loadOutline();
    }
    return FutureBuilder(
      future: _outline,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Notice(icon: Icons.toc_rounded, title: 'The outline is damaged', body: 'The pages still work.');
        }
        if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
        final rows = <(PdfOutlineNode, int)>[];
        void add(List<PdfOutlineNode> nodes, int depth) {
          for (final n in nodes) {
            rows.add((n, depth));
            if (!_closed.contains(n)) add(n.children, depth + 1);
          }
        }

        add(snapshot.data!, 0);
        if (rows.isEmpty) {
          return const Notice(
            icon: Icons.toc_rounded,
            title: 'No outline',
            body: "This document's author didn't add one. Bookmarks can stand in for it.",
          );
        }
        return ListView.builder(
          padding: EdgeInsets.only(bottom: Gap.xl + MediaQuery.paddingOf(context).bottom),
          itemCount: rows.length,
          itemBuilder: (context, i) {
            final (node, depth) = rows[i];
            final page = node.dest?.pageNumber;
            return InkWell(
              onTap: node.dest == null ? null : () => widget.go(() => viewer.pdf.goToDest(node.dest)),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Padding(
                  padding: EdgeInsets.only(left: Gap.s + depth.clamp(0, 6) * Gap.l, right: Gap.l),
                  child: Row(
                    children: [
                      SizedBox.square(
                        dimension: 48,
                        child: node.children.isEmpty
                            ? null
                            : IconButton(
                                tooltip: _closed.contains(node) ? 'Expand' : 'Collapse',
                                onPressed: () => setState(() {
                                  if (!_closed.remove(node)) _closed.add(node);
                                }),
                                icon: Icon(
                                  _closed.contains(node) ? Icons.chevron_right_rounded : Icons.expand_more_rounded,
                                ),
                              ),
                      ),
                      Expanded(
                        child: Text(
                          node.title.trim().isEmpty ? 'Untitled' : node.title.trim(),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: depth == 0 ? context.text.titleSmall : context.text.bodyMedium,
                        ),
                      ),
                      if (page != null) Text('$page', style: context.text.bodySmall),
                    ],
                  ),
                ),
              ),
            );
          },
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
      return const Notice(
        icon: Icons.bookmark_outline_rounded,
        title: 'No bookmarks yet',
        body: 'Open the menu on any page you want to find again and choose Bookmark.',
      );
    }
    return ListView(
      children: [
        for (final page in marks)
          ListTile(
            contentPadding: const EdgeInsets.only(left: Gap.xl, right: Gap.s),
            leading: Icon(Icons.bookmark_rounded, color: context.palette.roe),
            title: Text('Page $page'),
            trailing: IconButton(
              tooltip: 'Remove bookmark on page $page',
              onPressed: () => viewer.toggleBookmark(page),
              icon: const Icon(Icons.close_rounded),
            ),
            onTap: () => go(() => viewer.goTo(page)),
          ),
      ],
    );
  }
}
