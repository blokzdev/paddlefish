import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart' hide PdfPoint, PdfRect;

import '../../core/files.dart';
import '../../core/services.dart';
import '../../engine/engine.dart';
import '../../ui/feedback.dart';
import '../../ui/tokens.dart';
import '../document/document_page.dart';
import 'incoming.dart';

/// Joins PDFs and pictures into one PDF, in the order they are listed.
class CombinePage extends StatefulWidget {
  const CombinePage({super.key, required this.files});

  /// What was picked on the way here. This page looks after them from now on.
  final List<Incoming> files;

  static Route<void> route(List<Incoming> files) => MaterialPageRoute(builder: (_) => CombinePage(files: files));

  @override
  State<CombinePage> createState() => _CombinePageState();
}

class _CombinePageState extends State<CombinePage> {
  late final _files = [...widget.files];
  bool _busy = false;

  int get _pages => _files.fold(0, (sum, f) => sum + f.pageCount);

  @override
  void dispose() {
    for (final f in _files) {
      unawaited(f.dispose());
    }
    super.dispose();
  }

  Future<void> _add(FileKind kind) async {
    setState(() => _busy = true);
    final taken = await attempt(context, () => Incoming.pick(context, kind)) ?? const <Incoming>[];
    if (!mounted) {
      for (final f in taken) {
        unawaited(f.dispose());
      }
      return;
    }
    setState(() {
      _busy = false;
      _files.addAll(taken);
    });
  }

  void _remove(int i) {
    final file = _files[i];
    setState(() => _files.removeAt(i));
    // The row is still sliding away with this document's picture on it.
    Future.delayed(const Duration(seconds: 1), file.dispose);
  }

  Future<void> _combine() async {
    final services = context.services;
    final path = await attemptSlowly(context, 'Combining', () async {
      final to = services.folders.workFile();
      await services.engine.arrange(
        from: _files.first.path,
        plan: [
          for (final (i, f) in _files.indexed)
            for (var n = 1; n <= f.pageCount; n++) PageSlot(n, file: i == 0 ? null : f.path),
        ],
        to: to,
      );
      return to;
    });
    if (path == null || !mounted) return;
    final name = _files.length == 1 ? '${_files.first.name}.pdf' : '${_files.first.name} and more.pdf';
    final saved = await attempt(context, () => services.files.saveAs(path, name: name));
    if (saved != null && mounted) await Navigator.pushReplacement(context, DocumentPage.route(saved));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Combine into one PDF')),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: Column(
          children: [
            if (_busy) const LinearProgressIndicator(semanticsLabel: 'Adding files'),
            Expanded(
              child: _files.isEmpty
                  ? const Notice(
                      icon: Icons.library_add_outlined,
                      title: 'Nothing here yet',
                      body: 'Add PDFs and pictures, then drag them into order.',
                    )
                  : ReorderableListView.builder(
                      padding: const EdgeInsets.symmetric(vertical: Gap.s),
                      buildDefaultDragHandles: false,
                      itemCount: _files.length,
                      onReorderItem: (from, to) => setState(() => _files.insert(to, _files.removeAt(from))),
                      itemBuilder: (context, i) =>
                          _Row(key: ObjectKey(_files[i]), file: _files[i], index: i, onRemove: () => _remove(i)),
                    ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.all(Gap.l),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _busy ? null : () => _add(FileKind.pdf),
                            icon: const Icon(Icons.picture_as_pdf_outlined),
                            label: const Text('Add PDFs'),
                          ),
                        ),
                        const SizedBox(width: Gap.m),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _busy ? null : () => _add(FileKind.image),
                            icon: const Icon(Icons.image_outlined),
                            label: const Text('Add pictures'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: Gap.m),
                    FilledButton(
                      onPressed: _busy || _files.isEmpty ? null : _combine,
                      child: Text(switch (_pages) {
                        0 => 'Make PDF',
                        1 => 'Make a 1-page PDF',
                        _ => 'Make a $_pages-page PDF',
                      }),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _Row extends StatelessWidget {
  const _Row({super.key, required this.file, required this.index, required this.onRemove});
  final Incoming file;
  final int index;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) => Material(
    type: MaterialType.transparency,
    child: ReorderableDelayedDragStartListener(
      index: index,
      child: ListTile(
        contentPadding: const EdgeInsets.fromLTRB(Gap.l, Gap.xs, Gap.s, Gap.xs),
        leading: SizedBox(
          width: 44,
          height: 56,
          child: PdfPageView(
            document: file.document,
            pageNumber: 1,
            maximumDpi: 72,
            decoration: BoxDecoration(
              color: Colors.white,
              border: Border.all(color: context.palette.hairline),
            ),
          ),
        ),
        title: Text(file.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(file.pageCount == 1 ? '1 page' : '${file.pageCount} pages'),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(tooltip: 'Remove ${file.name}', onPressed: onRemove, icon: const Icon(Icons.close_rounded)),
            ReorderableDragStartListener(
              index: index,
              child: Padding(
                padding: const EdgeInsets.all(Gap.m),
                child: Icon(Icons.drag_handle_rounded, color: context.palette.quiet),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
