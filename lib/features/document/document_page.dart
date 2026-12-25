import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../core/files.dart';
import '../../core/library.dart';
import '../../core/services.dart';
import '../../engine/native.dart' show EngineException;
import '../../ui/feedback.dart';
import '../../ui/sheet.dart';
import '../../ui/tokens.dart';
import '../redact/redact_dock.dart' show count;
import '../viewer/page_moves.dart';
import '../viewer/viewer_model.dart';
import '../viewer/viewer_screen.dart';
import 'password.dart';
import 'session.dart';

/// Opens a document and shows it, or says plainly why it can't.
class DocumentPage extends StatefulWidget {
  const DocumentPage({super.key, required this.source, this.recovered, this.made});
  final DocumentSource source;
  final RecoveredDocument? recovered;

  /// Where the file of a new document is, which then goes.
  final String? made;

  /// Shows the PDF at [path], which was just made and isn't saved yet.
  static Route<void> fresh(String name, String path) => route(DocumentSource.fresh('$name.pdf'), made: path);

  static Route<void> route(DocumentSource source, {RecoveredDocument? recovered, String? made}) => PageRouteBuilder(
    transitionDuration: Motion.morph,
    reverseTransitionDuration: Motion.quick,
    pageBuilder: (_, _, _) => DocumentPage(source: source, recovered: recovered, made: made),
    transitionsBuilder: (_, animation, _, child) => FadeTransition(
      opacity: CurvedAnimation(parent: animation, curve: Motion.curve),
      child: child,
    ),
  );

  @override
  State<DocumentPage> createState() => _DocumentPageState();
}

