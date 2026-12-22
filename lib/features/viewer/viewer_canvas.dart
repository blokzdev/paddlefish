import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart' hide PdfPoint, PdfRect;
import 'package:url_launcher/url_launcher.dart';

import '../../core/settings.dart';
import '../../ui/feedback.dart';
import '../../ui/tokens.dart';
import '../edit/edit_layer.dart';
import '../fill/form_layer.dart';
import '../markup/markup_layer.dart';
import '../redact/redact_layer.dart';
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
  final _pages = GlobalKey(), _everything = GlobalKey();

  ui.Image? _takeLook({bool overlays = false}) {
    final box = (overlays ? _everything : _pages).currentContext?.findRenderObject() as RenderRepaintBoundary?;
    // In debug builds Flutter refuses to copy what is about to be painted again.
    if (!mounted || box == null || !box.hasSize || kDebugMode && box.debugNeedsPaint) return null;
    return box.toImageSync(pixelRatio: MediaQuery.devicePixelRatioOf(context));
  }

  /// The viewer reports every annotation as a link. Only these really go somewhere.
  static bool _isLink(PdfLink link) => link.url != null || link.dest != null;

  /// Picks the mark or form field at [at], or lets go of the one in hand. False if the tap was on neither.
  bool _pick(ViewerModel viewer, Offset at) {
    if (viewer.mode == ViewerMode.edit) {
      viewer.edit.tapAt(at);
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
    viewer.form.leave();
    return true;
  }

  static const _margin = 8.0;
  static const _nightDesk = Color(0xFF07090A);
  static const _sepia = ColorFilter.mode(Color(0xFFF3E6CC), BlendMode.multiply);

  @override
  Widget build(BuildContext context) {
    final viewer = context.viewer, session = viewer.session, settings = viewer.settings;
    final river = context.palette.river;
    viewer.takeLook = _takeLook;
    return LayoutBuilder(
      builder: (context, box) => ListenableBuilder(
        listenable: settings,
        builder: (context, _) {
          // The viewer measures margins on the page, not the screen, so they shrink as the page does.
          final widest = session.document.pages.fold(1.0, (w, p) => max(w, p.width)) + 2 * _margin;
          final fit = min(box.maxWidth / widest, ViewerModel.widestFit);
          final paged = settings.layout != PageLayout.scroll;
          final night = settings.tone == PageTone.night;
          viewer.topInset = padding.top;
          final view = PdfViewer(
            PdfDocumentRefDirect(
              session.document,
              autoDispose: false,
              key: PdfDocumentRefKey(session.document.sourceName, [session.generation, identityHashCode(session)]),
            ),
            controller: viewer.pdf,
            initialPageNumber: viewer.page,
            params: PdfViewerParams(
              backgroundColor: night ? _nightDesk : context.palette.desk,
              layoutStrategy: switch (settings.layout) {
                PageLayout.scroll => const SequentialPagesLayout(spacing: 10, margin: _margin),
                PageLayout.single => const SequentialPagesLayout(
                  scrollDirection: Axis.horizontal,
                  fitMode: PdfFitMode.fit,
                  margin: 8,
                ),
                PageLayout.spread => const FacingPagesLayout(fitMode: PdfFitMode.fit, margin: 6),
              },
              sizeDelegateProvider: const PdfViewerSizeDelegateProviderSmart(
                smartMaxScale: ViewerModel.widestFit,
                maxPagesVisible: 4,
              ),
              paging: paged ? const PdfPaging() : null,
              boundaryMargin: paged ? EdgeInsets.zero : padding / fit,
              darkMode: night ? const PdfDarkModeSettings() : null,
              pageImageColorFilter: settings.tone == PageTone.sepia ? _sepia : null,
              pageDropShadow: BoxShadow(
                color: Colors.black.withValues(alpha: context.isDark ? 0.5 : 0.14),
                blurRadius: 10,
                offset: const Offset(0, 2),
              ),
              matchTextColor: const Color(0x66F2C230),
              activeMatchTextColor: const Color(0x99FF8A50),
              pagePaintCallbacks: [viewer.searcher.pageTextMatchPaintCallback],
              // Keys are handled in one place, for the whole screen: see `_Shortcuts`.
              onKey: (_, _, _) => false,
              onViewerReady: (_, _) => viewer.ready(),
              onPageChanged: viewer.pageChanged,
              onGeneralTap: (context, controller, details) {
                if (details.type != PdfViewerGeneralTapType.tap) return false;
                if (viewer.selection.isNotEmpty) return false;
                if (_pick(viewer, details.localPosition)) return true;
                viewer.toggleChrome();
                return true;
              },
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
                  for (final r in links.where(_isLink).expand((l) => l.rects)) {
                    canvas.drawRect(r.toRectInDocument(page: page, pageRect: pageRect), paint);
                  }
                },
                onLinkTap: (link) => _isLink(link) && viewer.mode != ViewerMode.edit
                    ? _followLink(context, viewer, link)
                    : _pick(viewer, _lastTouch),
              ),
              errorBannerBuilder: (context, error, _, _) =>
                  Notice(icon: Icons.report_gmailerrorred_rounded, title: "This page won't show", body: explain(error)),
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
                          onPointerDown: (e) => _lastTouch = e.localPosition,
                          child: RepaintBoundary(key: _pages, child: view),
                        ),
                        if (viewer.mode != ViewerMode.edit) FormLayer(viewer: viewer),
                        RedactLayer(viewer: viewer),
                        MarkupLayer(viewer: viewer),
                        EditLayer(viewer: viewer),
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

  Future<void> _followLink(BuildContext context, ViewerModel viewer, PdfLink link) async {
    final url = link.url;
    if (url == null) {
      await viewer.pdf.goToDest(link.dest);
      return;
    }
    // Only kinds of link a document has a good reason to hold. Never file: or intent:.
    if (!const {'http', 'https', 'mailto', 'tel'}.contains(url.scheme)) {
      say(context, "Paddlefish doesn't open this kind of link.");
      return;
    }
    final go = await confirm(
      context,
      title: url.scheme.startsWith('http') ? 'Open ${url.host}?' : 'Open this link?',
      body: url.toString(),
      action: 'Open',
      danger: false,
    );
    if (!go) return;
    if (!await launchUrl(url, mode: LaunchMode.externalApplication) && context.mounted) {
      say(context, 'No app on this device can open that link.');
    }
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
