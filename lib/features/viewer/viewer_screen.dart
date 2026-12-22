import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/services.dart';
import '../../ui/dock.dart';
import '../../ui/feedback.dart';
import '../../ui/tokens.dart';
import '../edit/edit_dock.dart';
import '../fill/fill_dock.dart';
import '../markup/markup_dock.dart';
import '../markup/tools.dart';
import '../redact/redact_dock.dart';
import 'contents_panel.dart';
import 'page_thumb.dart';
import 'reader_page.dart';
import 'search_bar.dart';
import 'view_options.dart';
import 'viewer_canvas.dart';
import 'viewer_model.dart';

/// A document, full screen, with bars that get out of the way.
class ViewerScreen extends StatelessWidget {
  const ViewerScreen({super.key});

  static const barHeight = 56.0;

  @override
  Widget build(BuildContext context) {
    final viewer = context.viewer, safe = MediaQuery.paddingOf(context);
    final still = MediaQuery.disableAnimationsOf(context) ? Duration.zero : Motion.quick;
    final showPanel = context.isWide && viewer.panel;

    final page = Stack(
      children: [
        Positioned.fill(
          child: _PageKeys(
            child: ViewerCanvas(
              padding: EdgeInsets.only(top: safe.top + barHeight, bottom: safe.bottom + kDockHeight + Gap.xl),
            ),
          ),
        ),
        Positioned.fill(
          child: IgnorePointer(
            ignoring: !viewer.chrome,
            child: AnimatedOpacity(
              opacity: viewer.chrome ? 1 : 0,
              duration: still,
              child: PageThumb(top: safe.top + barHeight + Gap.s, bottom: safe.bottom + kDockHeight + Gap.xl),
            ),
          ),
        ),
        AnimatedPositioned(
          duration: still,
          curve: Motion.curve,
          top: viewer.chrome ? 0 : -(safe.top + barHeight + 8),
          left: 0,
          right: 0,
          child: ExcludeFocus(excluding: !viewer.chrome, child: const _TopBar()),
        ),
        AnimatedPositioned(
          duration: still,
          curve: Motion.curve,
          bottom: viewer.chrome ? max(safe.bottom, MediaQuery.viewInsetsOf(context).bottom) + Gap.m : -140,
          left: Gap.s,
          right: Gap.s,
          child: ExcludeFocus(
            excluding: !viewer.chrome,
            child: const Center(child: _ViewerDock()),
          ),
        ),
      ],
    );

    return _Shortcuts(
      child: Scaffold(
        backgroundColor: context.palette.desk,
        resizeToAvoidBottomInset: false,
        body: Row(
          children: [
            if (showPanel) ...[
              SizedBox(
                width: 320,
                child: Material(
                  color: context.colors.surface,
                  child: const SafeArea(child: ContentsPanel()),
                ),
              ),
              VerticalDivider(width: 1, color: context.palette.hairline),
            ],
            Expanded(child: page),
          ],
        ),
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar();

  @override
  Widget build(BuildContext context) {
    final viewer = context.viewer, session = viewer.session;
    return Material(
      color: context.colors.surface,
      shape: Border(bottom: BorderSide(color: context.palette.hairline)),
      child: SafeArea(
        bottom: false,
        child: SizedBox(
          height: ViewerScreen.barHeight,
          child: viewer.searching
              ? const ViewerSearchBar()
              : Row(
                  children: [
                    const SizedBox(width: Gap.xs),
                    IconButton(
                      tooltip: 'Back',
                      onPressed: () => Navigator.maybePop(context),
                      icon: const Icon(Icons.arrow_back_rounded),
                    ),
                    const SizedBox(width: Gap.xs),
                    Expanded(
                      child: Text(
                        session.source.title,
                        style: context.text.titleMedium,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (session.canUndo || session.canRedo) ...[
                      IconButton(
                        tooltip: session.canUndo ? 'Undo: ${session.undoLabel!.toLowerCase()}' : 'Undo',
                        onPressed: session.canUndo ? () => attempt(context, viewer.undo) : null,
                        icon: const Icon(Icons.undo_rounded),
                      ),
                      IconButton(
                        tooltip: session.canRedo ? 'Redo: ${session.redoLabel!.toLowerCase()}' : 'Redo',
                        onPressed: session.canRedo ? () => attempt(context, session.redo) : null,
                        icon: const Icon(Icons.redo_rounded),
                      ),
                    ],
                    if (session.isDirty)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: Gap.xs),
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(0, 40),
                            padding: const EdgeInsets.symmetric(horizontal: Gap.l),
                          ),
                          onPressed: () => viewer.save(context),
                          child: const Text('Save'),
                        ),
                      )
                    else
                      IconButton(
                        tooltip: 'Search in document',
                        onPressed: viewer.startSearch,
                        icon: const Icon(Icons.search_rounded),
                      ),
                    IconButton(
                      tooltip: 'More',
                      onPressed: () => showViewerMenu(context),
                      icon: const Icon(Icons.more_vert_rounded),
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
    final viewer = context.viewer;
    if (viewer.selection.isNotEmpty) {
      Future<void> mark(MarkTool tool) async {
        await viewer.markup.markSelection(tool, viewer.selection);
        await viewer.clearSelection();
      }

      return Dock(
        id: 'selection',
        children: [
          DockButton(icon: Icons.copy_rounded, label: 'Copy', onPressed: () => viewer.copySelection(context)),
          for (final tool in const [MarkTool.highlight, MarkTool.underline, MarkTool.strikeout])
            DockButton(
              icon: tool.icon,
              label: tool.label,
              tint: Color(0xFF000000 | viewer.markup.styleOf(tool).color),
              onPressed: () => mark(tool),
            ),
          DockButton(
            icon: Icons.visibility_off_outlined,
            label: 'Redact',
            onPressed: () {
              viewer.redact.addSelection(viewer.selection);
              viewer.enter(ViewerMode.redact);
            },
          ),
          DockButton(
            icon: Icons.select_all_rounded,
            label: 'All',
            onPressed: () => viewer.pdf.textSelectionDelegate.selectAllText(),
          ),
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
          label: 'Contents',
          selected: context.isWide && viewer.panel,
          onPressed: () => context.isWide ? viewer.togglePanel() : showContentsSheet(context),
        ),
        DockButton(icon: Icons.draw_outlined, label: 'Mark up', onPressed: () => viewer.enter(ViewerMode.markup)),
        DockButton(icon: Icons.edit_document, label: 'Fill & sign', onPressed: () => viewer.enter(ViewerMode.fill)),
        // Phones have this in the menu, to keep the dock calm.
        if (context.isWide) ...[
          DockButton(icon: Icons.edit_note_rounded, label: 'Edit', onPressed: () => viewer.enter(ViewerMode.edit)),
          DockButton(
            icon: Icons.visibility_off_outlined,
            label: 'Redact',
            onPressed: () => viewer.enter(ViewerMode.redact),
          ),
        ],
        DockButton(
          icon: Icons.menu_book_rounded,
          label: 'Reader',
          onPressed: () => Navigator.push(context, ReaderPage.route(viewer)),
        ),
        DockButton(icon: Icons.contrast_rounded, label: 'View', onPressed: () => showViewOptions(context)),
      ],
    );
  }
}

/// Keyboard shortcuts for desktop, and for tablets with a keyboard. `showShortcuts` in settings lists them.
class _Shortcuts extends StatelessWidget {
  const _Shortcuts({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final viewer = context.viewer, session = viewer.session, searcher = viewer.searcher;
    SingleActivator key(LogicalKeyboardKey key, {bool shift = false}) => SingleActivator(key, shift: shift);
    SingleActivator ctrl(LogicalKeyboardKey key, {bool shift = false}) =>
        SingleActivator(key, control: true, shift: shift);
    return CallbackShortcuts(
      bindings: {
        ctrl(LogicalKeyboardKey.keyF): viewer.startSearch,
        if (searcher.matches.isNotEmpty) ...{
          key(LogicalKeyboardKey.f3): searcher.goToNextMatch,
          key(LogicalKeyboardKey.f3, shift: true): searcher.goToPrevMatch,
        },
        ctrl(LogicalKeyboardKey.keyG): () => askPage(context, viewer),
        ctrl(LogicalKeyboardKey.keyS): () {
          if (session.isDirty) viewer.save(context);
        },
        ctrl(LogicalKeyboardKey.keyS, shift: true): () => viewer.saveCopy(context),
        ctrl(LogicalKeyboardKey.keyW): () => Navigator.maybePop(context),
        ctrl(LogicalKeyboardKey.keyB): viewer.toggleBookmark,
        if (context.services.files.canPrint) ctrl(LogicalKeyboardKey.keyP): () => viewer.print(context),
        for (final plus in const [LogicalKeyboardKey.equal, LogicalKeyboardKey.add, LogicalKeyboardKey.numpadAdd])
          ctrl(plus): () => viewer.zoom(1),
        for (final minus in const [LogicalKeyboardKey.minus, LogicalKeyboardKey.numpadSubtract])
          ctrl(minus): () => viewer.zoom(-1),
        for (final zero in const [LogicalKeyboardKey.digit0, LogicalKeyboardKey.numpad0])
          ctrl(zero): () => viewer.goTo(viewer.page, fit: true),
        key(LogicalKeyboardKey.escape): viewer.stepBack,
        // While typing, these belong to the text field.
        if (!viewer.isTyping) ...{
          ctrl(LogicalKeyboardKey.keyZ): () => attempt(context, viewer.undo),
          ctrl(LogicalKeyboardKey.keyZ, shift: true): () => attempt(context, session.redo),
          ctrl(LogicalKeyboardKey.keyY): () => attempt(context, session.redo),
          if (viewer.mode == ViewerMode.read) ...{
            ctrl(LogicalKeyboardKey.keyA): () => viewer.pdf.textSelectionDelegate.selectAllText(),
            if (viewer.selection.isNotEmpty) ctrl(LogicalKeyboardKey.keyC): () => viewer.copySelection(context),
          },
          if (viewer.markup.selected case final picked?) ...{
            key(LogicalKeyboardKey.delete): () => viewer.markup.delete([picked]),
            key(LogicalKeyboardKey.backspace): () => viewer.markup.delete([picked]),
            ctrl(LogicalKeyboardKey.keyD): () => viewer.markup.duplicate(picked),
          },
          if (viewer.edit.picked != null) ...{
            key(LogicalKeyboardKey.delete): viewer.edit.delete,
            key(LogicalKeyboardKey.backspace): viewer.edit.delete,
          },
        },
      },
      child: child,
    );
  }
}

/// Keys that move the pages. Only while the pages have the focus, because buttons and lists use the same keys.
class _PageKeys extends StatelessWidget {
  const _PageKeys({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final viewer = context.viewer;
    SingleActivator key(LogicalKeyboardKey key, {bool shift = false}) => SingleActivator(key, shift: shift);
    return CallbackShortcuts(
      bindings: {
        if (!viewer.isTyping) ...{
          key(LogicalKeyboardKey.arrowDown): () => viewer.scroll(down: 1),
          key(LogicalKeyboardKey.arrowUp): () => viewer.scroll(down: -1),
          key(LogicalKeyboardKey.arrowRight): () => viewer.scroll(right: 1),
          key(LogicalKeyboardKey.arrowLeft): () => viewer.scroll(right: -1),
          key(LogicalKeyboardKey.pageDown): () => viewer.turn(1),
          key(LogicalKeyboardKey.pageUp): () => viewer.turn(-1),
          key(LogicalKeyboardKey.space): () => viewer.turn(1),
          key(LogicalKeyboardKey.space, shift: true): () => viewer.turn(-1),
          key(LogicalKeyboardKey.home): () => viewer.goTo(1),
          key(LogicalKeyboardKey.end): () => viewer.goTo(viewer.session.pageCount),
        },
      },
      child: Focus(autofocus: true, child: child),
    );
  }
}
