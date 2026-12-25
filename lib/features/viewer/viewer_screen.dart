import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/services.dart';
import '../../core/settings.dart';
import '../../engine/engine.dart' show FieldType;
import '../../l10n/l10n.dart';
import '../../ui/dock.dart';
import '../../ui/feedback.dart';
import '../../ui/file_name.dart';
import '../../ui/keys.dart';
import '../../ui/sheet.dart';
import '../../ui/tokens.dart';
import '../edit/edit_dock.dart';
import '../fill/fill_dock.dart';
import '../fill/form_layer.dart';
import '../fill/signature_sheet.dart' show signInView;
import '../markup/markup_dock.dart';
import '../markup/tools.dart';
import '../redact/redact_dock.dart';
import '../settings/shortcuts_sheet.dart';
import 'bar_room.dart';
import 'contents_panel.dart';
import 'page_menu.dart';
import 'page_moves.dart' show Look;
import 'page_thumb.dart';
import 'search_bar.dart';
import 'search_results.dart';
import 'view_options.dart';
import 'viewer_canvas.dart';
import 'viewer_model.dart';

/// A document, full screen, with bars that get out of the way.
class ViewerScreen extends StatelessWidget {
  const ViewerScreen({super.key});

  static const barHeight = 56.0;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: context.viewer.settings,
    // White bars around a dark page would defeat its purpose. The theme is always there, or everything below it would be
    // thrown away and built anew with each change of tone.
    builder: (context, _) => Theme(
      data: context.viewer.settings.tone == PageTone.night ? darkTheme : Theme.of(context),
      child: const MessageRoom(child: _Screen()),
    ),
  );
}

class _Screen extends StatelessWidget {
  const _Screen();

  @override
  Widget build(BuildContext context) {
    final viewer = context.viewer, safe = MediaQuery.paddingOf(context), wide = context.isWide;
    final still = MediaQuery.disableAnimationsOf(context) ? Duration.zero : Motion.quick;
    viewer.barsStay = MediaQuery.accessibleNavigationOf(context);
    // Where a keyboard leaves hardly any room, what is being typed gets all of it.
    final topAway =
        (wide ? viewer.bare : viewer.tucked) || context.isCramped && viewer.isTyping && !viewer.search.isOpen;
    final dockAway = viewer.tucked || viewer.search.isOpen;
    // It must not lie on top of something being worked on.
    final thumbAway = viewer.bare || viewer.markup.selected != null || viewer.isTyping;
    final foot = max(safe.bottom, MediaQuery.viewInsetsOf(context).bottom) + Gap.m;
    const barHeight = ViewerScreen.barHeight;

    final page = LayoutBuilder(
      builder: (context, box) => Listener(
        // A mouse on its way to the dock brings it back.
        onPointerHover: (e) {
          if (viewer.tucked && !viewer.bare && e.localPosition.dy > box.maxHeight - 96) viewer.tuck(false);
        },
        child: Stack(
          children: [
            Positioned.fill(
              child: _PageKeys(
                child: ValueListenableBuilder(
                  valueListenable: viewer.lift,
                  builder: (context, lift, pages) => TweenAnimationBuilder(
                    tween: Tween(end: lift),
                    duration: viewer.lift.glides ? Motion.quick : Duration.zero,
                    curve: Motion.curve,
                    builder: (context, lift, pages) => Transform.translate(offset: Offset(0, -lift), child: pages),
                    child: pages,
                  ),
                  child: ViewerCanvas(
                    key: viewer.desk,
                    padding: EdgeInsets.only(top: safe.top + barHeight, bottom: safe.bottom + kDockHeight + Gap.xl),
                  ),
                ),
              ),
            ),
            Positioned.fill(
              child: IgnorePointer(
                ignoring: thumbAway,
                child: AnimatedOpacity(
                  opacity: thumbAway ? 0 : 1,
                  duration: still,
                  child: PageThumb(top: safe.top + barHeight + Gap.s, bottom: safe.bottom + kDockHeight + Gap.xl),
                ),
              ),
            ),
            AnimatedPositioned(
              duration: still,
              curve: Motion.curve,
              top: topAway ? -(safe.top + barHeight + 8) : 0,
              left: 0,
              right: 0,
              child: ExcludeFocus(
                excluding: topAway,
                child: _TopBar(key: viewer.bar),
              ),
            ),
            AnimatedPositioned(
              duration: still,
              curve: Motion.curve,
              bottom: dockAway ? -140 : foot,
              left: Gap.s,
              right: Gap.s,
              child: ExcludeFocus(
                excluding: dockAway,
                child: Center(
                  child: KeyedSubtree(key: viewer.dock, child: const _ViewerDock()),
                ),
              ),
            ),
            AnimatedPositioned(
              duration: still,
              curve: Motion.curve,
              bottom: foot + (dockAway ? 0 : kDockHeight + Gap.m),
              left: Gap.s,
              right: Gap.s,
              child: const Center(child: _WayBack()),
            ),
          ],
        ),
      ),
    );

    return _Shortcuts(
      child: Scaffold(
        backgroundColor: context.palette.desk,
        resizeToAvoidBottomInset: false,
        body: Row(
          children: [
            if (wide && (viewer.panel || viewer.search.listed)) ...[
              SizedBox(
                width: 320,
                child: Material(
                  color: context.colors.surface,
                  child: SafeArea(child: viewer.search.listed ? const SearchResults() : const ContentsPanel()),
                ),
              ),
              VerticalDivider(width: 1, color: context.palette.hairline),
            ],
            Expanded(
              child: _TurnKeys(viewer: viewer, child: page),
            ),
          ],
        ),
      ),
    );
  }
}

