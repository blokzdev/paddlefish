/// Reads TIFF files, as scanners and fax machines write them. The image package draws them, but trips over some of the
/// ways they are packed, so those are unpacked here first.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

bool isTiff(Uint8List b) =>
    b.length > 8 && (b[0] == 0x49 && b[1] == 0x49 && b[2] == 42 || b[0] == 0x4D && b[1] == 0x4D && b[3] == 42);

/// The pages in [bytes], upright. They come one by one, as they can be large. Throws if they can't be read.
Iterable<img.Image> tiffPages(Uint8List bytes) sync* {
  final file = img.TiffDecoder().startDecode(bytes);
  if (file == null) throw const FormatException('Not a TIFF');
  for (final page in file.images) {
    // Just a small preview of another page.
    if (_number(page, 254) & 1 != 0) continue;
    if (page.width * page.height > 250e6) throw const FormatException('Too large');
    final isBigEndian = file.bigEndian ?? false, plain = _unpack(page, bytes, isBigEndian);
    var image = page.decode(img.InputBuffer(plain ?? bytes, bigEndian: isBigEndian));
    image.exif.imageIfd.orientation = _number(page, 274, 1);
    image = img.bakeOrientation(image);
    // Faxes often have half as many lines as dots in a line.
    final across = _ratio(page, 282), down = _ratio(page, 283);
    if (across > down * 1.2 && down > 0 && across < down * 3) {
      image = img.copyResize(image, width: image.width, height: (image.height * across / down).round());
    }
    yield image;
  }
}

int _number(img.TiffImage page, int tag, [int otherwise = 0]) => page.tags[tag]?.read()?.toInt() ?? otherwise;
double _ratio(img.TiffImage page, int tag) => page.tags[tag]?.read()?.toDouble() ?? 0;

/// The dots of [page] as they are without any packing, and [page] changed to fit. Null if it can stay as it is.
Uint8List? _unpack(img.TiffImage page, Uint8List bytes, bool isBigEndian) {
  final samples = page.samplesPerPixel, bits = page.bitsPerSample;
  if (samples > 1 && _number(page, 284, 1) == 2) throw const FormatException('Colors stored apart');
  final isJpeg = page.compression == 7;
  final row = isJpeg ? page.tileWidth * 3 : (page.tileWidth * samples * bits + 7) >> 3, size = row * page.tileHeight;
  final Uint8List Function(Uint8List part) unpack;
  switch (page.compression) {
    case 5:
      unpack = (part) => _lzw(part, size);
    case 7:
      final tables = page.tags[347]?.read()?.toData();
      final isRgb = page.photometricType == img.TiffPhotometricType.rgb;
      unpack = (part) => _jpeg(part, tables, page.tileWidth, page.tileHeight, isRgb: isRgb);
    case 8 || 32946:
      unpack = (part) => Uint8List.fromList(zlib.decode(part));
    case 32773:
      unpack = (part) => _packBits(part, size);
    default:
      return null;
  }
  final starts = page.tileOffsets!, lengths = page.tileByteCounts!, plain = Uint8List(size * starts.length);
  for (final (i, start) in starts.indexed) {
    final part = unpack(Uint8List.sublistView(bytes, start, start + lengths[i]));
    if (page.predictor == 2) _addUp(part, row, samples, bits, isBigEndian ? Endian.big : Endian.little);
    plain.setRange(i * size, i * size + (part.length < size ? part.length : size), part);
  }
  if (isJpeg) {
    page
      ..samplesPerPixel = 3
      ..channelsPerPixel = 3
      ..photometricType = img.TiffPhotometricType.rgb
      ..imageType = img.TiffImageType.rgb;
  }
  page
    ..compression = 1
    ..predictor = 1
    ..tileOffsets = [for (var i = 0; i < starts.length; i++) i * size]
    ..tileByteCounts = List.filled(starts.length, size);
  return plain;
}

/// Undoes storing each dot as how much it differs from the one before it.
void _addUp(Uint8List part, int row, int samples, int bits, Endian endian) {
  final data = ByteData.sublistView(part);
  for (var y = 0; y + row <= part.length; y += row) {
    if (bits == 8) {
      for (var i = y + samples; i < y + row; i++) {
        part[i] += part[i - samples];
      }
    } else if (bits == 16) {
      for (var i = y + samples * 2; i < y + row; i += 2) {
        data.setUint16(i, data.getUint16(i, endian) + data.getUint16(i - samples * 2, endian), endian);
      }
    }
  }
}

Uint8List _packBits(Uint8List part, int size) {
  final out = Uint8List(size);
  for (var i = 0, at = 0; i + 1 < part.length && at < size;) {
    final n = part[i++];
    if (n == 128) continue;
    final end = (at + (n < 128 ? n + 1 : 257 - n)).clamp(0, size);
    while (at < end && i < part.length) {
      out[at++] = n < 128 ? part[i++] : part[i];
    }
    if (n > 128) i++;
  }
  return out;
}

/// Every code stands for a stretch of what came out so far.
Uint8List _lzw(Uint8List part, int size) {
  if (part.length > 1 && part[0] == 0 && part[1] == 1) throw const FormatException('An older way of packing');
  final out = Uint8List(size), starts = Int32List(4097), lengths = Int32List(4097);
  var at = 0, next = 258, width = 9, held = 0, count = 0, start = 0, length = 0;
  for (final byte in part) {
    held = (held << 8 | byte) & 0xFFFFFF;
    count += 8;
    if (count < width) continue;
    count -= width;
    final code = held >> count & (1 << width) - 1;
    if (code == 257 || at >= size) break;
    if (code == 256) {
      (next, width, length) = (258, 9, 0);
      continue;
    }
    if (length > 0 && next < 4096) {
      // The one before and the first byte of this one, which is about to follow it.
      starts[next] = start;
      lengths[next] = length + 1;
      next++;
      if (next == (1 << width) - 1 && width < 12) width++;
    }
    if (code >= next && code > 255) throw const FormatException('Damaged');
    start = at;
    if (code < 256) {
      out[at++] = code;
    } else {
      for (var i = starts[code], end = i + lengths[code]; i < end && at < size;) {
        out[at++] = out[i++];
      }
    }
    length = at - start;
  }
  return out;
}

/// The red, green and blue of a JPEG that keeps its [tables] elsewhere.
Uint8List _jpeg(Uint8List part, Uint8List? tables, int width, int height, {required bool isRgb}) {
  final whole = BytesBuilder(copy: false)..add([0xFF, 0xD8]);
  if (tables != null && tables.length > 4) whole.add(Uint8List.sublistView(tables, 2, tables.length - 2));
  // Without this note, the colors are taken for brightness and tint.
  if (isRgb) whole.add([0xFF, 0xEE, 0, 14, ...'Adobe'.codeUnits, 0, 100, 0, 0, 0, 0, 0]);
  whole.add(Uint8List.sublistView(part, 2));
  final image = img.decodeJpg(whole.takeBytes());
  if (image == null) throw const FormatException('Damaged');
  final colors = image.convert(format: img.Format.uint8, numChannels: 3).getBytes(),
      out = Uint8List(width * height * 3);
  final across = image.width < width ? image.width : width;
  for (var y = 0; y < height && y < image.height; y++) {
    out.setRange(y * width * 3, (y * width + across) * 3, colors, y * image.width * 3);
  }
  return out;
}
