/// Gets pictures from the user's files ready for a PDF.
library;

import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// A picture that can go straight into a PDF: a JPEG or PNG the right way up and no bigger than it needs to be.
typedef Picture = ({Uint8List bytes, int width, int height});

/// Null if the format isn't one we can read.
Future<Picture?> preparePicture(Uint8List bytes, {int longest = 3000}) => Isolate.run(() {
  final img.Image? decoded;
  try {
    decoded = img.decodeImage(bytes);
  } catch (_) {
    // Damaged files fail in many different ways inside the decoder. To us they all mean "can't read it".
    return null;
  }
  if (decoded == null) return null;
  final isJpeg = bytes.length > 3 && bytes[0] == 0xFF && bytes[1] == 0xD8;
  final upright = !decoded.exif.imageIfd.hasOrientation || decoded.exif.imageIfd.orientation == 1;
  if (isJpeg && upright && max(decoded.width, decoded.height) <= longest) {
    return (bytes: bytes, width: decoded.width, height: decoded.height);
  }
  var image = img.bakeOrientation(decoded);
  if (max(image.width, image.height) > longest) {
    image = image.width > image.height
        ? img.copyResize(image, width: longest, interpolation: img.Interpolation.average)
        : img.copyResize(image, height: longest, interpolation: img.Interpolation.average);
  }
  final out = image.hasAlpha ? img.encodePng(image) : img.encodeJpg(image, quality: 90);
  return (bytes: out, width: image.width, height: image.height);
});