/// Offers to return to where the reader was before a link, a chapter or a search took them away.
class _WayBack extends StatefulWidget {
  const _WayBack();

  @override
  State<_WayBack> createState() => _WayBackState();
}

class _WayBackState extends State<_WayBack> {
  /// Long enough to notice, but it lies on the page.
  static const _stays = Duration(seconds: 20);
  Look? _from;
  Timer? _timer;
  bool _isOver = false;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final viewer = context.viewer, from = viewer.moves.cameFrom;
    if (from != _from) {
      _from = from;
      _isOver = false;
      _timer?.cancel();
      if (from != null && !viewer.barsStay) {
        _timer = Timer(_stays, () => mounted ? setState(() => _isOver = true) : null);
      }
    }
    final shown = from != null && !_isOver && viewer.isAtRest && !viewer.bare;
    return AnimatedSwitcher(
      duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : Motion.quick,
      child: !shown
          ? const SizedBox.shrink()
          : FloatingSurface(
              child: InkWell(
                onTap: viewer.moves.goBack,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: Gap.l, vertical: Gap.s),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.undo_rounded, size: 20, color: context.colors.primary),
                        const SizedBox(width: Gap.s),
                        Text(
                          from.page == viewer.page ? l10n.previousView : l10n.backToPage(from.page),
                          style: context.text.labelLarge!.copyWith(color: context.colors.primary),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({super.key});

  @override
  Widget build(BuildContext context) {
    final viewer = context.viewer, session = viewer.session, room = BarRoom.of(context, viewer);
    final save = FilledButton.styleFrom(
      minimumSize: const Size(0, 40),
      padding: const EdgeInsets.symmetric(horizontal: Gap.l),
    );
    return Material(
      color: context.colors.surface,
      shape: Border(bottom: BorderSide(color: context.palette.hairline)),
      child: SafeArea(
        bottom: false,
        child: viewer.search.isOpen
            ? const ViewerSearchBar()
            : SizedBox(
                height: ViewerScreen.barHeight,
                child: Row(
                  children: [
                    const SizedBox(width: Gap.xs),
                    IconButton(
                      tooltip: l10n.back,
                      onPressed: () => Navigator.maybePop(context),
                      icon: const Icon(Icons.arrow_back_rounded),
                    ),
                    const SizedBox(width: Gap.xs),
                    Expanded(
                      // Larger letters would leave room for hardly any of them.
                      child: MediaQuery.withClampedTextScaling(
                        maxScaleFactor: 1.15,
                        child: Semantics(
                          container: true,
                          header: true,
                          child: FileName(session.source.title, style: context.text.titleMedium!),
                        ),
                      ),
                    ),
                    // Before undo and redo, so those stay where they are when it goes. A second click may land there.
                    if (viewer.canSave)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: Gap.xs),
                        child: Tooltip(
                          message: withKeys(l10n.save, 'Ctrl S'),
                          excludeFromSemantics: true,
                          // Places marked for redaction come first, and the dock has the button for them.
                          child: viewer.mode == ViewerMode.redact && viewer.redact.spots.isNotEmpty
                              ? FilledButton.tonal(
                                  style: save,
                                  onPressed: () => viewer.save(context),
                                  child: Text(l10n.save),
                                )
                              : FilledButton(
                                  style: save,
                                  onPressed: () => viewer.save(context),
                                  child: Text(l10n.save),
                                ),
                        ),
                      ),
                    if (room.undo)
                      IconButton(
                        tooltip: withKeys(
                          viewer.canUndo ? l10n.undoStep(inSentence(viewer.undoLabel!)) : l10n.undo,
                          'Ctrl Z',
                        ),
                        onPressed: viewer.canUndo ? () => attempt(context, viewer.undo) : null,
                        icon: const Icon(Icons.undo_rounded),
                      ),
                    if (room.redo)
                      IconButton(
                        tooltip: withKeys(
                          viewer.canRedo ? l10n.redoStep(inSentence(viewer.redoLabel!)) : l10n.redo,
                          'Ctrl Y',
                        ),
                        onPressed: viewer.canRedo ? () => attempt(context, viewer.redo) : null,
                        icon: const Icon(Icons.redo_rounded),
                      ),
                    if (room.search)
                      IconButton(
                        tooltip: withKeys(l10n.searchInDocument, 'Ctrl F'),
                        onPressed: viewer.search.open,
                        icon: const Icon(Icons.search_rounded),
                      ),
                    if (room.bookmark)
                      IconButton(
                        tooltip: withKeys(viewer.isBookmarked ? l10n.removeBookmark : l10n.addBookmark, 'Ctrl B'),
                        onPressed: viewer.toggleBookmark,
                        isSelected: viewer.isBookmarked,
                        icon: const Icon(Icons.bookmark_outline_rounded),
                        selectedIcon: Icon(Icons.bookmark_rounded, color: context.palette.roe),
                      ),
                    Builder(
                      builder: (button) => IconButton(
                        tooltip: l10n.more,
                        onPressed: () => showViewerMenu(
                          context,
                          from: button.place,
                          search: !room.search,
                          bookmark: !room.bookmark && viewer.canBookmark,
                          redo: !room.redo && viewer.canRedo,
                        ),
                        icon: const Icon(Icons.more_vert_rounded),
                      ),
                    ),
                    const SizedBox(width: Gap.xs),
                  ],
                ),
              ),
      ),
    );
  }
}

