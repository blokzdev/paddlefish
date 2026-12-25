import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/rendering.dart' show BoxHitTestResult, RenderRepaintBoundary;
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart' hide PdfPoint, PdfRect;

import '../../core/settings.dart';
import '../../engine/engine.dart' show MarkupType;
import '../../l10n/l10n.dart';
import '../../ui/feedback.dart';
import '../../ui/keys.dart';
import '../../ui/tokens.dart';
import '../document/session.dart';
import '../edit/edit_layer.dart';
import '../edit/edit_menu.dart';
import '../fill/form_layer.dart';
import '../markup/markup_layer.dart';
import '../redact/redact_layer.dart';
import 'column_layout.dart';
import 'links.dart';
import 'night.dart';
import 'night_document.dart';
import 'page_menu.dart';
import 'page_moves.dart';
import 'spoken_layer.dart';
import 'spread_layout.dart';
import 'viewer_model.dart';

/// The pages themselves.
class ViewerCanvas extends StatefulWidget {
  const ViewerCanvas({super.key, required this.padding});

  /// Room taken by the bars, so the first and last lines can always be scrolled clear of them.
  final EdgeInsets padding;

  @override
  State<ViewerCanvas> createState() => _ViewerCanvasState();
}

class _ViewerCanvasState extends State<ViewerCanvas> {
  EdgeInsets get padding => widget.padding;
  Offset _lastTouch = Offset.zero;
  bool _byMouse = false, _adds = false;
  final _pages = GlobalKey(), _everything = GlobalKey();

  /// Runs while the document has only just opened. A tap then was meant for what was there before.
  final _isNew = Timer(const Duration(milliseconds: 600), () {});

  /// The document as the viewer gets it. The same for as long as the document is.
  NightDocument? _shown;
  PdfDocument? _behind;
  NightDocument _toShow(DocumentSession session) {
    if (!identical(_behind, session.document)) {
      _behind = session.document;
      _shown = NightDocument(
        session.document,
        photosOn: (page) => [
          for (final m in session.marksOn(page))
            if (m.type == MarkupType.image) m.rect,
        ],
      );
    }
    return _shown!;
  }

  @override
  void dispose() {
    _isNew.cancel();
    super.dispose();
  }

  ui.Image? _takeLook({bool overlays = false}) {
    final box = (overlays ? _everything : _pages).currentContext?.findRenderObject() as RenderRepaintBoundary?;
    // In debug builds Flutter refuses to copy what is about to be painted again.
    if (!mounted || box == null || !box.hasSize || kDebugMode && box.debugNeedsPaint) return null;
    return box.toImageSync(pixelRatio: MediaQuery.devicePixelRatioOf(context));
  }

  void _passOn(PointerEvent event) {
    final pages = _pages.currentContext?.findRenderObject() as RenderBox?;
    if (pages == null) return;
    final hit = BoxHitTestResult();
    pages.hitTest(hit, position: pages.globalToLocal(event.position));
    for (final entry in hit.path) {
      entry.target.handleEvent(event.transformed(entry.transform), entry);
    }
  }

  /// Picks the mark or form field at [at], or lets go of the one in hand. False if the tap was on neither.
  bool _pick(ViewerModel viewer, Offset at) {
    if (viewer.mode == ViewerMode.edit) {
      unawaited(viewer.edit.tapAt(at, opens: _byMouse, adds: _adds));
      return true;
    }
    final mark = viewer.markup.markAt(at);
    if (mark != null || viewer.markup.selected != null) {
      viewer.markup.select(mark);
      return true;
    }
    if (viewer.form.fieldAt(at) case final field?) {
      unawaited(useField(context, viewer, field));
      return true;
    }
    if (viewer.form.current == null) return false;
    viewer.leaveField();
    return true;
  }

  bool _tap(BuildContext context, ViewerModel viewer, PdfViewerGeneralTapHandlerDetails tap) {
    switch (tap.type) {
      case PdfViewerGeneralTapType.tap:
        if (viewer.selection.isNotEmpty) return false;
        if (_pick(viewer, tap.localPosition)) return true;
        // With a mouse there are better ways to make room, and clicking on a page should not do anything drastic.
        if ((!_byMouse || viewer.tucked) && !_isNew.isActive) viewer.toggleBars();
        return true;
      case PdfViewerGeneralTapType.doubleTap when viewer.mode == ViewerMode.edit:
        unawaited(viewer.edit.tapAt(tap.localPosition, opens: true));
        return true;
      case PdfViewerGeneralTapType.longPress when viewer.mode == ViewerMode.edit:
        HapticFeedback.selectionClick();
        unawaited(viewer.edit.tapAt(tap.localPosition, adds: true));
        return true;
      case PdfViewerGeneralTapType.longPress || PdfViewerGeneralTapType.doubleTap
          when (_byMouse || tap.type == PdfViewerGeneralTapType.longPress) &&
              tap.tapOn == PdfViewerPart.background &&
              viewer.isAtRest:
        // What someone put on the page comes before the words of a scan behind it.
        if (viewer.markup.markAt(tap.localPosition) case final mark?) {
          HapticFeedback.selectionClick();
          _byMouse && mark.type == MarkupType.text
              ? viewer.markup.startText(mark, existing: true)
              : viewer.markup.select(mark);
        } else {
          unawaited(viewer.selectOnScan(context, tap.localPosition));
        }
        return true;
      case PdfViewerGeneralTapType.doubleTap:
        unawaited(
          _byMouse
              ? viewer.pdf.textSelectionDelegate.selectWord(tap.documentPosition)
              : viewer.moves.zoomAt(tap.documentPosition),
        );
        return true;
      case PdfViewerGeneralTapType.secondaryTap:
        final box = context.findRenderObject()! as RenderBox, at = box.localToGlobal(tap.localPosition);
        unawaited(viewer.mode == ViewerMode.edit ? showEditMenu(viewer, at) : showPageMenu(viewer, at));
        return true;
      default:
        return false;
    }
  }

