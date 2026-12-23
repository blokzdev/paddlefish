/// Pictures as PDF page objects.
library;

import 'dart:ffi';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'native.dart';
import 'plain_pdf.dart';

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

/// How a finished file describes a JPEG.
Map<String, Object> jpegDict(int width, int height) => {
  '/Type': const PdfAtom('/XObject'),
  '/Subtype': const PdfAtom('/Image'),
  '/Width': PdfAtom('$width'),
  '/Height': PdfAtom('$height'),
  '/ColorSpace': const PdfAtom('/DeviceRGB'),
  '/BitsPerComponent': const PdfAtom('8'),
  '/Filter': const PdfAtom('/DCTDecode'),
};

/// A picture whose words changed, stored about as small as it was. [was] is how it was described.
PdfData scanData(img.Image picture, Map<String, Object> was) {
  final w = picture.width, h = picture.height;
  if ('${was['/BitsPerComponent']}' != '1') return PdfData(jpegDict(w, h), img.encodeJpg(picture, quality: 92));
  // Just black and white.
  final row = (w + 7) ~/ 8, bits = Uint8List(row * h);
  for (final p in picture) {
    if (p.r + p.g + p.b > 382) bits[p.y * row + (p.x >> 3)] |= 0x80 >> (p.x & 7);
  }
  return PdfData.pack(bits, {
    ...jpegDict(w, h)..remove('/Filter'),
    '/ColorSpace': const PdfAtom('/DeviceGray'),
    '/BitsPerComponent': const PdfAtom('1'),
  });
}

/// The pixels of an image object, without any see-through parts. Null if PDFium can't unpack it.
img.Image? pixelsOf(FPDF_PAGEOBJECT object) {
  final bitmap = pdf.FPDFImageObj_GetBitmap(object);
  if (bitmap == nullptr) return null;
  try {
    return readBitmap(bitmap);
  } finally {
    pdf.FPDFBitmap_Destroy(bitmap);
  }
}

/// Copies a PDFium bitmap as red, green and blue.
img.Image? readBitmap(FPDF_BITMAP bitmap) {
  final order = switch (pdf.FPDFBitmap_GetFormat(bitmap)) {
    FPDFBitmap_Gray => (1, img.ChannelOrder.red),
    FPDFBitmap_BGR => (3, img.ChannelOrder.bgr),
    FPDFBitmap_BGRx || FPDFBitmap_BGRA => (4, img.ChannelOrder.bgra),
    _ => null,
  };
  final w = pdf.FPDFBitmap_GetWidth(bitmap), h = pdf.FPDFBitmap_GetHeight(bitmap);
  if (order == null || w == 0 || h == 0) return null;
  final stride = pdf.FPDFBitmap_GetStride(bitmap);
  final bytes = Uint8List.fromList(pdf.FPDFBitmap_GetBuffer(bitmap).cast<Uint8>().asTypedList(stride * h));
  return img.Image.fromBytes(
    width: w,
    height: h,
    bytes: bytes.buffer,
    rowStride: stride,
    numChannels: order.$1,
    order: order.$2,
  ).convert(numChannels: 3);
}

/// [bytes] of a JPEG or PNG as a picture in a finished file.
PdfData pictureData(PlainPdf file, Uint8List bytes) {
  if (bytes.length > 3 && bytes[0] == 0xFF && bytes[1] == 0xD8) {
    final info = img.JpegDecoder().startDecode(bytes);
    // Four inks are stored in ways that readers disagree about, so those are unpacked first.
    final space = switch (_jpegChannels(bytes)) {
      1 => '/DeviceGray',
      3 => '/DeviceRGB',
      _ => null,
    };
    if (info != null && space != null) {
      return PdfData({...jpegDict(info.width, info.height), '/ColorSpace': PdfAtom(space)}, bytes);
    }
  }
  final decoded = img.decodeImage(bytes);
  if (decoded == null) throw const EngineException("That image is in a format Paddlefish can't read.");
  final image = img.bakeOrientation(decoded).convert(format: img.Format.uint8, numChannels: 4);
  final w = image.width, h = image.height;
  final pixels = image.getBytes(order: img.ChannelOrder.rgba), colors = Uint8List(w * h * 3), alpha = Uint8List(w * h);
  for (var i = 0; i < w * h; i++) {
    colors.setRange(i * 3, i * 3 + 3, pixels, i * 4);
    alpha[i] = pixels[i * 4 + 3];
  }
  Map<String, Object> dict(String space) => {...jpegDict(w, h), '/ColorSpace': PdfAtom(space)}..remove('/Filter');
  final isClear = alpha.any((a) => a != 255);
  return PdfData.pack(colors, {
    ...dict('/DeviceRGB'),
    if (isClear) '/SMask': file.add(PdfData.pack(alpha, dict('/DeviceGray'))),
  });
}

/// How many colors a JPEG mixes: 1, 3 or 4. 0 if it can't be found.
int _jpegChannels(Uint8List b) {
  for (var i = 2; i + 9 < b.length && b[i] == 0xFF;) {
    final kind = b[i + 1];
    if (kind >= 0xC0 && kind <= 0xCF && kind != 0xC4 && kind != 0xC8 && kind != 0xCC) return b[i + 9];
    i += 2 + (b[i + 2] << 8 | b[i + 3]);
  }
  return 0;
}