class _ViewerDock extends StatelessWidget {
  const _ViewerDock();

  @override
  Widget build(BuildContext context) {
    final viewer = context.viewer, wide = context.isWide;
    if (viewer.selection.isNotEmpty) {
      return Dock(
        id: 'selection',
        children: [
          DockButton(icon: Icons.copy_rounded, label: l10n.copy, onPressed: () => viewer.copySelection(context)),
          for (final tool in [MarkTool.highlight, MarkTool.underline, if (wide) MarkTool.strikeout])
            DockButton(
              icon: tool.icon,
              label: tool.label,
              tint: Color(0xFF000000 | viewer.markup.styleOf(tool).color),
              onPressed: () => viewer.markSelection(tool),
            ),
          DockButton(
            icon: Icons.add_comment_outlined,
            label: l10n.comment,
            onPressed: () => viewer.commentSelection(context),
          ),
          DockButton(icon: Icons.edit_note_rounded, label: l10n.edit, onPressed: viewer.editSelection),
          if (context.isRoomy)
            DockButton(icon: Icons.visibility_off_outlined, label: l10n.redact, onPressed: viewer.redactSelection),
          DockButton(icon: Icons.more_horiz_rounded, label: l10n.more, onOpen: (at) => showSelectionMenu(viewer, at)),
        ],
      );
    }
    final markup = viewer.markup;
    if (viewer.mode == ViewerMode.redact) return const RedactDock();
    if (viewer.mode == ViewerMode.edit) return const EditDock();
    if (viewer.mode == ViewerMode.fill && markup.typing == null && markup.selected == null) return const FillDock();
    if (viewer.mode == ViewerMode.markup || !markup.isIdle) return const MarkupDock();
    return Dock(
      id: 'read',
      children: [
        DockButton(
          icon: Icons.toc_rounded,
          label: l10n.contents,
          selected: context.isWide && viewer.panel,
          onOpen: (at) => context.isWide ? viewer.togglePanel() : showContentsSheet(context, from: at),
        ),
        DockButton(icon: Icons.draw_outlined, label: l10n.annotate, onPressed: () => viewer.enter(ViewerMode.markup)),
        DockButton(icon: Icons.edit_document, label: l10n.fillSign, onPressed: () => viewer.enter(ViewerMode.fill)),
        DockButton(icon: Icons.edit_note_rounded, label: l10n.edit, onPressed: () => viewer.enter(ViewerMode.edit)),
        // Phones have this in the menu, to keep the dock calm.
        if (context.isRoomy)
          DockButton(
            icon: Icons.visibility_off_outlined,
            label: l10n.redact,
            onPressed: () => viewer.enter(ViewerMode.redact),
          ),
        DockButton(
          icon: Icons.format_size_rounded,
          label: l10n.view,
          onOpen: (at) => showViewOptions(context, from: at),
        ),
      ],
    );
  }
}

