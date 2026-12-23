import 'dart:async';
import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart' hide PdfPoint, PdfRect;

import '../../core/files.dart';
import '../../core/services.dart';
import '../../engine/engine.dart';
import '../../ui/dock.dart';
import '../../ui/feedback.dart';
import '../../ui/sheet.dart';
import '../../ui/tokens.dart';
import '../tools/incoming.dart';
import '../viewer/viewer_model.dart';

/// One page in the arrangement.
@immutable
class _Leaf {
  const _Leaf(this.id, this.slot, this.document);
  final int id;
  final PageSlot slot;

  /// Where to draw it from. Null for an empty page.
  final PdfDocument? document;

  /// Width over height, as shown.
  double get aspect {
    if (document == null) return slot.width / slot.height;
    final page = document!.pages[slot.page! - 1];
    return slot.turns.isOdd ? page.height / page.width : page.width / page.height;
  }

  Size get size {
    if (document == null) return Size(slot.width, slot.height);
    final page = document!.pages[slot.page! - 1], size = Size(page.width, page.height);
    return slot.turns.isOdd ? size.flipped : size;
  }
}

/// All pages laid out on a table: drag, turn, copy, remove and add. Nothing touches the document until Done.
class OrganizePage extends StatefulWidget {
  const OrganizePage({super.key, required this.viewer});
  final ViewerModel viewer;

  static Route<void> route(ViewerModel viewer) => MaterialPageRoute(builder: (_) => OrganizePage(viewer: viewer));

  @override
  State<OrganizePage> createState() => _OrganizePageState();
}

class _OrganizePageState extends State<OrganizePage> {
  late final _session = widget.viewer.session;
  late final _document = _session.document;
  late List<_Leaf> _leaves = [
    for (var n = 1; n <= _document.pages.length; n++) _Leaf(_nextId++, PageSlot(n), _document),
  ];
  late final _original = _leaves;
  final _past = <List<_Leaf>>[], _future = <List<_Leaf>>[];
  final _picked = <int>{};

  /// The page a range starts from when Shift is held.
  int? _anchor;
  final _guests = <Incoming>[];
  var _nextId = 0;
  bool _busy = false;

  bool get _changed => _leaves != _original;
  List<_Leaf> get _chosen => [
    for (final l in _leaves)
      if (_picked.contains(l.id)) l,
  ];

  @override
  void initState() {
    super.initState();
    // Opens where the reader was.
    WidgetsBinding.instance.addPostFrameCallback((_) => _show(widget.viewer.page - 1, glide: false));
  }

  @override
  void dispose() {
    _scrollTimer?.cancel();
    _scroll.dispose();
    for (final g in _guests) {
      unawaited(g.dispose());
    }
    super.dispose();
  }

  // Changes -----------------------------------------------------------------------------------------------------------

  void _change(List<_Leaf> next) => setState(() {
    _past.add(_leaves);
    _future.clear();
    _leaves = next;
    _picked.retainAll(next.map((l) => l.id));
  });

  void _step(List<List<_Leaf>> from, List<List<_Leaf>> to) {
    if (from.isEmpty) return;
    setState(() {
      to.add(_leaves);
      _leaves = from.removeLast();
      _picked.retainAll(_leaves.map((l) => l.id));
    });
  }

  void _turn() =>
      _change([for (final l in _leaves) _picked.contains(l.id) ? _Leaf(l.id, l.slot.turned(1), l.document) : l]);

  void _duplicate() => _change([
    for (final l in _leaves) ...[l, if (_picked.contains(l.id)) _Leaf(_nextId++, l.slot, l.document)],
  ]);

  void _delete() {
    if (_chosen.length == _leaves.length) return say(context, 'A document needs at least one page.');
    _change([
      for (final l in _leaves)
        if (!_picked.contains(l.id)) l,
    ]);
  }

  /// Puts [moving] before the page now at [gap].
  void _moveTo(int gap, Set<int> moving) {
    final before = [
      for (final l in _leaves.take(gap))
        if (!moving.contains(l.id)) l,
    ];
    final after = [
      for (final l in _leaves.skip(gap))
        if (!moving.contains(l.id)) l,
    ];
    final next = [
      ...before,
      for (final l in _leaves)
        if (moving.contains(l.id)) l,
      ...after,
    ];
    if (Iterable<int>.generate(next.length).every((i) => next[i] == _leaves[i])) return;
    _change(next);
  }

