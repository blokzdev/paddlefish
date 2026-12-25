import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../core/files.dart';
import '../../core/library.dart';
import '../../core/services.dart';
import '../../ui/feedback.dart';
import '../../ui/file_name.dart';
import '../../ui/mark.dart';
import '../../ui/sheet.dart';
import '../../ui/takes_focus.dart';
import '../../ui/tokens.dart';
import '../document/document_page.dart';
import '../document/session.dart';
import '../scan/camera_scan.dart';
import '../scan/paper_draft.dart';
import '../scan/paper_page.dart';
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

  // What the app was closed on before it was finished.
  late List<RecoveredDocument> _recovered;
  late List<String> _scans;
  late List<PaperDraft> _drafts;

  @override
  void initState() {
    super.initState();
    _lookForLeftovers();
  }

  void _lookForLeftovers() {
    final folders = context.services.folders;
    _recovered = RecoveredDocument.all(folders);
    _scans = leftScans(folders);
    _drafts = PaperDraft.left(folders);
  }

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
    if (mounted) await _show(DocumentPage.route(source, recovered: recovered));
  }

  /// Starts a new document from files the user picks.
  Future<void> _make({Rect? from}) async {
    final start = await showChoices<VoidCallback>(
      context,
      from: from,
      title: 'Create PDF',
      choices: [
        if (context.services.files.canScan)
          SheetChoice(
            () => _scan(scanPaper(context)),
            Icons.document_scanner_outlined,
            'Scan paper',
            detail: 'Use the camera',
          ),
        SheetChoice(
          () => _scan(scanPhotos(context)),
          Icons.photo_library_outlined,
          'Photos of paper',
          detail: 'Pages are straightened and cleaned',
        ),
        SheetChoice(_combine, Icons.library_add_outlined, 'Combine files', detail: 'Join PDFs and pictures'),
      ],
    );
    if (mounted) start?.call();
  }

  Future<void> _combine() async {
    final files = await attempt(context, () => Incoming.pick(context));
    if (files == null || files.isEmpty || !mounted) return;
    await _show(CombinePage.route(files));
  }

  /// Opens the PDF that comes of paper.
  Future<void> _scan(Future<NewFile?> coming) async {
    final scan = await coming;
    if (!mounted) return;
    if (scan != null) return _show(DocumentPage.fresh(scan.name, scan.path));
    setState(_lookForLeftovers);
  }

  Future<void> _show(Route<void> route) async {
    await Navigator.push(context, route);
    // Whatever went wrong there, the work isn't lost.
    if (mounted) setState(_lookForLeftovers);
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
              child: MessageRoom(
                // The buttons lift messages above themselves.
                foot: all.isEmpty || _searching ? MediaQuery.viewPaddingOf(context).bottom + Gap.l : Gap.l,
                child: Scaffold(
                  floatingActionButton: all.isEmpty || _searching
                      ? null
                      : Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Builder(
                              builder: (button) => FloatingActionButton(
                                heroTag: 'make',
                                tooltip: 'Create PDF',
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
                        SliverToBoxAdapter(
                          child: _searching ? _searchBar(context, shown) : _header(context, all.isNotEmpty),
                        ),
                        if (_scans.isNotEmpty) SliverToBoxAdapter(child: _scansCard()),
                        for (final d in _drafts) SliverToBoxAdapter(child: _draftCard(d)),
                        for (final r in _recovered) SliverToBoxAdapter(child: _recoveredCard(r)),
                        if (all.isEmpty)
                          SliverFillRemaining(
                            hasScrollBody: false,
                            child: Notice(
                              leading: const PaddlefishMark(size: 112),
                              title: 'No documents yet',
                              body: 'Open a PDF to read, edit or sign it, or create a new one.',
                              actions: [
                                FilledButton.icon(
                                  onPressed: _pick,
                                  icon: const Icon(Icons.folder_open_rounded),
                                  label: const Text('Open PDF'),
                                ),
                                Builder(
                                  builder: (button) => TextButton(
                                    onPressed: () => _make(from: button.place),
                                    child: const Text('Create PDF'),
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
                                    ? 'Starred documents are listed here.'
                                    : 'No document name contains "${_query.text.trim()}".',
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
                              sliver: SliverLayoutBuilder(
                                builder: (context, space) {
                                  final columns = (space.crossAxisExtent / (210 + Gap.l)).ceil();
                                  final width = (space.crossAxisExtent - Gap.l * (columns - 1)) / columns;
                                  return SliverGrid.builder(
                                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                                      crossAxisCount: columns,
                                      mainAxisSpacing: Gap.xl,
                                      crossAxisSpacing: Gap.l,
                                      mainAxisExtent: width / DocumentCard.shape + DocumentCard.captionHeight(context),
                                    ),
                                    itemCount: shown.length,
                                    itemBuilder: (context, i) => DocumentCard(
                                      entry: shown[i],
                                      onOpen: () => _open(shown[i].source),
                                      onMore: (from) => _more(shown[i], from),
                                    ),
                                  );
                                },
                              ),
                            ),
                        ],
                      ],
                    ),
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

  Widget _searchBar(BuildContext context, List<LibraryEntry> shown) => Padding(
    padding: const EdgeInsets.fromLTRB(Gap.s, Gap.m, Gap.l, Gap.s),
    child: Row(
      children: [
        IconButton(tooltip: 'Close search', onPressed: _endSearch, icon: const Icon(Icons.arrow_back_rounded)),
        Flexible(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: TakesFocus(
              builder: (focus) => TextField(
                controller: _query,
                focusNode: focus,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => shown.length == 1 ? _open(shown.single.source) : null,
                decoration: const InputDecoration(hintText: 'Search by name', isDense: true),
              ),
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

  Widget _recoveredCard(RecoveredDocument r) => _keptCard(
    r.source.isNew ? '"${r.source.title}" was not saved' : 'Unsaved changes in "${r.source.title}"',
    question: r.source.isNew ? 'Discard this PDF?' : 'Discard changes?',
    loss: r.source.isNew ? 'No other copy exists.' : 'The last saved version is kept.',
    onDiscard: r.discard,
    onContinue: () => _open(r.source, recovered: r),
  );

  Widget _scansCard() => _keptCard(
    _scans.length == 1 ? '1 scanned page was not saved' : '${_scans.length} scanned pages were not saved',
    question: _scans.length == 1 ? 'Discard this page?' : 'Discard these pages?',
    loss: 'No other copy exists.',
    onDiscard: () {
      for (final path in _scans) {
        File(path).deleteSync();
      }
    },
    onContinue: () => _scan(makeScan(context, Future.value(_scans), kept: _scans)),
  );

  Widget _draftCard(PaperDraft draft) {
    final count = draft.sheets.length;
    return _keptCard(
      count == 1 ? '1 photo of paper was not saved' : '$count photos of paper were not saved',
      question: count == 1 ? 'Discard this photo?' : 'Discard these photos?',
      loss: '${count == 1 ? 'It has' : 'They have'} not been saved as a PDF.',
      onDiscard: draft.drop,
      onContinue: () => _scan(Navigator.push(context, PaperPage.route(draft: draft))),
    );
  }

  /// Offers to go on with something the app was closed on, or to throw it away.
  Widget _keptCard(
    String what, {
    required String question,
    required String loss,
    required VoidCallback onDiscard,
    required VoidCallback onContinue,
  }) => Container(
    margin: const EdgeInsets.fromLTRB(Gap.l, Gap.s, Gap.l, Gap.s),
    padding: const EdgeInsets.fromLTRB(Gap.l, Gap.m, Gap.s, Gap.s),
    decoration: BoxDecoration(color: context.colors.secondaryContainer, borderRadius: BorderRadius.circular(Corner.m)),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(what, style: context.text.titleMedium!.copyWith(color: context.colors.onSecondaryContainer)),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton(
              onPressed: () async {
                if (!await confirm(context, title: question, body: loss, action: 'Discard') || !mounted) return;
                onDiscard();
                setState(_lookForLeftovers);
              },
              child: const Text('Discard'),
            ),
            TextButton(onPressed: onContinue, child: const Text('Continue')),
          ],
        ),
      ],
    ),
  );

  Future<void> _rename(LibraryEntry e) async {
    final typed = await askText(
      context,
      title: 'Rename',
      action: 'Rename',
      initial: e.source.title,
      check: Files.checkName,
    );
    if (typed == null || typed.trim() == e.source.title || !mounted) return;
    final services = context.services, name = '${typed.trim()}${p.extension(e.source.name)}';
    final now = await attempt(context, () => services.files.rename(e.source, name));
    if (now != null) services.library.move(e, now);
  }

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
        if (e.source.canWrite) const SheetChoice('rename', Icons.drive_file_rename_outline_rounded, 'Rename'),
        const SheetChoice(
          'remove',
          Icons.playlist_remove_rounded,
          'Remove from list',
          detail: 'Deletes its bookmarks, not the file',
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
          if (mounted) await context.services.files.share([(name: e.source.pdfName, path: path)]);
        });
      case 'rename':
        await _rename(e);
      case 'remove':
        final cover = library.cover(e);
        final picture = cover.existsSync() ? cover.readAsBytesSync() : null;
        library.remove(e);
        say(
          context,
          'Removed from list',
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

  /// Covers are shaped like a sheet of paper, however long the names under them are.
  static const shape = 1 / 1.3;

  /// Whether the text is so large that the line under the name needs two.
  static bool _isRoomy(BuildContext context) => MediaQuery.textScalerOf(context).scale(10) > 12;

  /// How much room the name takes at most, with the line under it.
  static double captionHeight(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(_isRoomy(context) ? 88 : 70);

  @override
  Widget build(BuildContext context) {
    final cover = context.services.library.cover(entry);
    final line = [if (entry.page > 1) 'Page ${entry.page}', _when(entry.openedAt)].join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // A screen reader hears of one thing to open, and of its menu next to it.
        Semantics(
          label: [entry.source.title, if (entry.starred) 'Starred', line].join('\n'),
          button: true,
          onTap: onOpen,
          onLongPress: () => onMore(context.place),
          excludeSemantics: true,
          child: AspectRatio(
            aspectRatio: shape,
            child: Material(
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
                  child: Stack(
                    children: [
                      if (!cover.existsSync())
                        Center(
                          child: Icon(
                            entry.locked ? Icons.lock_outline_rounded : Icons.description_outlined,
                            size: 36,
                            color: context.palette.quiet,
                          ),
                        ),
                      if (entry.pageCount > 1 && entry.page > 1)
                        Align(
                          alignment: Alignment.bottomCenter,
                          child: LinearProgressIndicator(
                            value: entry.page / entry.pageCount,
                            minHeight: 4,
                            color: context.palette.roe,
                            backgroundColor: context.palette.hairline,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: Gap.s),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              // The name opens the document as well as the cover does.
              child: ExcludeSemantics(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onOpen,
                  onLongPress: () => onMore(context.place),
                  onSecondaryTapUp: (at) => onMore(at.globalPosition & Size.zero),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _Name(entry.source.title),
                      Text.rich(
                        TextSpan(
                          children: [
                            if (entry.starred)
                              WidgetSpan(
                                alignment: PlaceholderAlignment.middle,
                                child: Padding(
                                  padding: const EdgeInsets.only(right: Gap.xs),
                                  child: Icon(Icons.star_rounded, size: 16, color: context.palette.roe),
                                ),
                              ),
                            TextSpan(text: line),
                          ],
                        ),
                        maxLines: _isRoomy(context) ? 2 : 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.text.bodySmall,
                      ),
                    ],
                  ),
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
      return FileName(name, maxLines: 2, style: style.copyWith(fontSize: style.fontSize! * fit));
    },
  );
}