/// Keyboard shortcuts for desktop, and for tablets with a keyboard. `showShortcuts` lists them.
class _Shortcuts extends StatelessWidget {
  const _Shortcuts({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final viewer = context.viewer, search = viewer.search, moves = viewer.moves;
    SingleActivator key(LogicalKeyboardKey key, {bool shift = false}) => SingleActivator(key, shift: shift);
    SingleActivator ctrl(LogicalKeyboardKey key, {bool shift = false}) =>
        SingleActivator(key, control: true, shift: shift);
    return CallbackShortcuts(
      bindings: {
        ctrl(LogicalKeyboardKey.keyF): search.open,
        if (search.matches.isNotEmpty) ...{
          key(LogicalKeyboardKey.f3): () => search.step(1),
          key(LogicalKeyboardKey.f3, shift: true): () => search.step(-1),
        },
        ctrl(LogicalKeyboardKey.keyO): () => viewer.onOpenAnother?.call(),
        ctrl(LogicalKeyboardKey.keyG): () => askPage(context, viewer),
        ctrl(LogicalKeyboardKey.keyS): () {
          if (viewer.canSave) viewer.save(context);
        },
        ctrl(LogicalKeyboardKey.keyS, shift: true): () => viewer.saveCopy(context),
        ctrl(LogicalKeyboardKey.keyW): () => viewer.onClose?.call(),
        if (viewer.edit.look case final look?) ...{
          ctrl(LogicalKeyboardKey.keyB): () => viewer.edit.restyle(look.copyWith(bold: !look.bold)),
          ctrl(LogicalKeyboardKey.keyI): () => viewer.edit.restyle(look.copyWith(italic: !look.italic)),
        } else if (viewer.canBookmark)
          ctrl(LogicalKeyboardKey.keyB): viewer.toggleBookmark,
        if (context.services.files.canPrint) ctrl(LogicalKeyboardKey.keyP): () => viewer.print(context),
        // Some keyboards need Shift for a plus.
        for (final plus in const [LogicalKeyboardKey.equal, LogicalKeyboardKey.add, LogicalKeyboardKey.numpadAdd]) ...{
          ctrl(plus): () => moves.zoom(1),
          ctrl(plus, shift: true): () => moves.zoom(1),
        },
        for (final minus in const [LogicalKeyboardKey.minus, LogicalKeyboardKey.numpadSubtract])
          ctrl(minus): () => moves.zoom(-1),
        for (final zero in const [LogicalKeyboardKey.digit0, LogicalKeyboardKey.numpad0])
          ctrl(zero): () => moves.fit(whole: true),
        for (final one in const [LogicalKeyboardKey.digit1, LogicalKeyboardKey.numpad1]) ctrl(one): moves.actualSize,
        for (final two in const [LogicalKeyboardKey.digit2, LogicalKeyboardKey.numpad2]) ctrl(two): moves.fit,
        ctrl(LogicalKeyboardKey.pageDown): () => moves.step(1),
        ctrl(LogicalKeyboardKey.pageUp): () => moves.step(-1),
        const SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true): moves.goBack,
        key(LogicalKeyboardKey.f6): () => _hop(viewer),
        key(LogicalKeyboardKey.f1): () => showShortcuts(context),
        ctrl(LogicalKeyboardKey.slash): () => showShortcuts(context),
        // With nothing left to close, the keys go back from the buttons to the pages.
        key(LogicalKeyboardKey.escape): () => viewer.stepBack() ? null : FocusManager.instance.primaryFocus?.unfocus(),
        // While typing, these belong to the text field.
        if (!viewer.isTyping) ...{
          ctrl(LogicalKeyboardKey.keyZ): () => attempt(context, viewer.undo),
          ctrl(LogicalKeyboardKey.keyZ, shift: true): () => attempt(context, viewer.redo),
          ctrl(LogicalKeyboardKey.keyY): () => attempt(context, viewer.redo),
          if (viewer.mode == ViewerMode.read) ...{
            ctrl(LogicalKeyboardKey.keyA): () => viewer.pdf.textSelectionDelegate.selectAllText(),
            if (viewer.selection.isNotEmpty) ctrl(LogicalKeyboardKey.keyC): () => viewer.copySelection(context),
          },
          if (viewer.markup.selected case final picked?) ...{
            // Never something out of sight: the first press shows what the second will delete.
            for (final away in const [LogicalKeyboardKey.delete, LogicalKeyboardKey.backspace])
              key(away): () => moves.sees(picked.page, picked.rect)
                  ? viewer.markup.delete([picked])
                  : moves.reveal(picked.page, picked.rect),
            ctrl(LogicalKeyboardKey.keyD): () => viewer.markup.duplicate(picked),
            ctrl(LogicalKeyboardKey.keyC): () => viewer.markup.copy(picked),
          },
          ctrl(LogicalKeyboardKey.keyV): () => viewer.markup.paste(viewer.page),
          if (viewer.redact.picked case final box?)
            for (final away in const [LogicalKeyboardKey.delete, LogicalKeyboardKey.backspace])
              key(away): () => viewer.redact.remove(box),
          if (viewer.edit.picks.isNotEmpty) ...{
            key(LogicalKeyboardKey.delete): viewer.edit.delete,
            key(LogicalKeyboardKey.backspace): viewer.edit.delete,
          },
        },
      },
      child: child,
    );
  }
}

