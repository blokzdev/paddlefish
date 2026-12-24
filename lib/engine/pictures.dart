/// Gets pictures from the user's files ready for a PDF.
library;

import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:image/image.dart' as img;

import 'tiff.dart';

/// A picture that can go straight into a PDF: a JPEG or PNG the right way up and no bigger than it needs to be.
typedef Picture = ({Uint8List bytes, int width, int height});

/// The first picture in a file. Null if the format isn't one we can read.
Future<Picture?> preparePicture(Uint8List bytes) async => (await _prepare(bytes, onlyFirst: true)).firstOrNull;

/// All pages of a file with pictures, of which only TIFFs have more than one. Empty if the format isn't one we can read.
Future<List<Picture>> preparePictures(Uint8List bytes) => _prepare(bytes);

const _longest = 3000;

Future<List<Picture>> _prepare(Uint8List bytes, {bool onlyFirst = false}) async {
  if (isTiff(bytes)) {
    return Isolate.run(() {
      try {
        final pages = tiffPages(bytes);
        return [for (final page in onlyFirst ? pages.take(1) : pages) _pack(_fit(page, _longest))];
      } catch (_) {
        // Damaged files fail in many different ways inside the decoder. To us they all mean "can't read it".
        return const [];
      }
    });
  }
  if (_asItIs(bytes) case final picture?) return [picture];
  final image = await readPicture(bytes, longest: _longest);
  return image == null ? const [] : [await Isolate.run(() => _pack(image))];
}

/// The dots of a picture, upright and no more than [longest] either way. Null if the format isn't one we can read.
///
/// Prefers what the device itself reads. That is quick, takes little memory even for the largest photos, and on Android
/// includes the HEIC files that many phones take.
Future<img.Image?> readPicture(Uint8List bytes, {required int longest}) async {
  if (!isTiff(bytes)) {
    try {
      return await _byDevice(bytes, longest);
    } on Exception {
      // It may still be one that the package knows.
    }
  }
  return Isolate.run(() {
    try {
      final image = isTiff(bytes) ? tiffPages(bytes).first : img.decodeImage(bytes);
      return image == null ? null : _fit(img.bakeOrientation(image), longest);
    } catch (_) {
      return null;
    }
  });
}

Future<img.Image> _byDevice(Uint8List bytes, int longest) async {
  final descriptor = await ui.ImageDescriptor.encoded(await ui.ImmutableBuffer.fromUint8List(bytes));
  ui.Codec? codec;
  ui.Image? image;
  try {
    final w = descriptor.width, h = descriptor.height, scale = min(1.0, longest / max(w, h));
    codec = await descriptor.instantiateCodec(
      targetWidth: max(1, (w * scale).round()),
      targetHeight: max(1, (h * scale).round()),
    );
    image = (await codec.getNextFrame()).image;
    final dots = await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
    if (dots == null) throw Exception('No dots');
    return img.Image.fromBytes(width: image.width, height: image.height, bytes: dots.buffer, numChannels: 4);
  } finally {
    image?.dispose();
    codec?.dispose();
    descriptor.dispose();
  }
}

/// A JPEG that is fine already, so that it doesn't lose anything.
Picture? _asItIs(Uint8List bytes) {
  if (bytes.length < 4 || bytes[0] != 0xFF || bytes[1] != 0xD8) return null;
  if ((img.decodeJpgExif(bytes)?.imageIfd.orientation ?? 1) != 1) return null;
  final info = img.JpegDecoder().startDecode(bytes);
  if (info == null || max(info.width, info.height) > _longest) return null;
  return (bytes: bytes, width: info.width, height: info.height);
}

img.Image _fit(img.Image image, int longest) => max(image.width, image.height) <= longest
    ? image
    : img.copyResize(
        // Dots that are only black or white have no gray to be mixed into.
        image.convert(format: img.Format.uint8, numChannels: max(3, image.numChannels)),
        width: image.width > image.height ? longest : null,
        height: image.width > image.height ? null : longest,
        interpolation: img.Interpolation.average,
      );

Picture _pack(img.Image image) {
  final isClear = image.hasAlpha && image.any((p) => p.a < p.maxChannelValue);
  final plain = image.convert(format: img.Format.uint8, numChannels: isClear ? 4 : 3);
  final bytes = isClear || _isDrawn(plain) ? img.encodePng(plain) : img.encodeJpg(plain, quality: 90);
  return (bytes: bytes, width: plain.width, height: plain.height);
}

/// Whether this is a screenshot, a drawing or black and white text. Most of their dots are just like the one beside them,
/// so they stay small as they are, and would only get smudges as a JPEG.
bool _isDrawn(img.Image image) {
  final step = max(1, sqrt(image.width * image.height / 10000).floor());
  var looked = 0, same = 0;
  for (var y = 0; y < image.height; y += step) {
    for (var x = 1; x < image.width; x += step) {
      final a = image.getPixel(x - 1, y), b = image.getPixel(x, y);
      looked++;
      if (a.r == b.r && a.g == b.g && a.b == b.b) same++;
    }
  }
  return same * 2 > looked;
}
