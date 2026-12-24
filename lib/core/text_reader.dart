import 'package:flutter/services.dart';

import '../engine/engine.dart';
import 'files.dart';

/// Reads the words in a picture, on the device: with a reader inside the app on Android, and the one Windows has.
class TextReader {
  const TextReader();
  static const _channel = MethodChannel('app.paddlefish/reader');

  Future<List<SeenWord>> read(ScanPicture picture) async {
    final Map<String, Object?>? seen;
    try {
      seen = await _channel.invokeMapMethod<String, Object?>('read', {
        'pixels': picture.pixels,
        'width': picture.width,
        'height': picture.height,
      });
    } on PlatformException catch (e) {
      throw FileAccessException.from(e, otherwise: 'The text on this page could not be read.');
    }
    final words = (seen!['words']! as List).cast<String>();
    final lines = seen['lines']! as List<int>, corners = seen['corners']! as List<double>;
    return [for (final (i, w) in words.indexed) SeenWord(w, lines[i], corners.sublist(i * 8, i * 8 + 8))];
  }
}