/// Takes the keyboard from the pages to the tools below them, to the bar above, and back again.
void _hop(ViewerModel viewer) {
  final now = FocusManager.instance.primaryFocus?.context;
  final areas = <BuildContext>[?viewer.dock.currentContext, ?viewer.bar.currentContext];
  bool isIn(BuildContext area, BuildContext? spot) {
    var found = false;
    spot?.visitAncestorElements((e) => !(found = e == area));
    return found;
  }

  final at = areas.indexWhere((area) => isIn(area, now));
  for (final area in areas.skip(at + 1)) {
    final first = FocusManager.instance.rootScope.traversalDescendants.where((n) => isIn(area, n.context)).firstOrNull;
    if (first != null) return first.requestFocus();
  }
  // Without anything in focus, the pages take it.
  FocusManager.instance.primaryFocus?.unfocus();
}

/// The keys that only ever turn pages. They work from the pages, and from a button in a bar as well.
class _TurnKeys extends StatelessWidget {
  const _TurnKeys({required this.viewer, required this.child});
  final ViewerModel viewer;
  final Widget child;

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      if (!viewer.isTyping) ...{
        const SingleActivator(LogicalKeyboardKey.pageDown): () => viewer.moves.turn(1),
        const SingleActivator(LogicalKeyboardKey.pageUp): () => viewer.moves.turn(-1),
        const SingleActivator(LogicalKeyboardKey.home): () => viewer.moves.jump(() => viewer.moves.goTo(1)),
        const SingleActivator(LogicalKeyboardKey.end): () =>
            viewer.moves.jump(() => viewer.moves.goTo(viewer.session.pageCount, down: 1)),
      },
    },
    child: child,
  );
}

/// Keys that move the pages. Only while the pages have the focus, because buttons and lists use the same keys.
class _PageKeys extends StatefulWidget {
  const _PageKeys({required this.child});
  final Widget child;

  @override
  State<_PageKeys> createState() => _PageKeysState();
}