  /// How far one can zoom in: eight times, and always to twice what fills the view, which takes more for a stamp or a
  /// label. Goes in steps, as every change of it lays the pages out afresh.
  static double _closest(double fill) {
    var most = 8.0;
    while (most < 2 * fill) {
      most *= 2;
    }
    return most;
  }

  static const _margin = 8.0;
  static const _nightDesk = Color(0xFF07090A);

  /// Books are swiped sideways on a touch screen. With a wheel, up and down is what works.
  static bool get _sideways => defaultTargetPlatform == TargetPlatform.android;
  static const _sepia = ColorFilter.mode(Color(0xFFF3E6CC), BlendMode.multiply);

  @override
  Widget build(BuildContext context) {
    final viewer = context.viewer, session = viewer.session, settings = viewer.settings;
    final river = context.palette.river;
    viewer
      ..takeLook = _takeLook
      ..passOn = _passOn;
    return LayoutBuilder(
      builder: (context, box) => ListenableBuilder(
        listenable: settings,
        builder: (context, _) {
          // The viewer measures margins on the page, not the screen, so they shrink as the page does.
          final widest = ColumnLayout.widthOf(session.document.pages) + 2 * _margin;
          final fit = min(box.maxWidth / widest, PageMoves.widestFit);
          final tallest = session.document.pages.fold(1.0, (most, page) => max(most, page.height));
          final layout = settings.layoutIn(box.maxWidth), paged = layout != PageLayout.scroll;
          final night = settings.tone == PageTone.night, scan = night && (viewer.isPaperPictured ?? false);
          // Better to wait a moment than to open with a flash of white.
          if (night && viewer.isPaperPictured == null && !viewer.pdf.isReady) {
            return const ColoredBox(color: _nightDesk);
          }
          final keyboard = MediaQuery.viewInsetsOf(context).bottom;
          viewer.moves
            ..resize(box.biggest)
            ..paged = paged
            ..bars = paged ? EdgeInsets.zero : padding
            ..covered = paged
                ? EdgeInsets.only(bottom: max(0, keyboard - MediaQuery.paddingOf(context).bottom))
                : padding.copyWith(bottom: max(padding.bottom, keyboard));
          final view = PdfViewer(
            PdfDocumentRefDirect(
              _toShow(session),
              autoDispose: false,
              key: PdfDocumentRefKey(session.document.sourceName, [session.generation, identityHashCode(session)]),
            ),
            controller: viewer.pdf,
            initialPageNumber: viewer.page,
            params: PdfViewerParams(
              backgroundColor: night ? _nightDesk : context.palette.desk,
              layoutStrategy: switch (layout) {
                PageLayout.scroll => const ColumnLayout(margin: _margin),
                PageLayout.single => SequentialPagesLayout(
                  scrollDirection: _sideways ? Axis.horizontal : Axis.vertical,
                  fitMode: PdfFitMode.fit,
                  margin: 8,
                ),
                PageLayout.spread => SpreadLayout(isSideways: _sideways, margin: 6),
              },
              sizeDelegateProvider: PdfViewerSizeDelegateProviderSmart(
                smartMaxScale: PageMoves.widestFit,
                maxScale: _closest(max(box.maxWidth / widest, box.maxHeight / tallest)),
                maxPagesVisible: paged ? 1 : 4,
              ),
              calculateCurrentPageNumber: (seen, pages, _) => viewer.moves.pageIn(seen, pages),
              // As far as the wheel says, like everything else on the screen.
              scrollByMouseWheel: 1,
              scrollHorizontallyByMouseWheel: paged && _sideways,
              paging: paged ? const PdfPaging() : null,
              boundaryMargin: paged ? EdgeInsets.zero : padding / fit,
              normalizeMatrix: paged ? null : viewer.moves.keepInSight,
              darkMode: night && !scan ? nightText : null,
              pageImageColorFilter: switch (settings.tone) {
                PageTone.sepia => _sepia,
                PageTone.night when scan => nightScan,
                _ => null,
              },
              pageDropShadow: BoxShadow(
                color: Colors.black.withValues(alpha: context.isDark ? 0.5 : 0.14),
                blurRadius: 10,
                offset: const Offset(0, 2),
              ),
              pagePaintCallbacks: [
                (canvas, sheet, page) => viewer.search.paint(canvas, sheet, page, accent: context.palette.roe),
              ],
              // Keys are handled in one place, for the whole screen: see `_Shortcuts`. Tab would stop here a second time.
              keyHandlerParams: const PdfViewerKeyHandlerParams(enabled: false),
              onViewerReady: (_, _) => viewer.ready(),
              onPageChanged: viewer.moves.pageChanged,
              onGeneralTap: (context, _, tap) => _tap(context, viewer, tap),
              textSelectionParams: PdfTextSelectionParams(
                enabled: viewer.mode != ViewerMode.edit,
                onTextSelectionChange: viewer.selectionChanged,
                buildSelectionHandle: _selectionHandle,
              ),
              // Selected text gets its actions in the dock, where thumbs already are.
              buildContextMenu: (_, _) => null,
              linkHandlerParams: PdfLinkHandlerParams(
                customPainter: (canvas, pageRect, page, links) {
                  final paint = Paint()..color = river.withValues(alpha: 0.10);
                  for (final r in links.where(leads).expand((l) => l.rects)) {
                    // On a cropped page some lie past its edge.
                    final seen = r.toRectInDocument(page: page, pageRect: pageRect).intersect(pageRect);
                    if (!seen.isEmpty) canvas.drawRect(seen, paint);
                  }
                },
                onLinkTap: (link) => leads(link) && viewer.mode != ViewerMode.edit
                    ? followLink(context, viewer, link)
                    : _pick(viewer, _lastTouch),
              ),
              errorBannerBuilder: (context, error, _, _) => Notice(
                icon: Icons.report_gmailerrorred_rounded,
                title: l10n.thisPageCannotDisplayed,
                body: explain(error),
              ),
            ),
          );
          // A page shown whole must fit below the bar; pages that scroll can pass beneath it.
          return ColoredBox(
            color: night ? _nightDesk : context.palette.desk,
            child: Padding(
              padding: paged
                  ? EdgeInsets.only(top: padding.top, bottom: MediaQuery.paddingOf(context).bottom)
                  : EdgeInsets.zero,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  RepaintBoundary(
                    key: _everything,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Listener(
                          onPointerDown: (e) {
                            _lastTouch = e.localPosition;
                            _byMouse = e.kind == PointerDeviceKind.mouse;
                            // By the time a tap is known not to be a double tap, the key may be up again.
                            _adds = addsToPicks;
                          },
                          // What it says of its pages is only lines, and links without a name. See [SpokenLayer].
                          child: ExcludeSemantics(
                            child: RepaintBoundary(key: _pages, child: view),
                          ),
                        ),
                        // What is written on a page has the page's size, whatever size the phone writes in.
                        MediaQuery.withNoTextScaling(
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              if (viewer.mode != ViewerMode.edit) ...[
                                SpokenLayer(viewer: viewer, onLink: (link) => followLink(context, viewer, link)),
                                FormLayer(viewer: viewer),
                              ],
                              RedactLayer(viewer: viewer),
                              MarkupLayer(viewer: viewer),
                              EditLayer(viewer: viewer),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  _Veil(viewer.veil),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  /// A drop whose point touches the text. The empty space around it makes it easy to grab.
  static Widget _selectionHandle(
    BuildContext context,
    PdfTextSelectionAnchor anchor,
    PdfViewerTextSelectionAnchorHandleState state,
  ) {
    final start = anchor.type == PdfTextSelectionAnchorType.a, ltr = anchor.direction != PdfTextDirection.rtl;
    const round = Radius.circular(11);
    final point = switch ((start, ltr)) {
      (true, true) => Alignment.bottomRight,
      (true, false) => Alignment.bottomLeft,
      (false, true) => Alignment.topLeft,
      (false, false) => Alignment.topRight,
    };
    return SizedBox.square(
      dimension: 44,
      child: Align(
        alignment: point,
        child: Container(
          width: 22,
          height: 22,
          decoration: BoxDecoration(
            color: context.palette.roe,
            borderRadius: BorderRadius.only(
              topLeft: point == Alignment.topLeft ? Radius.zero : round,
              topRight: point == Alignment.topRight ? Radius.zero : round,
              bottomLeft: point == Alignment.bottomLeft ? Radius.zero : round,
              bottomRight: point == Alignment.bottomRight ? Radius.zero : round,
            ),
          ),
        ),
      ),
    );
  }
}

/// Keeps showing how the pages looked while another version of the document is being drawn, then fades away.
class _Veil extends StatelessWidget {
  const _Veil(this.look);
  final ValueListenable<ui.Image?> look;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ExcludeSemantics(
      child: ValueListenableBuilder(
        valueListenable: look,
        builder: (context, image, _) => AnimatedSwitcher(
          duration: Duration.zero,
          reverseDuration: Motion.quick,
          child: image == null
              ? const SizedBox.shrink()
              : SizedBox.expand(
                  key: ObjectKey(image),
                  child: RawImage(image: image, fit: BoxFit.fill),
                ),
        ),
      ),
    ),
  );
}
