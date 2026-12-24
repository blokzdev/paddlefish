/// Sends pages to a Windows printer the user has already chosen.
library;

import 'dart:ffi';
import 'dart:math';

import 'package:pdfrx_engine/pdfrx_engine.dart' show PdfDocument;

import 'native.dart';

/// What the print dialog told us: a device context and the paper behind it, in printer dots.
class PrintJob {
  const PrintJob({
    required this.dc,
    required this.name,
    required this.width,
    required this.height,
    required this.dpiX,
    required this.dpiY,
    required this.from,
    required this.to,
    this.output,
  });
  final int dc;
  final String name;
  final int width, height, dpiX, dpiY, from, to;

  /// Where a printer that makes files puts its file. Without this, it asks.
  final String? output;
}

Future<void> printOnWindows(PdfDocument doc, PrintJob job) async => onEngine(_print, (await doc.address, job));

final class _DocInfo extends Struct {
  @Int32()
  external int cbSize;
  external Pointer<UnsignedShort> docName;
  external Pointer<UnsignedShort> output;
  external Pointer<UnsignedShort> dataType;
  @Uint32()
  external int type;
}

final class _BitmapInfo extends Struct {
  @Uint32()
  external int size;
  @Int32()
  external int width, height;
  @Uint16()
  external int planes, bitCount;
  @Uint32()
  external int compression, sizeImage;
  @Int32()
  external int xPelsPerMeter, yPelsPerMeter;
  @Uint32()
  external int clrUsed, clrImportant, colors;
}

void _print((int, PrintJob) message) {
  final (address, job) = message;
  final doc = docAt(address), dc = Pointer<Void>.fromAddress(job.dc);
  final gdi = DynamicLibrary.open('gdi32.dll');
  final startDoc = gdi
      .lookupFunction<Int32 Function(Pointer<Void>, Pointer<_DocInfo>), int Function(Pointer<Void>, Pointer<_DocInfo>)>(
        'StartDocW',
      );
  int Function(Pointer<Void>) simple(String name) =>
      gdi.lookupFunction<Int32 Function(Pointer<Void>), int Function(Pointer<Void>)>(name);
  final startPage = simple('StartPage'), endPage = simple('EndPage'), endDoc = simple('EndDoc');
  final abortDoc = simple('AbortDoc'), deleteDc = simple('DeleteDC');
  final stretch = gdi
      .lookupFunction<
        Int32 Function(
          Pointer<Void>,
          Int32,
          Int32,
          Int32,
          Int32,
          Int32,
          Int32,
          Int32,
          Int32,
          Pointer<Void>,
          Pointer<_BitmapInfo>,
          Uint32,
          Uint32,
        ),
        int Function(
          Pointer<Void>,
          int,
          int,
          int,
          int,
          int,
          int,
          int,
          int,
          Pointer<Void>,
          Pointer<_BitmapInfo>,
          int,
          int,
        )
      >('StretchDIBits');

  final lastError = DynamicLibrary.open('kernel32.dll')
      .lookupFunction<Uint32 Function(), int Function()>('GetLastError', isLeaf: true);
  const cancelled = 1223;

  using((a) {
    var finished = false;
    try {
      final info = a<_DocInfo>();
      info.ref
        ..cbSize = sizeOf<_DocInfo>()
        ..docName = a.wide(job.name)
        ..output = job.output == null ? nullptr : a.wide(job.output!);
      if (startDoc(dc, info) <= 0) {
        // "Microsoft Print to PDF" asks here for a name, and people may think better of it.
        if (lastError() == cancelled) return;
        throw const EngineException("The printer didn't accept this document.");
      }
      final last = min(job.to, pdf.FPDF_GetPageCount(doc));
      for (var n = max(1, job.from); n <= last; n++) {
        withPage(doc, n, (page) {
          final wide = pdf.FPDF_GetPageWidthF(page), tall = pdf.FPDF_GetPageHeightF(page);
          // Turn the page when that suits the paper better.
          final turn = (wide > tall) != (job.width > job.height);
          final w = turn ? tall : wide, h = turn ? wide : tall;
          // Print at actual size, shrinking only what would not fit.
          final fit = min(1.0, min(job.width / (w / 72 * job.dpiX), job.height / (h / 72 * job.dpiY)));
          final outW = (w / 72 * job.dpiX * fit).round(), outH = (h / 72 * job.dpiY * fit).round();
          final quality = min(1.0, 300 / max(job.dpiX, job.dpiY));
          final pxW = max(1, (outW * quality).round()), pxH = max(1, (outH * quality).round());

          final bitmap = pdf.FPDFBitmap_Create(pxW, pxH, 0);
          if (bitmap == nullptr) throw EngineException('There is not enough memory to print page $n.');
          try {
            pdf.FPDFBitmap_FillRect(bitmap, 0, 0, pxW, pxH, 0xFFFFFFFF);
            pdf.FPDF_RenderPageBitmap(bitmap, page, 0, 0, pxW, pxH, turn ? 1 : 0, FPDF_ANNOT | FPDF_PRINTING);
            final header = a<_BitmapInfo>();
            header.ref
              ..size = 40
              ..width = pxW
              ..height = -pxH
              ..planes = 1
              ..bitCount = 32;
            const srcCopy = 0x00CC0020;
            if (startPage(dc) <= 0) throw const EngineException('The printer stopped responding.');
            stretch(
              dc,
              (job.width - outW) ~/ 2,
              (job.height - outH) ~/ 2,
              outW,
              outH,
              0,
              0,
              pxW,
              pxH,
              pdf.FPDFBitmap_GetBuffer(bitmap),
              header,
              0,
              srcCopy,
            );
            if (endPage(dc) <= 0) throw const EngineException('The printer stopped responding.');
          } finally {
            pdf.FPDFBitmap_Destroy(bitmap);
          }
        });
      }
      endDoc(dc);
      finished = true;
    } finally {
      if (!finished) abortDoc(dc);
      deleteDc(dc);
    }
  });
}
