import 'dart:async';
import 'dart:typed_data';
import 'dart:ui';

import 'package:pdfrx/pdfrx.dart' hide PdfRect;

import '../../engine/engine.dart';
import 'night.dart';

/// Stands in front of a document so that at night its marks and filled in fields turn light along with its text.
///
/// PDFium recolors what belongs to the page itself. What lies on top of it keeps its color, so a black signature would
/// be black on black, and a highlight nothing but colored letters.
class NightDocument extends PdfDocument {
  NightDocument(this._document, {required this.photosOn}) : super(sourceName: _document.sourceName);
  final PdfDocument _document;

  /// The pictures someone put on a page, which stay as they are, like those that belong to it.
  final List<PdfRect> Function(int page) photosOn;

  final _covered = Expando<_NightPage>();
  List<PdfPage> _known = const [], _pages = const [];

  @override
  List<PdfPage> get pages {
    final now = _document.pages;
    if (!identical(now, _known)) {
      _known = now;
      _pages = List.unmodifiable([for (final page in now) _covered[page] ??= _NightPage(page, photosOn)]);
    }
    return _pages;
  }

  @override
  set pages(List<PdfPage> value) => _document.pages = value;

  @override
  PdfPermissions? get permissions => _document.permissions;
  @override
  bool get isEncrypted => _document.isEncrypted;
  @override
  Stream<PdfDocumentEvent> get events => _document.events;
  @override
  Future<void> dispose() => _document.dispose();
  @override
  Future<List<PdfOutlineNode>> loadOutline() => _document.loadOutline();
  @override
  bool isIdenticalDocumentHandle(Object? other) =>
      _document.isIdenticalDocumentHandle(other is NightDocument ? other._document : other);
  @override
  Future<bool> assemble() => _document.assemble();
  @override
  Future<Uint8List> encodePdf({bool incremental = false, bool removeSecurity = false}) =>
      _document.encodePdf(incremental: incremental, removeSecurity: removeSecurity);
  @override
  Future<T> useNativeDocumentHandle<T>(FutureOr<T> Function(int nativeDocumentHandle) task) =>
      _document.useNativeDocumentHandle(task);
  @override
  Future<void> reloadPages({List<int>? pageNumbersToReload}) =>
      _document.reloadPages(pageNumbersToReload: pageNumbersToReload);
  @override
  Future<void> loadPagesProgressively<T>({
    PdfPageLoadingCallback<T>? onPageLoadProgress,
    T? data,
    Duration loadUnitDuration = const Duration(milliseconds: 250),
    int? startPageNumber,
  }) => _document.loadPagesProgressively(
    onPageLoadProgress: onPageLoadProgress,
    data: data,
    loadUnitDuration: loadUnitDuration,
    startPageNumber: startPageNumber,
  );
}

