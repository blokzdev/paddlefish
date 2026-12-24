/// Thin helpers over the raw PDFium bindings.
///
/// Everything here runs on the PDFium worker isolate (see [onEngine]). PDFium is not thread safe, so nothing may call
/// it from anywhere else.
library;

import 'dart:ffi';
import 'dart:io';
import 'dart:math';

import 'package:ffi/ffi.dart';
import 'package:pdfium_dart/pdfium_dart.dart';
import 'package:pdfrx_engine/pdfrx_engine.dart' show PdfDocument, PdfRect, Pdfrx, PdfrxEntryFunctions;

export 'package:ffi/ffi.dart' show Arena, using, calloc, malloc, Utf8, StringUtf8Pointer, Utf8Pointer;
export 'package:pdfium_dart/pdfium_dart.dart';

PDFium? _bindings;
PDFium get pdf => _bindings ??= getPdfium(modulePath: Pdfrx.pdfiumModulePath);

/// Something the user can act on. [message] is shown as is.
class EngineException implements Exception {
  const EngineException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Runs [work] on the PDFium worker. [work] must be a static or top-level function.
Future<R> onEngine<M, R>(R Function(M message) work, M message) async {
  final (failure, result) = await PdfrxEntryFunctions.instance.compute(_run<M, R>, (work, message));
  if (failure != null) throw failure;
  return result as R;
}

/// The worker turns errors into a kind of its own. Ours are written for people to read, so they come back as they are.
(EngineException?, R?) _run<M, R>((R Function(M), M) job) {
  try {
    return (null, job.$1(job.$2));
  } on EngineException catch (e) {
    return (e, null);
  }
}

extension NativeHandle on PdfDocument {
  /// Address of the live `FPDF_DOCUMENT`. Valid until the document is disposed.
  Future<int> get address => useNativeDocumentHandle((handle) => handle);
}

FPDF_DOCUMENT docAt(int address) => FPDF_DOCUMENT.fromAddress(address);

extension ArenaStrings on Arena {
  FPDF_WIDESTRING wide(String s) {
    final units = s.codeUnits;
    final p = this<UnsignedShort>(units.length + 1);
    for (var i = 0; i < units.length; i++) {
      p[i] = units[i];
    }
    p[units.length] = 0;
    return p;
  }

  Pointer<Char> bytes(String s) => s.toNativeUtf8(allocator: this).cast();
}

/// Reads a UTF-16 string from a PDFium "call twice" getter that reports sizes in bytes.
String readWide(int Function(Pointer<UnsignedShort> buffer, int bytes) get) => using((a) {
  final size = get(nullptr, 0);
  if (size <= 2) return '';
  final buffer = a<UnsignedShort>(size ~/ 2 + 1);
  get(buffer, size);
  final units = <int>[];
  for (var i = 0; i < size ~/ 2 && buffer[i] != 0; i++) {
    units.add(buffer[i]);
  }
  return String.fromCharCodes(units);
});

/// Opens page [number] (1-based) for the duration of [body].
R withPage<R>(FPDF_DOCUMENT doc, int number, R Function(FPDF_PAGE page) body) {
  final page = pdf.FPDF_LoadPage(doc, number - 1);
  if (page == nullptr) throw EngineException('Page $number could not be read.');
  try {
    return body(page);
  } finally {
    pdf.FPDF_ClosePage(page);
  }
}

R withTextPage<R>(FPDF_PAGE page, R Function(FPDF_TEXTPAGE text) body) {
  final text = pdf.FPDFText_LoadPage(page);
  if (text == nullptr) throw const EngineException('The text on this page could not be read.');
  try {
    return body(text);
  } finally {
    pdf.FPDFText_ClosePage(text);
  }
}

/// The visible box of a page in raw PDF space.
///
/// The rest of the app uses "page space": points, origin at the bottom left of this box, before page rotation. That is
/// what `pdfrx` uses too. The engine converts at its edge with [PageOrigin].
class PageOrigin {
  const PageOrigin(this.x, this.y, this.width, this.height);

  factory PageOrigin.of(FPDF_PAGE page) => using((a) {
    final r = a<FS_RECTF>();
    if (pdf.FPDF_GetPageBoundingBox(page, r) == 0) return const PageOrigin(0, 0, 612, 792);
    return PageOrigin(r.ref.left, r.ref.bottom, r.ref.right - r.ref.left, r.ref.top - r.ref.bottom);
  });

  final double x, y, width, height;

  PdfRect toPage(PdfRect raw) => raw.translate(-x, -y);
  PdfRect toRaw(PdfRect page) => page.translate(x, y);