class _DocumentPageState extends State<DocumentPage> with WidgetsBindingObserver {
  late final Services _services = context.services;
  ViewerModel? _viewer;
  Object? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _services.leaveGuard = _mayLeave;
    unawaited(_open());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_services.leaveGuard == _mayLeave) _services.leaveGuard = null;
    _viewer?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden || state == AppLifecycleState.paused) {
      unawaited(_viewer?.session.keepForRecovery());
      _viewer?.rememberPlace();
    }
  }

  Future<void> _open() async {
    setState(() => _error = null);
    try {
      final session = await DocumentSession.open(
        widget.source,
        files: _services.files,
        folders: _services.folders,
        engine: _services.engine,
        recovered: widget.made ?? widget.recovered?.file.path,
        askPassword: ({required wrong}) => askPassword(context, widget.source.name, wrong: wrong),
      );
      if (!mounted) return session.dispose();
      final known = (_services.library..refresh()).find(widget.source);
      if (!widget.source.isNew) {
        _services.library.put(
          (known ?? LibraryEntry(source: widget.source, openedAt: DateTime.now())).copyWith(
            source: widget.source,
            openedAt: DateTime.now(),
            pageCount: session.pageCount,
            locked: session.needsPassword,
          ),
        );
      }
      if (widget.recovered case final before?) {
        // Not before there is another copy, or the app could be stopped with none.
        unawaited(session.keepForRecovery().then((_) => before.discard()));
      }
      if (widget.made case final path?) unawaited(File(path).delete());
      final viewer = ViewerModel(_services, session, start: Place(known?.page ?? 1, at: Offset(0, known?.down ?? 0)));
      viewer.markup.onError = (e) => mounted ? say(context, explain(e)) : null;
      viewer.onNote = (note) => mounted ? say(context, note) : null;
      viewer.onCover = (redact) => mounted
          ? say(context, 'The content below is covered, not removed.', action: 'Redact', onAction: redact)
          : null;
      viewer.onOpenAnother = _openAnother;
      viewer.onClose = _close;
      setState(() => _viewer = viewer);
    } on PasswordNeeded {
      if (mounted) Navigator.pop(context);
    } catch (e, stack) {
      debugPrint('$e\n$stack');
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _openAnother([DocumentSource? source]) async {
    source ??= (await attempt(context, () => _services.files.pick(FileKind.pdf)))?.firstOrNull;
    if (source == null || !mounted || !await _mayLeave() || !mounted) return;
    await Navigator.pushAndRemoveUntil(context, DocumentPage.route(source), (r) => r.isFirst);
  }

  Future<void> _close() async {
    if (await _mayLeave() && mounted) Navigator.pop(context);
  }

  /// Offers to save before leaving. False means stay.
  Future<bool> _mayLeave() async {
    if (await _viewer?.finishTyping() == false) return false;
    final session = _viewer?.session;
    if (session == null || !mounted) return true;
    final boxes = _viewer!.redact.spots.length;
    if (boxes > 0) {
      final leave = await confirm(
        context,
        title: 'Close without redacting?',
        body: '${count(boxes, 'place is', 'places are')} marked but not redacted.',
        action: 'Close',
      );
      if (!leave || !mounted) return false;
      _viewer!.redact.clear();
    }
    if (!session.isDirty) return true;
    final isNew = session.source.isNew;
    final choice = await showChoices<Future<bool> Function()>(
      context,
      title: isNew ? 'Save new PDF?' : 'Save changes?',
      choices: [
        if (isNew)
          SheetChoice(
            () => _viewer!.save(context, leaving: true),
            Icons.save_outlined,
            'Save',
            detail: 'Choose a location',
          ),
        // Asks what to do with the original after redacting, so there is only one way to save here.
        if (session.source.canWrite && !session.isRedacted)
          SheetChoice(
            () => _viewer!.save(context, leaving: true),
            Icons.save_outlined,
            'Save',
            detail: 'Replaces "${session.source.name}"',
          ),
        if (!isNew)
          SheetChoice(
            () => _viewer!.saveCopy(context, leaving: true),
            Icons.save_as_outlined,
            session.isRedacted ? 'Save a redacted copy' : 'Save a copy',
            detail: 'Keeps the original',
          ),
        if (session.source.canWrite && session.isRedacted)
          SheetChoice(
            () => _viewer!.save(context, leaving: true, replacing: true),
            Icons.save_outlined,
            'Replace the original',
            detail: 'Redacted content cannot be restored',
          ),
        SheetChoice(
          () async {
            await session.abandon();
            return true;
          },
          Icons.delete_outline_rounded,
          isNew ? 'Discard' : 'Discard changes',
          detail: isNew ? 'No other copy exists' : null,
          danger: true,
        ),
      ],
    );
    return choice != null && mounted && await choice();
  }

  @override
  Widget build(BuildContext context) {
    final viewer = _viewer;
    if (viewer != null) {
      return ListenableBuilder(
        listenable: viewer,
        builder: (context, _) => PopScope(
          canPop: !viewer.session.isDirty && viewer.isAtRest && viewer.redact.spots.isEmpty,
          onPopInvokedWithResult: (popped, _) async {
            if (popped || viewer.stepBack()) return;
            await _close();
          },
          child: ViewerScope(viewer: viewer, child: const ViewerScreen()),
        ),
      );
    }
    final entry = _services.library.find(widget.source);
    return Scaffold(
      backgroundColor: context.palette.desk,
      appBar: AppBar(backgroundColor: Colors.transparent, title: Text(widget.source.title)),
      body: _error == null
          ? const _Opening()
          : Notice(
              icon: Icons.report_gmailerrorred_rounded,
              title: 'This document cannot be opened',
              body: explain(_error!),
              actions: [
                if (entry != null)
                  OutlinedButton(
                    onPressed: () {
                      _services.library.remove(entry);
                      Navigator.pop(context);
                    },
                    child: const Text('Remove from list'),
                  ),
                // Another try helps with a file that is out of reach, not with one that is damaged.
                if (_error is EngineException)
                  FilledButton(onPressed: _openAnother, child: const Text('Open another PDF'))
                else
                  FilledButton(onPressed: _open, child: const Text('Try again')),
              ],
            ),
    );
  }
}

/// Most documents open in a blink, so only show a spinner if this one doesn't.
class _Opening extends StatefulWidget {
  const _Opening();

  @override
  State<_Opening> createState() => _OpeningState();
}

class _OpeningState extends State<_Opening> {
  bool _slow = false;
  late final Timer _timer = Timer(const Duration(milliseconds: 350), () => setState(() => _slow = true));

  @override
  void initState() {
    super.initState();
    _timer;
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _slow
      ? const Center(child: CircularProgressIndicator(semanticsLabel: 'Opening document'))
      : const SizedBox.shrink();
}