class _PageKeysState extends State<_PageKeys> {
  final _focus = FocusNode();
  bool _inHand = false;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_reclaim);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_reclaim);
    _focus.dispose();
    super.dispose();
  }

  /// When a button or a field lets go of the keyboard and nothing else takes it, the pages have it again. Otherwise
  /// every shortcut would be dead until the next click.
  void _reclaim() {
    final now = FocusManager.instance.primaryFocus;
    if (now is FocusScopeNode && now == _focus.enclosingScope && ModalRoute.of(context)?.isCurrent == true) {
      _focus.requestFocus();
    }
  }

  @override
  Widget build(BuildContext context) {
    final viewer = context.viewer, moves = viewer.moves, marks = viewer.markup, form = viewer.form, edit = viewer.edit;
    final field = form.current, signs = marks.tool == MarkTool.sign;
    // The button that led here still has the keys. What is in hand on the page needs them.
    final inHand = signs || edit.typing == null && viewer.mode == ViewerMode.edit;
    if (inHand && !_inHand) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ModalRoute.of(context)?.isCurrent == true) _focus.requestFocus();
      });
    }
    _inHand = inHand;
    SingleActivator key(LogicalKeyboardKey key, {bool shift = false}) => SingleActivator(key, shift: shift);
    // Arrows move the picked mark if it is in sight, else the page.
    void arrow(Offset by, {double step = 1}) {
      if (edit.nudge(by * step)) return;
      final picked = marks.selected;
      if (picked != null && moves.sees(picked.page, picked.rect) && marks.nudge(by * step)) return;
      if (form.choose((by.dx + by.dy).toInt())) return;
      if (field?.type == FieldType.dropdown && by.dy > 0) {
        actOn(context, viewer, field!);
        return;
      }
      moves.nudge(by);
    }

    return CallbackShortcuts(
      bindings: {
        if (!viewer.isTyping) ...{
          for (final (arrowKey, by) in const [
            (LogicalKeyboardKey.arrowDown, Offset(0, 1)),
            (LogicalKeyboardKey.arrowUp, Offset(0, -1)),
            (LogicalKeyboardKey.arrowRight, Offset(1, 0)),
            (LogicalKeyboardKey.arrowLeft, Offset(-1, 0)),
          ]) ...{
            key(arrowKey): () => arrow(by),
            if (marks.selected != null || edit.picks.isNotEmpty) key(arrowKey, shift: true): () => arrow(by, step: 10),
          },
          // Every binding that fits a key runs, so a key can only be listed for one thing at a time.
          if (field == null) ...{
            key(LogicalKeyboardKey.space): () => moves.turn(1),
            key(LogicalKeyboardKey.space, shift: true): () => moves.turn(-1),
          } else if (!signs)
            for (final act in const [
              LogicalKeyboardKey.space,
              LogicalKeyboardKey.enter,
              LogicalKeyboardKey.numpadEnter,
            ])
              key(act): () => useField(context, viewer, field),
        },
        if (signs)
          for (final enter in const [LogicalKeyboardKey.enter, LogicalKeyboardKey.numpadEnter])
            key(enter): () => unawaited(signInView(viewer)),
        if (!viewer.isTyping)
          for (final menu in [key(LogicalKeyboardKey.contextMenu), key(LogicalKeyboardKey.f10, shift: true)])
            menu: () => showMenuByKey(viewer),
        if (viewer.mode == ViewerMode.edit && edit.typing == null) ...{
          key(LogicalKeyboardKey.tab): () => edit.step(1, from: moves.largest),
          key(LogicalKeyboardKey.tab, shift: true): () => edit.step(-1, from: moves.largest),
        },
        if (edit.picks.isNotEmpty && edit.typing == null)
          for (final enter in const [LogicalKeyboardKey.enter, LogicalKeyboardKey.numpadEnter])
            key(enter): edit.startTyping,
        // In a form Tab goes from field to field, as on paper, and not to the buttons around it. Escape gives it back.
        if (viewer.mode == ViewerMode.fill && form.hasFields && marks.typing == null && marks.selected == null)
          for (final (back, by) in const [(false, 1), (true, -1)])
            key(LogicalKeyboardKey.tab, shift: back): () {
              marks.take(null);
              form.step(by);
            }
        // Before that it leads into the form. Backwards it still leads to the buttons.
        else if (viewer.mode == ViewerMode.read && form.hasFields && viewer.isAtRest)
          key(LogicalKeyboardKey.tab): () {
            viewer.fillField();
            form.step(1);
          }
        // Reading on has put the bars away. Tab brings them back and goes on to their buttons.
        else if (viewer.tucked)
          for (final back in const [false, true])
            key(LogicalKeyboardKey.tab, shift: back): () {
              viewer.toggleBars();
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) back ? _focus.previousFocus() : _focus.nextFocus();
              });
            },
      },
      child: Focus(focusNode: _focus, autofocus: true, child: widget.child),
    );
  }
}