  Future<void> _askWhere() async {
    final count = _leaves.length - _picked.length + 1;
    final answer = await askText(
      context,
      title: _picked.length == 1 ? 'Move this page' : 'Move ${_picked.length} pages',
      body: 'Which place should ${_picked.length == 1 ? 'it' : 'they'} start at, from 1 to $count?',
      hint: 'Page number',
      action: 'Move',
      keyboard: TextInputType.number,
    );
    final place = int.tryParse(answer ?? '');
    if (place == null || !mounted) return;
    // Count past the pages that stay put.
    var gap = 0;
    for (var stay = 0; gap < _leaves.length && stay < place.clamp(1, count) - 1; gap++) {
      if (!_picked.contains(_leaves[gap].id)) stay++;
    }
    _moveTo(gap, {..._picked});
  }

  static Future<List<Incoming>> _noFiles() async => const [];

  Future<void> _add({required Rect from}) async {
    final choice = await showChoices<Future<List<Incoming>> Function()?>(
      context,
      from: from,
      title: 'Add pages',
      choices: [
        if (context.services.files.canScan)
          SheetChoice(() async => [?await Incoming.scan(context)], Icons.document_scanner_outlined, 'Scan paper'),
        SheetChoice(() => Incoming.pick(context, FileKind.pdf), Icons.picture_as_pdf_outlined, 'From another PDF'),
        SheetChoice(() => Incoming.pick(context, FileKind.image), Icons.image_outlined, 'From pictures'),
        SheetChoice(_noFiles, Icons.note_add_outlined, 'Empty page'),
      ],
    );
    if (choice == null || !mounted) return;
    // New pages follow the last chosen one, or go at the end.
    final last = _leaves.lastIndexWhere((l) => _picked.contains(l.id));
    final at = last < 0 ? _leaves.length : last + 1;
    final List<_Leaf> added;
    if (choice == _noFiles) {
      final like = _leaves[at - 1].size;
      added = [_Leaf(_nextId++, PageSlot.blank(like.width, like.height), null)];
    } else {
      setState(() => _busy = true);
      final taken = await attempt(context, choice) ?? const <Incoming>[];
      if (!mounted) {
        for (final g in taken) {
          unawaited(g.dispose());
        }
        return;
      }
      setState(() => _busy = false);
      if (taken.isEmpty) return;
      _guests.addAll(taken);
      added = [
        for (final g in taken)
          for (var n = 1; n <= g.pageCount; n++) _Leaf(_nextId++, PageSlot(n, file: g.path), g.document),
      ];
    }
    _change([..._leaves.take(at), ...added, ..._leaves.skip(at)]);
    setState(() {
      _picked
        ..clear()
        ..addAll(added.map((l) => l.id));
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _show(at));
  }

  Future<void> _extract() async {
    final plan = [for (final l in _chosen) l.slot];
    final services = context.services;
    final made = await attemptSlowly(context, 'Making a new PDF', () async {
      return _session.derive((from) async {
        final to = services.folders.workFile();
        await services.engine.arrange(from: from, plan: plan, to: to);
        return [to];
      });
    });
    if (made == null || !mounted) return;
    final name = '${_session.source.title} (${plan.length == 1 ? '1 page' : '${plan.length} pages'}).pdf';
    final saved = await attempt(context, () => services.files.saveAs(made.single, name: name));
    if (saved != null && mounted) say(context, 'Saved as "${saved.name}"');
  }

  // Leaving -----------------------------------------------------------------------------------------------------------

  Future<void> _done() async {
    if (!_changed) return Navigator.pop(context);
    final viewer = widget.viewer, leaves = _leaves;
    final ok = await attemptSlowly(context, 'Arranging pages', () async {
      await _session.rearrange('Organize pages', [for (final l in leaves) l.slot]);
      return true;
    });
    if (ok == null || !mounted) return;
    // Bookmarks and the reader's place stay with their pages.
    int? now(int page) {
      final i = leaves.indexWhere((l) => l.slot.file == null && l.slot.page == page);
      return i < 0 ? null : i + 1;
    }

    final marks = [for (final b in viewer.bookmarks) ?now(b)]..sort();
    context.services.library.update(_session.source, (e) => e.copyWith(bookmarks: marks));
    // Turned and added pages can change the widest page, so fit the view again.
    viewer.startAfreshAt(now(viewer.page) ?? viewer.page);
    Navigator.pop(context);
  }

  Future<void> _leave() async {
    final sure = await confirm(
      context,
      title: 'Throw away this arrangement?',
      body: 'The document stays as it was.',
      action: 'Throw away',
    );
    if (sure && mounted) Navigator.pop(context);
  }

  // Dragging ----------------------------------------------------------------------------------------------------------

  final _scroll = ScrollController();
  final _gridKey = GlobalKey();
  Timer? _scrollTimer;
  Set<int> _dragging = const {};
  int? _gap;
  int _columns = 1;
  double _row = 1;

  void _show(int index, {bool glide = true}) {
    if (!_scroll.hasClients) return;
    final at = _scroll.position, top = (index ~/ _columns) * _row;
    final to = (top - at.viewportDimension / 3).clamp(0.0, at.maxScrollExtent);
    if (!glide) return _scroll.jumpTo(to);
    _scroll.animateTo(to, duration: Motion.morph, curve: Motion.curve);
  }

  /// Rolls the table along when a page is held near its top or bottom.
  void _dragged(DragUpdateDetails d) {
    final box = _gridKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    final y = box.globalToLocal(d.globalPosition).dy;
    const edge = 96.0;
    final pull = y < edge ? y - edge : max(0, y - (box.size.height - edge));
    _scrollTimer?.cancel();
    if (pull == 0) return;
    _scrollTimer = Timer.periodic(const Duration(milliseconds: 16), (_) {
      final at = _scroll.position;
      _scroll.jumpTo((at.pixels + pull * 0.16).clamp(0, at.maxScrollExtent));
    });
  }

  void _dropped() {
    _scrollTimer?.cancel();
    final gap = _gap, moving = _dragging;
    setState(() {
      _gap = null;
      _dragging = const {};
    });
    if (gap != null) _moveTo(gap, moving);
  }

  // Screen ------------------------------------------------------------------------------------------------------------

  void _tap(int id) {
    final from = _leaves.indexWhere((l) => l.id == _anchor), to = _leaves.indexWhere((l) => l.id == id);
    setState(() {
      if (HardwareKeyboard.instance.isShiftPressed && from >= 0) {
        _picked.addAll([for (var i = min(from, to); i <= max(from, to); i++) _leaves[i].id]);
      } else {
        _picked.contains(id) ? _picked.remove(id) : _picked.add(id);
        _anchor = id;
      }
    });
  }

  void _pickAll() =>
      setState(() => _picked.length == _leaves.length ? _picked.clear() : _picked.addAll(_leaves.map((l) => l.id)));

  @override
  Widget build(BuildContext context) {
    SingleActivator ctrl(LogicalKeyboardKey key, {bool shift = false}) =>
        SingleActivator(key, control: true, shift: shift);
    final some = _picked.isNotEmpty;
    return PopScope(
      canPop: !_changed && !some,
      onPopInvokedWithResult: (popped, _) {
        if (popped) return;
        some ? setState(_picked.clear) : _leave();
      },
      child: CallbackShortcuts(
        bindings: {
          ctrl(LogicalKeyboardKey.keyA): _pickAll,
          ctrl(LogicalKeyboardKey.keyZ): () => _step(_past, _future),
          ctrl(LogicalKeyboardKey.keyY): () => _step(_future, _past),
          ctrl(LogicalKeyboardKey.keyZ, shift: true): () => _step(_future, _past),
          if (some) const SingleActivator(LogicalKeyboardKey.delete): _delete,
          const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.maybePop(context),
        },
        child: Focus(
          autofocus: true,
          child: Scaffold(
            backgroundColor: context.palette.desk,
            appBar: AppBar(
              leading: IconButton(
                tooltip: some ? 'Clear selection' : 'Close',
                onPressed: () => Navigator.maybePop(context),
                icon: const Icon(Icons.close_rounded),
              ),
              title: Text(some ? '${_picked.length} selected' : 'Organize'),
              actions: [
                if (_past.isNotEmpty || _future.isNotEmpty) ...[
                  IconButton(
                    tooltip: 'Undo',
                    onPressed: _past.isEmpty ? null : () => _step(_past, _future),
                    icon: const Icon(Icons.undo_rounded),
                  ),
                  IconButton(
                    tooltip: 'Redo',
                    onPressed: _future.isEmpty ? null : () => _step(_future, _past),
                    icon: const Icon(Icons.redo_rounded),
                  ),
                ],
                Padding(
                  padding: const EdgeInsets.only(left: Gap.xs, right: Gap.m),
                  child: FilledButton(
                    style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
                    onPressed: _busy ? null : _done,
                    child: const Text('Done'),
                  ),
                ),
              ],
            ),
            body: Stack(
              children: [
                Positioned.fill(child: _table()),
                if (_busy) const Center(child: CircularProgressIndicator(semanticsLabel: 'Adding pages')),
                Positioned(
                  left: Gap.s,
                  right: Gap.s,
                  bottom: MediaQuery.paddingOf(context).bottom + Gap.m,
                  child: Center(child: _dock(some)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _dock(bool some) => Dock(
    id: some,
    children: some
        ? [
            DockButton(icon: Icons.rotate_right_rounded, label: 'Rotate', onPressed: _turn),
            DockButton(icon: Icons.copy_all_rounded, label: 'Duplicate', onPressed: _duplicate),
            DockButton(icon: Icons.low_priority_rounded, label: 'Move', onPressed: _askWhere),
            DockButton(icon: Icons.file_copy_outlined, label: 'Extract', onPressed: _extract),
            _addButton('Add'),
            DockButton(icon: Icons.delete_outline_rounded, label: 'Delete', onPressed: _delete),
          ]
        : [
            _addButton('Add pages'),
            DockButton(icon: Icons.select_all_rounded, label: 'Select all', onPressed: _pickAll),
          ],
  );

  Widget _addButton(String label) => Builder(
    builder: (button) => DockButton(
      icon: Icons.add_rounded,
      label: label,
      onPressed: _busy ? null : () => _add(from: button.place),
    ),
  );

  Widget _table() => LayoutBuilder(
    key: _gridKey,
    builder: (context, box) {
      _columns = max(2, (box.maxWidth - Gap.s * 2) ~/ 150);
      final width = (box.maxWidth - Gap.s * 2) / _columns;
      _row = width * 1.3 + 28;
      return GridView.builder(
        controller: _scroll,
        padding: EdgeInsets.fromLTRB(Gap.s, Gap.m, Gap.s, MediaQuery.paddingOf(context).bottom + kDockHeight + Gap.xxl),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: _columns, mainAxisExtent: _row),
        itemCount: _leaves.length,
        itemBuilder: (context, i) => _place(i, Size(width, _row)),
      );
    },
  );

  Widget _place(int i, Size size) {
    final leaf = _leaves[i], picked = _picked.contains(leaf.id);
    final tile = _Tile(leaf: leaf, number: i + 1, picked: picked, onTap: () => _tap(leaf.id));
    return DragTarget<int>(
      key: ValueKey(leaf.id),
      onMove: (d) {
        // The page goes to whichever side of this one the finger is on.
        final box = context.findRenderObject() as RenderBox?;
        if (box == null) return;
        final column = i % _columns;
        final x = box.globalToLocal(d.offset).dx - Gap.s - column * size.width + size.width / 2;
        final gap = x < size.width / 2 ? i : i + 1;
        if (gap != _gap) setState(() => _gap = gap);
      },
      builder: (context, _, _) => Stack(
        children: [
          Positioned.fill(
            child: Semantics(
              customSemanticsActions: {
                if (i > 0) const CustomSemanticsAction(label: 'Move earlier'): () => _moveTo(i - 1, {leaf.id}),
                if (i < _leaves.length - 1)
                  const CustomSemanticsAction(label: 'Move later'): () => _moveTo(i + 2, {leaf.id}),
              },
              child: _PageDraggable(
                data: leaf.id,
                dragAnchorStrategy: (_, _, _) => Offset(size.width / 2, size.height / 2),
                onDragStarted: () => setState(() => _dragging = picked ? {..._picked} : {leaf.id}),
                onDragUpdate: _dragged,
                onDragEnd: (_) => _dropped(),
                feedback: _Held(
                  size: size,
                  count: picked ? _picked.length : 1,
                  child: _Tile(leaf: leaf, number: null, picked: false, onTap: () {}),
                ),
                child: AnimatedOpacity(
                  duration: Motion.quick,
                  opacity: _dragging.contains(leaf.id) ? 0.3 : 1,
                  child: tile,
                ),
              ),
            ),
          ),
          if (_gap == i || (_gap == i + 1 && (i + 1) % _columns == 0) || (_gap == i + 1 && i + 1 == _leaves.length))
            Positioned(
              left: _gap == i ? 0 : null,
              right: _gap == i ? null : 0,
              top: Gap.s,
              bottom: 28,
              child: Container(
                width: 4,
                decoration: BoxDecoration(color: context.palette.roe, borderRadius: BorderRadius.circular(2)),
              ),
            ),
        ],
      ),
    );
  }
}

/// A finger has to hold a page before it moves, or the table couldn't be scrolled. A mouse takes it along right away.
class _PageDraggable extends LongPressDraggable<int> {
  const _PageDraggable({
    required super.data,
    required super.feedback,
    required super.child,
    super.dragAnchorStrategy,
    super.onDragStarted,
    super.onDragUpdate,
    super.onDragEnd,
  }) : super(delay: const Duration(milliseconds: 220));

  @override
  DelayedMultiDragGestureRecognizer createRecognizer(GestureMultiDragStartCallback onStart) =>
      _PageDragRecognizer(delay: delay)
        ..onStart = (position) {
          final drag = onStart(position);
          if (drag != null) HapticFeedback.selectionClick();
          return drag;
        };
}

class _PageDragRecognizer extends DelayedMultiDragGestureRecognizer {
  _PageDragRecognizer({super.delay});
  final _atOnce = ImmediateMultiDragGestureRecognizer();

  @override
  MultiDragPointerState createNewPointerState(PointerDownEvent event) =>
      event.kind == PointerDeviceKind.mouse ? _atOnce.createNewPointerState(event) : super.createNewPointerState(event);

  @override
  void dispose() {
    _atOnce.dispose();
    super.dispose();
  }
}

/// What the finger carries.
class _Held extends StatelessWidget {
  const _Held({required this.size, required this.count, required this.child});
  final Size size;
  final int count;
  final Widget child;

  @override
  Widget build(BuildContext context) => SizedBox.fromSize(
    size: size,
    child: Stack(
      children: [
        Positioned.fill(
          child: Transform.scale(
            scale: 1.04,
            child: Material(type: MaterialType.transparency, child: child),
          ),
        ),
        if (count > 1)
          Positioned(
            right: Gap.s,
            top: 0,
            child: Badge(
              label: Text('$count'),
              backgroundColor: context.palette.roe,
              textColor: context.colors.onSecondary,
              largeSize: 24,
              padding: const EdgeInsets.symmetric(horizontal: Gap.s),
            ),
          ),
      ],
    ),
  );
}

class _Tile extends StatelessWidget {
  const _Tile({required this.leaf, required this.number, required this.picked, required this.onTap});
  final _Leaf leaf;
  final int? number;
  final bool picked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final slot = leaf.slot;
    return Semantics(
      button: true,
      selected: picked,
      label: number == null ? null : 'Page $number${slot.page == null ? ', empty' : ''}',
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(Corner.m),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Gap.s, Gap.s, Gap.s, 0),
          child: Column(
            children: [
              Expanded(
                child: Center(
                  child: AspectRatio(
                    aspectRatio: leaf.aspect,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: Colors.white,
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.16),
                                blurRadius: 5,
                                offset: const Offset(0, 1),
                              ),
                            ],
                          ),
                          child: slot.page == null
                              ? null
                              : RotatedBox(
                                  quarterTurns: slot.turns,
                                  child: PdfPageView(
                                    document: leaf.document,
                                    pageNumber: slot.page!,
                                    maximumDpi: 110,
                                    decoration: const BoxDecoration(color: Colors.white),
                                  ),
                                ),
                        ),
                        if (picked)
                          DecoratedBox(
                            decoration: BoxDecoration(
                              color: context.palette.roe.withValues(alpha: 0.12),
                              border: Border.all(color: context.palette.roe, width: 3),
                            ),
                          ),
                        if (picked)
                          Align(
                            alignment: Alignment.topRight,
                            child: Padding(
                              padding: const EdgeInsets.all(6),
                              child: CircleAvatar(
                                radius: 12,
                                backgroundColor: context.palette.roe,
                                child: Icon(Icons.check_rounded, size: 18, color: context.colors.onSecondary),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              SizedBox(
                height: 28,
                child: Center(
                  child: Text(
                    number == null ? '' : '$number',
                    style: context.text.labelMedium!.copyWith(
                      color: picked ? context.palette.roeText : context.palette.quiet,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
