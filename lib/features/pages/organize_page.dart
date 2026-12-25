import 'dart:async';
import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart' hide PdfPoint, PdfRect;

import '../../core/services.dart';
import '../../engine/engine.dart';
import '../../l10n/l10n.dart';
import '../../ui/dock.dart';
import '../../ui/feedback.dart';
import '../../ui/keys.dart';
import '../../ui/sheet.dart';
import '../../ui/tokens.dart';
import '../tools/exports.dart';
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

  /// The page the arrow keys are on. Null until they are used.
  int? _cursor;

  /// Whether something was just done with the chosen pages. The next one chosen then starts a new choice.
  bool _isDealt = false;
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

  void _change(List<_Leaf> next) {
    _hush();
    setState(() {
      _past.add(_leaves);
      _future.clear();
      _leaves = next;
      _picked.retainAll(next.map((l) => l.id));
    });
  }

  /// What was said about the last change is no longer true, and its Undo would undo something else.
  void _hush() => ScaffoldMessenger.of(context).hideCurrentSnackBar();

  void _step(List<List<_Leaf>> from, List<List<_Leaf>> to) {
    if (from.isEmpty) return;
    _hush();
    setState(() {
      to.add(_leaves);
      _leaves = from.removeLast();
      _picked.retainAll(_leaves.map((l) => l.id));
    });
  }

  void _undo() => _step(_past, _future);

  void _turn(int by) {
    _change([for (final l in _leaves) _picked.contains(l.id) ? _Leaf(l.id, l.slot.turned(by), l.document) : l]);
    _isDealt = true;
  }

  void _duplicate() {
    final many = _picked.length;
    _change([
      for (final l in _leaves) ...[l, if (_picked.contains(l.id)) _Leaf(_nextId++, l.slot, l.document)],
    ]);
    _isDealt = true;
    say(context, l10n.pagesDuplicated(many), action: l10n.undo, onAction: _undo);
  }

  void _delete() {
    final many = _picked.length;
    if (many == _leaves.length) return say(context, l10n.aDocumentNeedsAtLeast);
    _change([
      for (final l in _leaves)
        if (!_picked.contains(l.id)) l,
    ]);
    say(context, l10n.pagesDeleted(many), action: l10n.undo, onAction: _undo);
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

  Future<void> _askWhere({required Rect from}) async {
    final one = _picked.length == 1, moving = {..._picked}, count = _leaves.length;
    final gap = await showChoices<Future<int?> Function()>(
      context,
      from: from,
      title: one ? l10n.movePage : l10n.movePages(_picked.length),
      choices: [
        SheetChoice(() async => 0, Icons.first_page_rounded, l10n.toTheBeginning),
        SheetChoice(() async => count, Icons.last_page_rounded, l10n.toTheEnd),
        SheetChoice(
          () async {
            int? place(String typed) => switch (int.tryParse(typed.trim())) {
              final n? when n >= 1 && n <= count => n,
              _ => null,
            };
            final typed = await askText(
              context,
              title: l10n.moveBeforePage,
              hint: l10n.fromTo(count),
              action: l10n.move,
              keyboard: TextInputType.number,
              check: (typed) => place(typed) == null ? l10n.enterFromTo(count) : null,
            );
            return typed == null ? null : place(typed)! - 1;
          },
          Icons.input_rounded,
          l10n.beforeAnotherPage,
          detail: hasKeyboard ? l10n.pagesCanAlsoDragged : l10n.pagesCanAlsoHeldDragged,
        ),
      ],
    );
    final place = await gap?.call();
    if (place == null || !mounted) return;
    _moveTo(place, moving);
    _isDealt = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _show(_leaves.indexWhere((l) => moving.contains(l.id))));
  }

  static Future<List<Incoming>> _noFiles() async => const [];

  Future<void> _add({required Rect from}) async {
    // New pages follow the last chosen one, or go at the end.
    final last = _leaves.lastIndexWhere((l) => _picked.contains(l.id));
    final at = last < 0 ? _leaves.length : last + 1;
    final choice = await showChoices<Future<List<Incoming>> Function()?>(
      context,
      from: from,
      title: l10n.addPages,
      note: last < 0 ? l10n.addedAtEndAddPages : l10n.addedAfter(at),
      choices: [
        if (context.services.files.canScan)
          SheetChoice(() async => [?await Incoming.scan(context)], Icons.document_scanner_outlined, l10n.scanPaper),
        SheetChoice(
          () async => [?await Incoming.scan(context, photos: true)],
          Icons.photo_library_outlined,
          l10n.scanFromPhotos,
        ),
        SheetChoice(
          () => Incoming.pick(context),
          Icons.library_add_outlined,
          l10n.fromFiles,
          detail: l10n.pdfsAndPictures,
        ),
        SheetChoice(_noFiles, Icons.note_add_outlined, l10n.blankPage),
      ],
    );
    if (choice != null && mounted) await _addFrom(choice, at);
  }

  /// Adds what [choice] brings after page [at].
  Future<void> _addFrom(Future<List<Incoming>> Function() choice, int at) async {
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
      _isDealt = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _show(at));
  }

  Future<void> _export({required Rect from}) => exportPages(
    context,
    widget.viewer,
    plan: [for (final l in _chosen) l.slot],
    numbers: [
      for (final (i, l) in _leaves.indexed)
        if (_picked.contains(l.id)) i + 1,
    ],
    from: from,
    // Opening it would leave this page, and what was arranged here along with it.
    open: _changed ? null : widget.viewer.onOpenAnother,
  );

  /// Everything for the chosen pages, at the pointer.
  Future<void> _showMenu(int id, Offset at) async {
    if (!_picked.contains(id)) {
      setState(() {
        _picked
          ..clear()
          ..add(id);
        _anchor = id;
      });
    }
    final from = at & Size.zero, some = _picked.length > 1;
    final choice = await showChoices<VoidCallback>(
      context,
      from: from,
      width: 280,
      choices: [
        SheetChoice(() => _turn(1), Icons.rotate_right_rounded, l10n.rotateRight),
        SheetChoice(() => _turn(-1), Icons.rotate_left_rounded, l10n.rotateLeft),
        SheetChoice(_duplicate, Icons.copy_all_rounded, l10n.duplicate),
        SheetChoice(() => _askWhere(from: from), Icons.low_priority_rounded, l10n.move),
        SheetChoice(() => _add(from: from), Icons.add_rounded, l10n.addPagesAfter),
        SheetChoice(
          () => _export(from: from),
          Icons.file_copy_outlined,
          some ? l10n.saveShareThesePages : l10n.saveSharePage,
        ),
        SheetChoice(_delete, Icons.delete_outline_rounded, l10n.delete, danger: true),
      ],
    );
    if (mounted) choice?.call();
  }

  // Leaving -----------------------------------------------------------------------------------------------------------

  Future<void> _done() async {
    if (!_changed) return Navigator.pop(context);
    final viewer = widget.viewer, leaves = _leaves;
    final ok = await attemptSlowly(context, l10n.updatingPages, () async {
      await _session.rearrange(l10n.organizePages, [for (final l in leaves) l.slot]);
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
    // Goes on with the pages just added or chosen, or else where the reader was. Turned and added pages can change the
    // widest page, so fit the view again.
    final chosen = leaves.indexWhere((l) => _picked.contains(l.id));
    viewer.startAfreshAt(chosen >= 0 ? chosen + 1 : now(viewer.page) ?? viewer.page);
    Navigator.pop(context);
  }

  Future<void> _leave() async {
    final sure = await confirm(
      context,
      title: l10n.discardPageChanges,
      body: l10n.theDocumentRemainsAs,
      action: l10n.discard,
    );
    if (sure && mounted) Navigator.pop(context);
  }

  // Dragging ----------------------------------------------------------------------------------------------------------

  final _scroll = ScrollController();
  final _gridKey = GlobalKey();
  Timer? _scrollTimer;
  Set<int> _dragging = const {};

  /// How far a held page has been taken. A page that is held and let go was only meant to be chosen.
  double _carried = 0;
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
    _carried += d.delta.distance;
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
      if (_carried < 12) _picked.addAll(moving);
    });
    if (_carried >= 12 && gap != null) _moveTo(gap, moving);
  }

  // Screen ------------------------------------------------------------------------------------------------------------

  void _tap(int id) => setState(() {
    if (HardwareKeyboard.instance.isShiftPressed && _anchor != null) return _pickTo(id);
    if (_isDealt && !_picked.contains(id)) _picked.clear();
    _isDealt = false;
    _picked.contains(id) ? _picked.remove(id) : _picked.add(id);
    _anchor = id;
    if (_cursor != null) _cursor = id;
  });

  /// Chooses everything between the anchor and [id].
  void _pickTo(int id) {
    final from = _leaves.indexWhere((l) => l.id == _anchor), to = _leaves.indexWhere((l) => l.id == id);
    if (from < 0 || to < 0) return;
    _picked.addAll([for (var i = min(from, to); i <= max(from, to); i++) _leaves[i].id]);
  }

  /// Moves the cursor of the arrow keys by [by] pages. With Shift held it takes along what it passes.
  void _walk(int by) {
    final now = _leaves.indexWhere((l) => l.id == _cursor);
    final start = now < 0 ? _leaves.indexWhere((l) => l.id == _anchor) : now;
    final next = start < 0 ? widget.viewer.page - 1 : start + (now < 0 ? 0 : by);
    final to = next.clamp(0, _leaves.length - 1);
    setState(() {
      _cursor = _leaves[to].id;
      // Shift goes on from wherever the cursor was without it.
      if (!HardwareKeyboard.instance.isShiftPressed) {
        _anchor = _cursor;
        return;
      }
      _anchor ??= _leaves[start < 0 ? to : start].id;
      _pickTo(_cursor!);
    });
    _keepInView(to);
  }

  void _keepInView(int index) {
    if (!_scroll.hasClients) return;
    final at = _scroll.position, top = (index ~/ _columns) * _row, room = _dockRoom(context);
    if (top < at.pixels) _scroll.jumpTo(max(0, top));
    if (top + _row > at.pixels + at.viewportDimension - room) {
      _scroll.jumpTo(min(at.maxScrollExtent, top + _row - at.viewportDimension + room));
    }
  }

  /// With nothing chosen, there is nothing to choose on from either.
  void _letGo() {
    _picked.clear();
    _anchor = null;
  }

  void _pickAll() => setState(() {
    _picked.length == _leaves.length ? _letGo() : _picked.addAll(_leaves.map((l) => l.id));
    _isDealt = false;
  });

  /// What the dock covers at the bottom.
  static double _dockRoom(BuildContext context) =>
      MediaQuery.paddingOf(context).bottom +
      MediaQuery.textScalerOf(context).scale(kDockHeight).clamp(kDockHeight, 84) +
      Gap.xl;

  @override
  Widget build(BuildContext context) {
    SingleActivator ctrl(LogicalKeyboardKey key, {bool shift = false}) =>
        SingleActivator(key, control: true, shift: shift);
    final some = _picked.isNotEmpty;
    return PopScope(
      canPop: !_changed && !some,
      onPopInvokedWithResult: (popped, _) {
        if (popped) return;
        some ? setState(_letGo) : _leave();
      },
      child: CallbackShortcuts(
        bindings: {
          ctrl(LogicalKeyboardKey.keyA): _pickAll,
          ctrl(LogicalKeyboardKey.keyZ): _undo,
          ctrl(LogicalKeyboardKey.keyY): () => _step(_future, _past),
          ctrl(LogicalKeyboardKey.keyZ, shift: true): () => _step(_future, _past),
          if (some) const SingleActivator(LogicalKeyboardKey.delete): _delete,
          if (!_busy) ctrl(LogicalKeyboardKey.keyS): _done,
          if (some) ctrl(LogicalKeyboardKey.keyR): () => _turn(1),
          if (some) ctrl(LogicalKeyboardKey.keyR, shift: true): () => _turn(-1),
          const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.maybePop(context),
        },
        child: Focus(
          skipTraversal: true,
          child: Scaffold(
            backgroundColor: context.palette.desk,
            appBar: AppBar(
              leading: IconButton(
                tooltip: some ? l10n.clearSelection : l10n.close,
                onPressed: () => Navigator.maybePop(context),
                icon: const Icon(Icons.close_rounded),
              ),
              titleSpacing: Gap.xs,
              title: LayoutBuilder(
                builder: (context, box) => FittedBox(
                  fit: BoxFit.scaleDown,
                  // With undo and redo beside it, a small phone has room for one word.
                  child: Text(
                    some ? l10n.selectedCount(_picked.length) : (box.maxWidth < 130 ? l10n.pages : l10n.organizePages),
                  ),
                ),
              ),
              actions: [
                if (_past.isNotEmpty || _future.isNotEmpty) ...[
                  IconButton(
                    tooltip: l10n.undo,
                    onPressed: _past.isEmpty ? null : () => _step(_past, _future),
                    icon: const Icon(Icons.undo_rounded),
                  ),
                  IconButton(
                    tooltip: l10n.redo,
                    onPressed: _future.isEmpty ? null : () => _step(_future, _past),
                    icon: const Icon(Icons.redo_rounded),
                  ),
                ],
                Padding(
                  padding: const EdgeInsets.only(left: Gap.xs, right: Gap.m),
                  child: FilledButton(
                    style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
                    onPressed: _busy ? null : _done,
                    child: Text(l10n.done),
                  ),
                ),
              ],
            ),
            body: Stack(
              children: [
                Positioned.fill(child: _table()),
                if (_busy) Center(child: CircularProgressIndicator(semanticsLabel: l10n.addingPages)),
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
            // A phone has room for one of these. It gets everywhere, too.
            if (context.isRoomy)
              DockButton(icon: Icons.rotate_left_rounded, label: l10n.rotateLeft, onPressed: () => _turn(-1)),
            DockButton(
              icon: Icons.rotate_right_rounded,
              label: context.isRoomy ? l10n.rotateRight : l10n.rotate,
              name: l10n.rotateRight,
              onPressed: () => _turn(1),
            ),
            DockButton(
              icon: Icons.low_priority_rounded,
              label: l10n.move,
              onOpen: (at) => _askWhere(from: at),
            ),
            DockButton(icon: Icons.delete_outline_rounded, label: l10n.delete, onPressed: _delete),
            DockButton(
              icon: Icons.file_copy_outlined,
              label: l10n.extract,
              name: l10n.saveShareThesePages,
              onOpen: (at) => _export(from: at),
            ),
            DockButton(icon: Icons.copy_all_rounded, label: l10n.duplicate, onPressed: _duplicate),
            _addButton(l10n.add),
          ]
        : [
            _addButton(l10n.addPages),
            DockButton(icon: Icons.select_all_rounded, label: l10n.selectAll, onPressed: _pickAll),
          ],
  );

  Widget _addButton(String label) => DockButton(
    icon: Icons.add_rounded,
    label: label,
    onOpen: _busy ? null : (at) => _add(from: at),
  );

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent || HardwareKeyboard.instance.isControlPressed) return KeyEventResult.ignored;
    final go = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => -1,
      LogicalKeyboardKey.arrowRight => 1,
      LogicalKeyboardKey.arrowUp => -_columns,
      LogicalKeyboardKey.arrowDown => _columns,
      LogicalKeyboardKey.home => -_leaves.length,
      LogicalKeyboardKey.end => _leaves.length,
      _ => null,
    };
    if (go != null) {
      _walk(go);
      return KeyEventResult.handled;
    }
    if (event.logicalKey != LogicalKeyboardKey.space || _cursor == null) return KeyEventResult.ignored;
    if (event is KeyDownEvent) _tap(_cursor!);
    return KeyEventResult.handled;
  }

  /// One stop for Tab, with the arrow keys to get around inside.
  Widget _table() => Focus(autofocus: true, onKeyEvent: _onKey, child: _grid());

  Widget _grid() => LayoutBuilder(
    key: _gridKey,
    builder: (context, box) {
      _columns = max(2, (box.maxWidth - Gap.s * 2) ~/ (context.isWide ? 200 : 150));
      final width = (box.maxWidth - Gap.s * 2) / _columns;
      _row = width * 1.3 + 28;
      return GridView.builder(
        controller: _scroll,
        padding: EdgeInsets.fromLTRB(Gap.s, Gap.m, Gap.s, _dockRoom(context)),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: _columns, mainAxisExtent: _row),
        itemCount: _leaves.length,
        itemBuilder: (context, i) => _place(i, Size(width, _row)),
      );
    },
  );

  Widget _place(int i, Size size) {
    final leaf = _leaves[i], picked = _picked.contains(leaf.id);
    final tile = _Tile(
      leaf: leaf,
      number: i + 1,
      picked: picked,
      hasCursor: _cursor == leaf.id,
      onTap: () => _tap(leaf.id),
      onMenu: (at) => _showMenu(leaf.id, at),
    );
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
                if (i > 0) CustomSemanticsAction(label: l10n.moveEarlier): () => _moveTo(i - 1, {leaf.id}),
                if (i < _leaves.length - 1)
                  CustomSemanticsAction(label: l10n.moveLater): () => _moveTo(i + 2, {leaf.id}),
              },
              child: _PageDraggable(
                data: leaf.id,
                dragAnchorStrategy: (_, _, _) => Offset(size.width / 2, size.height / 2),
                onDragStarted: () => setState(() {
                  _carried = 0;
                  _dragging = picked ? {..._picked} : {leaf.id};
                }),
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
  const _Tile({
    required this.leaf,
    required this.number,
    required this.picked,
    this.hasCursor = false,
    required this.onTap,
    this.onMenu,
  });
  final _Leaf leaf;
  final int? number;

  /// Whether it is chosen, and whether the arrow keys are on it.
  final bool picked, hasCursor;
  final VoidCallback onTap;
  final ValueChanged<Offset>? onMenu;

  @override
  Widget build(BuildContext context) {
    final slot = leaf.slot;
    return Semantics(
      button: true,
      selected: picked,
      label: switch (number) {
        null => null,
        final n when slot.page == null => l10n.emptyPage(n),
        final n => l10n.pageNumber(n),
      },
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        onSecondaryTapUp: onMenu == null ? null : (d) => onMenu!(d.globalPosition),
        canRequestFocus: false,
        borderRadius: BorderRadius.circular(Corner.m),
        child: Container(
          decoration: hasCursor
              ? BoxDecoration(
                  border: Border.all(color: context.colors.primary, width: 2),
                  borderRadius: BorderRadius.circular(Corner.m),
                )
              : null,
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
