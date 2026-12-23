import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/files.dart';
import '../../core/library.dart';
import '../../core/services.dart';
import '../../ui/feedback.dart';
import '../../ui/mark.dart';
import '../../ui/sheet.dart';
import '../../ui/takes_focus.dart';
import '../../ui/tokens.dart';
import '../document/document_page.dart';
import '../document/session.dart';
import '../scan/camera_scan.dart';
import '../settings/settings_page.dart';
import '../tools/combine_page.dart';
import '../tools/incoming.dart';

/// Home: the documents you have opened, and a way to open another.
class LibraryPage extends StatefulWidget {
  const LibraryPage({super.key});

  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  final _query = TextEditingController();
  bool _searching = false, _starredOnly = false;
  late List<RecoveredDocument> _recovered = RecoveredDocument.all(context.services.folders);

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final picked = await attempt(context, () => context.services.files.pick(FileKind.pdf));
    if (picked != null && picked.isNotEmpty) await _open(picked.first);
  }

  Future<void> _open(DocumentSource source, {RecoveredDocument? recovered}) async {
    if (!mounted) return;
    await Navigator.push(context, DocumentPage.route(source, recovered: recovered));
    if (mounted) setState(() => _recovered = RecoveredDocument.all(context.services.folders));
  }

  /// Starts a new document from files the user picks.
  Future<void> _make({Rect? from}) async {
    final choice = await showChoices<FileKind? Function()>(
      context,
      from: from,
      title: 'Make a PDF',
      choices: [
        if (context.services.files.canScan)
          SheetChoice(() => null, Icons.document_scanner_outlined, 'Scan paper', detail: 'With the camera'),
        SheetChoice(
          () => FileKind.pdf,
          Icons.library_add_outlined,
          'Combine PDFs',
          detail: 'Add pictures too, in any order',
        ),
        SheetChoice(() => FileKind.image, Icons.image_outlined, 'From pictures', detail: 'One picture to a page'),
      ],
    );
    if (choice == null || !mounted) return;
    final kind = choice();
    if (kind == null) return _scan();
    final sources = await attempt(context, () => context.services.files.pick(kind, many: true));
    if (sources == null || sources.isEmpty || !mounted) return;
    final files = await attemptSlowly(context, 'Getting files', () => Incoming.takeAll(context, kind, sources));
    if (files == null || files.isEmpty || !mounted) return;
    await Navigator.push(context, CombinePage.route(files));
  }

  Future<void> _scan() async {
    final path = await scanPaper(context);
    if (path == null || !mounted) return;
    final saved = await saveScan(context, path);
    if (saved != null) await _open(saved);
  }

  void _endSearch() => setState(() {
    _searching = false;
    _query.clear();
  });

  @override
  Widget build(BuildContext context) {
    final library = context.services.library;
    return ListenableBuilder(
      listenable: Listenable.merge([library, _query]),
      builder: (context, _) {
        final all = library.entries;
        final words = _query.text.toLowerCase().trim();
        final shown = [
          for (final e in all)
            if ((!_starredOnly || e.starred) && e.source.name.toLowerCase().contains(words)) e,
        ];
        return PopScope(
          canPop: !_searching,
          onPopInvokedWithResult: (popped, _) => popped ? null : _endSearch(),
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.keyO, control: true): _pick,
              const SingleActivator(LogicalKeyboardKey.keyN, control: true): _make,
              if (all.isNotEmpty)
                const SingleActivator(LogicalKeyboardKey.keyF, control: true): () => setState(() => _searching = true),
              if (_searching) const SingleActivator(LogicalKeyboardKey.escape): _endSearch,
            },
            child: Focus(
              autofocus: true,
              skipTraversal: true,
              child: Scaffold(
                floatingActionButton: all.isEmpty || _searching
                    ? null
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Builder(
                            builder: (button) => FloatingActionButton(
                              heroTag: 'make',
                              tooltip: 'Make a PDF',
                              backgroundColor: context.palette.raised,
                              foregroundColor: context.colors.primary,
                              onPressed: () => _make(from: button.place),
                              child: const Icon(Icons.add_rounded),
                            ),
                          ),
                          const SizedBox(width: Gap.m),
                          FloatingActionButton.extended(
                            heroTag: 'open',
                            onPressed: _pick,
                            icon: const Icon(Icons.folder_open_rounded),
                            label: const Text('Open PDF'),
                          ),
                        ],
                      ),
                body: SafeArea(
                  bottom: false,
                  child: CustomScrollView(
                    slivers: [
                      SliverToBoxAdapter(child: _searching ? _searchBar(context) : _header(context, all.isNotEmpty)),
                      for (final r in _recovered) SliverToBoxAdapter(child: _recoveredCard(context, r)),
                      if (all.isEmpty)
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: Notice(
                            leading: const PaddlefishMark(size: 112),
                            title: 'Open your first PDF',
                            body: 'Read it, mark it up, fill it in and sign it. Everything stays on this device.',
                            actions: [
                              FilledButton.icon(
                                onPressed: _pick,
                                icon: const Icon(Icons.folder_open_rounded),
                                label: const Text('Open PDF'),
                              ),
                              Builder(
                                builder: (button) => TextButton(
                                  onPressed: () => _make(from: button.place),
                                  child: const Text('Make a PDF'),
                                ),
                              ),
                            ],
                          ),
                        )
                      else ...[
                        SliverToBoxAdapter(child: _filters(context)),
                        if (shown.isEmpty)
                          SliverFillRemaining(
                            hasScrollBody: false,
                            child: Notice(
                              icon: words.isEmpty ? Icons.star_outline_rounded : Icons.search_off_rounded,
                              title: words.isEmpty ? 'No starred documents' : 'No matches',
                              body: words.isEmpty
                                  ? 'Star the ones you come back to. They stay easy to find here.'
                                  : 'Nothing you have opened has "${_query.text.trim()}" in its name.',
                            ),
                          )
                        else
                          SliverPadding(
                            padding: EdgeInsets.fromLTRB(
                              Gap.l,
                              Gap.s,
                              Gap.l,
                              Gap.xxl * 3 + MediaQuery.paddingOf(context).bottom,
                            ),
                            sliver: SliverGrid.builder(
                              gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                                maxCrossAxisExtent: 210,
                                mainAxisSpacing: Gap.xl,
                                crossAxisSpacing: Gap.l,
                                mainAxisExtent:
                                    208 + MediaQuery.textScalerOf(context).scale(DocumentCard.roomy(context) ? 96 : 78),
                              ),
                              itemCount: shown.length,
                              itemBuilder: (context, i) => DocumentCard(
                                entry: shown[i],
                                onOpen: () => _open(shown[i].source),
                                onMore: (from) => _more(shown[i], from),
                              ),
                            ),
                          ),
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

  Widget _header(BuildContext context, bool hasDocuments) => Padding(
    padding: const EdgeInsets.fromLTRB(Gap.l, Gap.m, Gap.s, Gap.s),
    child: Row(
      children: [
        const PaddlefishMark(size: 34),
        const SizedBox(width: Gap.s),
        Expanded(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text('Paddlefish', style: context.text.headlineSmall),
          ),
        ),
        if (hasDocuments)
          IconButton(
            tooltip: 'Search documents',
            onPressed: () => setState(() => _searching = true),
            icon: const Icon(Icons.search_rounded),
          ),
        IconButton(
          tooltip: 'Settings',
          onPressed: () => Navigator.push(context, SettingsPage.route()),
          icon: const Icon(Icons.settings_outlined),
        ),
      ],
    ),
  );

  Widget _searchBar(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(Gap.s, Gap.m, Gap.l, Gap.s),
    child: Row(
      children: [
        IconButton(tooltip: 'Close search', onPressed: _endSearch, icon: const Icon(Icons.arrow_back_rounded)),
        Expanded(
          child: TakesFocus(
            builder: (focus) => TextField(
              controller: _query,
              focusNode: focus,
              textInputAction: TextInputAction.search,
              decoration: const InputDecoration(hintText: 'Search by name', isDense: true),
            ),
          ),
        ),
      ],
    ),
  );

  Widget _filters(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(Gap.l, Gap.s, Gap.l, Gap.s),
    child: Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: MediaQuery.textScalerOf(context).scale(260)),
        child: Segments(
          options: const {false: 'Recent', true: 'Starred'},
          value: _starredOnly,
          onChanged: (v) => setState(() => _starredOnly = v),
        ),
      ),
    ),
  );

  Widget _recoveredCard(BuildContext context, RecoveredDocument r) => Container(
    margin: const EdgeInsets.fromLTRB(Gap.l, Gap.s, Gap.l, Gap.s),
    padding: const EdgeInsets.fromLTRB(Gap.l, Gap.m, Gap.s, Gap.s),
    decoration: BoxDecoration(color: context.colors.secondaryContainer, borderRadius: BorderRadius.circular(Corner.m)),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Unsaved changes to "${r.source.title}" were kept',
          style: context.text.titleMedium!.copyWith(color: context.colors.onSecondaryContainer),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton(
              onPressed: () async {
                final sure = await confirm(
                  context,
                  title: 'Throw these changes away?',
                  body: 'The original document stays as it was last saved.',
                  action: 'Throw away',
                );
                if (!sure || !mounted) return;
                r.discard();
                setState(() => _recovered.remove(r));
              },
              child: const Text('Throw away'),
            ),
            TextButton(
              onPressed: () => _open(r.source, recovered: r),
              child: const Text('Continue'),
            ),
          ],
        ),
      ],
    ),
  );

  Future<void> _more(LibraryEntry e, Rect from) async {
    final library = context.services.library;
    final choice = await showChoices<String>(
      context,
      from: from,
      title: e.source.title,
      choices: [
        e.starred
            ? const SheetChoice('star', Icons.star_rounded, 'Remove star')
            : const SheetChoice('star', Icons.star_outline_rounded, 'Star'),
        const SheetChoice('share', Icons.ios_share_rounded, 'Share'),
        const SheetChoice(
          'remove',
          Icons.visibility_off_outlined,
          'Remove from this list',
          detail: 'Its bookmarks are forgotten. The file stays.',
        ),
      ],
    );
    if (choice == null || !mounted) return;
    switch (choice) {
      case 'star':
        library.update(e.source, (x) => x.copyWith(starred: !x.starred));
      case 'share':
        await attempt(context, () async {
          final path = context.services.folders.workFile();
          await context.services.files.fetch(e.source, path);
          if (mounted) await context.services.files.share(path, name: e.source.name);
        });
      case 'remove':
        final cover = library.cover(e);
        final picture = cover.existsSync() ? cover.readAsBytesSync() : null;
        library.remove(e);
        say(
          context,
          'Removed from the list',
          action: 'Undo',
          onAction: () {
            library.put(e);
            if (picture != null) library.saveCover(e, picture);
          },
        );
    }
  }
}