/// The same page, only drawn differently at night.
class _NightPage extends PdfPage
    implements PdfPageSearchTextSource, PdfPageCancelableTextSource, PdfPageStructTreeSource {
  _NightPage(this._page, this._photosOn);
  final PdfPage _page;
  final List<PdfRect> Function(int page) _photosOn;

  @override
  PdfDocument get document => _page.document;
  @override
  int get pageNumber => _page.pageNumber;
  @override
  double get width => _page.width;
  @override
  double get height => _page.height;
  @override
  PdfPageRotation get rotation => _page.rotation;
  @override
  bool get isLoaded => _page.isLoaded;
  @override
  PdfPageRenderCancellationToken createCancellationToken() => _page.createCancellationToken();
  @override
  Future<PdfPageRawText?> loadText() => _page.loadText();
  @override
  Future<PdfPageRawText?> loadTextWithCancellation(PdfPageRenderCancellationToken cancellationToken) =>
      _page.loadTextCancellable(cancellationToken);
  @override
  Future<String?> loadSearchTextUncached() => _page.loadSearchText();
  @override
  Future<PdfPageStructTree?> loadStructTree({PdfStructDetail detail = PdfStructDetail.textAndRects}) =>
      _page.loadStructTree(detail: detail);
  @override
  Future<List<PdfLink>> loadLinks({bool compact = false, bool enableAutoLinkDetection = true}) =>
      _page.loadLinks(compact: compact, enableAutoLinkDetection: enableAutoLinkDetection);
  @override
  Future<List<PdfPageImageObject>> loadImages() => _page.loadImages();

  /// Whether the whole page was looked at and nothing lies on it. A page that changes gets a new stand-in.
  bool _isBare = false;

  @override
  Future<PdfImage?> render({
    int x = 0,
    int y = 0,
    int? width,
    int? height,
    double? fullWidth,
    double? fullHeight,
    int? backgroundColor,
    PdfPageRotation? rotationOverride,
    PdfAnnotationRenderingMode annotationRenderingMode = PdfAnnotationRenderingMode.annotationAndForms,
    int flags = PdfPageRenderFlags.none,
    PdfPageRenderCancellationToken? cancellationToken,
    PdfPageRenderPriority? priority,
  }) async {
    Future<PdfImage?> draw({required bool dark, required bool marked}) => _page.render(
      x: x,
      y: y,
      width: width,
      height: height,
      fullWidth: fullWidth,
      fullHeight: fullHeight,
      backgroundColor: dark ? backgroundColor : null,
      rotationOverride: rotationOverride,
      annotationRenderingMode: marked ? annotationRenderingMode : PdfAnnotationRenderingMode.none,
      flags: dark ? flags : flags & ~PdfPageRenderFlags.darkMode,
      cancellationToken: cancellationToken,
      priority: priority,
    );

    final isNight = flags & PdfPageRenderFlags.darkMode != 0;
    if (!isNight || _isBare || annotationRenderingMode == PdfAnnotationRenderingMode.none) {
      return draw(dark: isNight, marked: true);
    }
    final [night, plain, marked] = await Future.wait([
      draw(dark: true, marked: false),
      draw(dark: false, marked: false),
      draw(dark: false, marked: true),
    ]);
    try {
      if (plain == null || marked == null) {
        night?.dispose();
        return null;
      }
      if (night == null) return null;
      final across = fullWidth ?? this.width, down = fullHeight ?? this.height;
      final photos = [
        for (final r in _photosOn(pageNumber))
          r.toRect(page: this, scaledPageSize: Size(across, down)).shift(Offset(-x.toDouble(), -y.toDouble())),
      ];
      final hasMarks = await _layOver(night, plain, marked, photos);
      if (!hasMarks && night.width >= across.toInt() && night.height >= down.toInt()) _isBare = true;
      return night;
    } finally {
      plain?.dispose();
      marked?.dispose();
    }
  }

  /// Puts what [marked] has and [plain] doesn't on [night], turned light. Whatever is in one of the [photos] stays as it
  /// is. False if there was nothing.
  static Future<bool> _layOver(PdfImage night, PdfImage plain, PdfImage marked, List<Rect> photos) async {
    final to = night.pixels, before = _asWords(plain.pixels), after = _asWords(marked.pixels), wide = night.width;
    final pause = Stopwatch()..start();
    var hasMarks = false;
    for (var y = 0; y < night.height; y++) {
      // Large pictures take a while, and the screen has to go on.
      if (pause.elapsedMilliseconds > 6) {
        await Future<void>.delayed(Duration.zero);
        pause.reset();
      }
      final beside = [
        for (final p in photos)
          if (y >= p.top - 1 && y <= p.bottom + 1) p,
      ];
      for (var x = 0, i = y * wide; x < wide; x++, i++) {
        if (before[i] == after[i]) continue;
        hasMarks = true;
        final at = i * 4, from = marked.pixels;
        final b = from[at], g = from[at + 1], r = from[at + 2];
        if (beside.any((p) => x >= p.left - 1 && x <= p.right + 1)) {
          to[at] = b;
          to[at + 1] = g;
          to[at + 2] = r;
        } else {
          final c = nightOf(r, g, b);
          to[at] = c & 0xFF;
          to[at + 1] = c >> 8 & 0xFF;
          to[at + 2] = c >> 16;
        }
      }
    }
    return hasMarks;
  }

  static Uint32List _asWords(Uint8List pixels) => pixels.buffer.asUint32List(pixels.offsetInBytes, pixels.length ~/ 4);
}