  /// Where the page starts and ends, going in a direction.
  (double, double) along(double ux, double uy) {
    final ends = [
      for (final x in [x, x + width])
        for (final y in [y, y + height]) x * ux + y * uy,
    ];
    return (ends.reduce(min), ends.reduce(max));
  }
}

/// Opens an independent copy of the document at [path] for the duration of [body].
R withFile<R>(String path, R Function(FPDF_DOCUMENT doc) body, {String? password}) {
  final doc = using((a) => pdf.FPDF_LoadDocument(a.bytes(path), password == null ? nullptr : a.bytes(password)));
  if (doc == nullptr) {
    throw EngineException(
      pdf.FPDF_GetLastError() == FPDF_ERR_PASSWORD
          ? 'That PDF is locked with a password.'
          : "That file isn't a PDF Paddlefish can read.",
    );
  }
  try {
    return body(doc);
  } finally {
    pdf.FPDF_CloseDocument(doc);
  }
}

R withNewDocument<R>(R Function(FPDF_DOCUMENT doc) body) {
  final doc = pdf.FPDF_CreateNewDocument();
  if (doc == nullptr) throw const EngineException('A new document could not be created.');
  try {
    return body(doc);
  } finally {
    pdf.FPDF_CloseDocument(doc);
  }
}

typedef _WriteBlock = Int Function(Pointer<FPDF_FILEWRITE>, Pointer<Void>, UnsignedLong);

/// Writes [doc] to [path], replacing it only once the whole file is written.
///
/// [subsetFonts] trims fonts we added to the letters used. Turn it off after copying pages between documents: PDFium
/// counts their fonts as new and trims away letters that are needed.
///
/// [keepSecurity] false strips the password, which requires that the document was opened with it.
void saveDocument(FPDF_DOCUMENT doc, String path, {bool keepSecurity = true, bool subsetFonts = true}) => using((a) {
  final partial = File('$path.part');
  final sink = partial.openSync(mode: FileMode.write);
  Object? failure;
  var isWhole = false;
  final callback = NativeCallable<_WriteBlock>.isolateLocal((Pointer<FPDF_FILEWRITE> _, Pointer<Void> data, int size) {
    try {
      sink.writeFromSync(data.cast<Uint8>().asTypedList(size));
      return 1;
    } catch (e) {
      failure = e;
      return 0;
    }
  }, exceptionalReturn: 0);
  try {
    final flags =
        (keepSecurity ? FPDF_NO_INCREMENTAL : FPDF_REMOVE_SECURITY) | (subsetFonts ? FPDF_SUBSET_NEW_FONTS : 0);
    final writer = a<FPDF_FILEWRITE>();
    writer.ref.version = 1;
    writer.ref.WriteBlock = callback.nativeFunction.cast();
    final ok = pdf.FPDF_SaveAsCopy(doc, writer, flags) != 0;
    sink.flushSync();
    if (!ok || failure != null) {
      throw EngineException(
        failure is FileSystemException
            ? 'There may not be enough free space to save this file.'
            : 'This document could not be saved.',
      );
    }
    if (sink.lengthSync() == 0) throw const EngineException('This document could not be saved.');
    isWhole = true;
  } finally {
    callback.close();
    sink.closeSync();
    // Above all where there was no space for it.
    if (!isWhole) partial.deleteSync();
  }
  partial.renameSync(path);
});

/// Makes the fields and marks of [page] part of what is printed on it.
void flattenPage(FPDF_PAGE page) => using((a) {
  settleAppearances(page);
  for (var i = 0; i < pdf.FPDFPage_GetAnnotCount(page); i++) {
    final annot = pdf.FPDFPage_GetAnnot(page, i);
    if (annot == nullptr) continue;
    if (pdf.FPDFAnnot_GetSubtype(annot) == FPDF_ANNOT_WIDGET) {
      final key = a.bytes('AS').cast<Char>();
      // A box that doesn't say whether it is ticked shows no tick, but would come out with one.
      if (readWide((b, n) => pdf.FPDFAnnot_GetStringValue(annot, key, b, n)).isEmpty) {
        pdf.FPDFAnnot_SetStringValue(annot, key, a.wide('Off'));
      }
    }
    pdf.FPDFPage_CloseAnnot(annot);
  }
  if (pdf.FPDFPage_Flatten(page, 0) == 0) throw const EngineException('A page could not be made final.');
});

/// Draws the page once, off screen. PDFium writes standard appearances for marks that lack one while drawing, so this
/// makes sure other apps show exactly what Paddlefish shows.
void settleAppearances(FPDF_PAGE page) {
  final bitmap = pdf.FPDFBitmap_Create(1, 1, 0);
  if (bitmap == nullptr) return;
  pdf.FPDF_RenderPageBitmap(bitmap, page, 0, 0, 1, 1, 0, FPDF_ANNOT);
  pdf.FPDFBitmap_Destroy(bitmap);
}