class DocumentCard extends StatelessWidget {
  const DocumentCard({super.key, required this.entry, required this.onOpen, required this.onMore});
  final LibraryEntry entry;
  final VoidCallback onOpen;

  /// Asks for the menu, to open beside this place on the screen.
  final ValueChanged<Rect> onMore;

  /// Whether the text is so large that the line under the name needs two.
  static bool roomy(BuildContext context) => MediaQuery.textScalerOf(context).scale(10) > 12;

  @override
  Widget build(BuildContext context) {
    final cover = context.services.library.cover(entry);
    return MergeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                Material(
                  color: context.palette.raised,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(Corner.m),
                    side: BorderSide(color: context.palette.hairline),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Ink(
                    // Saving draws a new picture under the old name. Without this the old one stays on the screen.
                    key: ValueKey(cover.existsSync() ? cover.lastModifiedSync() : null),
                    decoration: cover.existsSync()
                        ? BoxDecoration(
                            image: DecorationImage(
                              image: FileImage(File(cover.path)),
                              // Slides and drawings show whole. Longer pages show their top.
                              fit: BoxFit.fitWidth,
                              alignment: Alignment.topCenter,
                            ),
                          )
                        : null,
                    child: InkWell(
                      onTap: onOpen,
                      onLongPress: () => onMore(context.place),
                      onSecondaryTapUp: (at) => onMore(at.globalPosition & Size.zero),
                      child: cover.existsSync()
                          ? null
                          : Icon(
                              entry.locked ? Icons.lock_outline_rounded : Icons.description_outlined,
                              size: 36,
                              color: context.palette.quiet,
                            ),
                    ),
                  ),
                ),
                if (entry.starred)
                  Positioned(
                    top: Gap.s,
                    left: Gap.s,
                    child: IgnorePointer(
                      child: Container(
                        padding: const EdgeInsets.all(5),
                        decoration: BoxDecoration(color: context.palette.raised, shape: BoxShape.circle),
                        child: Icon(Icons.star_rounded, size: 18, color: context.palette.roe, semanticLabel: 'Starred'),
                      ),
                    ),
                  ),
                if (entry.pageCount > 1 && entry.page > 1)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: ClipRRect(
                      borderRadius: const BorderRadius.vertical(bottom: Radius.circular(Corner.m)),
                      child: LinearProgressIndicator(
                        value: entry.page / entry.pageCount,
                        minHeight: 4,
                        color: context.palette.roe,
                        backgroundColor: context.palette.hairline,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: Gap.s),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                // The name opens the document as well as the cover does.
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  excludeFromSemantics: true,
                  onTap: onOpen,
                  onLongPress: () => onMore(context.place),
                  onSecondaryTapUp: (at) => onMore(at.globalPosition & Size.zero),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _Name(entry.source.title),
                      Text(
                        [if (entry.page > 1) 'Page ${entry.page}', _when(entry.openedAt)].join(' · '),
                        maxLines: roomy(context) ? 2 : 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.text.bodySmall,
                      ),
                    ],
                  ),
                ),
              ),
              Builder(
                builder: (button) => IconButton(
                  tooltip: 'More for ${entry.source.title}',
                  onPressed: () => onMore(button.place),
                  icon: const Icon(Icons.more_vert_rounded, size: 20),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  static String _when(DateTime at) {
    final now = DateTime.now();
    final days = DateTime(now.year, now.month, now.day).difference(DateTime(at.year, at.month, at.day)).inDays;
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return switch (days) {
      <= 0 => 'Today',
      1 => 'Yesterday',
      < 7 => '$days days ago',
      _ => '${at.day} ${months[at.month - 1]}${at.year == now.year ? '' : ' ${at.year}'}',
    };
  }
}

/// A name on two lines, a little smaller where a word would not fit on one and be cut in the middle.
class _Name extends StatelessWidget {
  const _Name(this.name);
  final String name;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final style = context.text.titleSmall!, words = name.split(RegExp(r'\s+'));
      final widest = TextPainter(
        // One word a line, so the widest one sets the width.
        text: TextSpan(text: words.join('\n'), style: style),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout();
      // A name without spaces has to break somewhere.
      final fit = (box.maxWidth / (widest.width + 1)).clamp(0.7, 1.0);
      widest.dispose();
      return Text(
        name,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: style.copyWith(fontSize: style.fontSize! * fit),
      );
    },
  );
}
