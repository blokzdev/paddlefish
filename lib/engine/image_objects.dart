/// Pictures as PDF page objects.
library;

import 'dart:ffi';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'native.dart';

/// Builds an image object from encoded [bytes]. JPEG data goes in untouched; anything else keeps its transparency.
FPDF_PAGEOBJECT newImageObject(FPDF_DOCUMENT doc, FPDF_PAGE page, Uint8List bytes) => using((a) {
  final object = pdf.FPDFPageObj_NewImageObj(doc);
  final pages = a<FPDF_PAGE>()..value = page;
  final isJpeg = bytes.length > 3 && bytes[0] == 0xFF && bytes[1] == 0xD8;
  if (isJpeg && loadJpeg(object, pages, bytes)) return object;

  final decoded = img.decodeImage(bytes);
  if (decoded == null) {
    pdf.FPDFPageObj_Destroy(object);
    throw const EngineException("That image is in a format Paddlefish can't read.");
  }
  final rgba = img.bakeOrientation(decoded).convert(numChannels: 4);
  final w = rgba.width, h = rgba.height;
  final data = rgba.getBytes(order: img.ChannelOrder.bgra);
  final buffer = malloc<Uint8>(data.length)..asTypedList(data.length).setAll(0, data);
  final bitmap = pdf.FPDFBitmap_CreateEx(w, h, FPDFBitmap_BGRA, buffer.cast(), w * 4);
  try {
    if (pdf.FPDFImageObj_SetBitmap(pages, 1, object, bitmap) == 0) {
      throw const EngineException('That image could not be added.');
    }
  } finally {
    pdf.FPDFBitmap_Destroy(bitmap);
    malloc.free(buffer);
  }
  return object;
});

typedef _GetBlock = Int Function(Pointer<Void>, UnsignedLong, Pointer<UnsignedChar>, UnsignedLong);

/// Gives [object] the JPEG in [bytes], untouched. False if PDFium can't read it.
bool loadJpeg(FPDF_PAGEOBJECT object, Pointer<FPDF_PAGE> pages, Uint8List bytes) => using((a) {
  final read = NativeCallable<_GetBlock>.isolateLocal((
    Pointer<Void> _,
    int position,
    Pointer<UnsignedChar> out,
    int size,
  ) {
    if (position + size > bytes.length) return 0;
    out.cast<Uint8>().asTypedList(size).setRange(0, size, bytes, position);
    return 1;
  }, exceptionalReturn: 0);
  try {
    final access = a<FPDF_FILEACCESS>();
    access.ref.m_FileLen = bytes.length;
    access.ref.m_GetBlock = read.nativeFunction.cast();
    return pdf.FPDFImageObj_LoadJpegFileInline(pages, 1, object, access) != 0;
  } finally {
    read.close();
  }
});
