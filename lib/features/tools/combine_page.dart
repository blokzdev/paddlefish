import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart' hide PdfPoint, PdfRect;

import '../../core/services.dart';
import '../../engine/engine.dart';
import '../../ui/feedback.dart';
import '../../ui/keys.dart';
import '../../ui/tokens.dart';
import '../document/document_page.dart';
import '../scan/camera_scan.dart';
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

  int get _pages => _files.fold(0, (sum, f) => sum + f.pageCount);

  @override
  void dispose() {
    for (final f in _files) {
      unawaited(f.dispose());
    }
    super.dispose();
  }

  Future<void> _add() async {
    final taken = await attempt(context, () => Incoming.pick(context)) ?? const <Incoming>[];
    if (!mounted) {
      for (final f in taken) {
        unawaited(f.dispose());
      }
      return;
    }
    setState(() => _files.addAll(taken));
  }

  void _remove(int i) {
    final file = _files[i];
    setState(() => _files.removeAt(i));
    // The row is still sliding away with this document's picture on it.
    Future.delayed(const Duration(seconds: 1), file.dispose);
  }

  Future<void> _combine() async {
    final services = context.services, photos = <int>{};
    var n = 0;
    for (final f in _files) {
      if (f.isPicture) photos.add(n + 1);
      n += f.pageCount;
    }
    final path = await attemptInSteps(context, 'Making a PDF', stop: 'Skip', (progress) async {
      final to = services.folders.workFile();
      await services.engine.arrange(
        from: _files.first.path,
        plan: [
          for (final (i, f) in _files.indexed)
            for (var n = 1; n <= f.pageCount; n++) PageSlot(n, file: i == 0 ? null : f.path),
        ],
        to: to,
      );
      return photos.isEmpty ? to : (await readPictures(services, to, progress, pages: photos)).path;
    });
    if (path != null && mounted) await Navigator.pushReplacement(context, DocumentPage.fresh(_name, path));
  }

  /// "Lunch", "Lunch and Taxi", "Lunch and 2 more".
  String get _name => switch (_files) {
    [final one] => one.name,
    [final one, final two] when one.name.length + two.name.length < 60 => '${one.name} and ${two.name}',
    _ => '${_files.first.name} and ${_files.length - 1} more',
  };

  Future<void> _leave() async {
    final sure = await confirm(
      context,
      title: 'Throw away this list?',
      body: 'The files themselves stay where they are.',
      action: 'Throw away',
    );
    if (sure && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: _files.length < 2,
    onPopInvokedWithResult: (popped, _) => popped ? null : _leave(),
    child: _page(context),
  );

  Widget _page(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Combine files')),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: Column(
          children: [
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
                  spacing: Gap.m,
                  children: [
                    if (_files.where((f) => f.wasLocked).firstOrNull case final locked?)
                      Text(
                        '"${locked.name}" has a password, but the new PDF won\'t. You can set one under Tools.',
                        style: context.text.bodyMedium!.copyWith(color: context.palette.quiet),
                        textAlign: TextAlign.center,
                      ),
                    // Side by side where there is room, which leaves more of the list in sight on a phone on its side.
                    if (context.isRoomy)
                      Row(
                        spacing: Gap.m,
                        children: [for (final button in _buttons()) Expanded(child: button)],
                      )
                    else
                      ..._buttons(),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  List<Widget> _buttons() => [
    OutlinedButton.icon(
      onPressed: _add,
      icon: const Icon(Icons.add_rounded),
      label: const Text('Add PDFs or pictures'),
    ),
    FilledButton(
      onPressed: _files.isEmpty ? null : _combine,
      child: Text(switch (_pages) {
        0 => 'Make PDF',
        1 => 'Make a PDF with 1 page',
        _ => 'Make a PDF with $_pages pages',
      }),
    ),
  ];
}

class _Row extends StatelessWidget {
  const _Row({super.key, required this.file, required this.index, required this.onRemove});
  final Incoming file;
  final int index;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) => Material(
    type: MaterialType.transparency,
    // With a mouse, a row can be dragged right away. A finger may only want to scroll.
    child: (hasKeyboard ? ReorderableDragStartListener.new : ReorderableDelayedDragStartListener.new)(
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
              border: Border.all(color: context.palette.quiet.withValues(alpha: 0.5)),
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
