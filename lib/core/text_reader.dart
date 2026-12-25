import 'package:flutter/services.dart';

import '../engine/engine.dart';
import '../l10n/l10n.dart';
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
      throw FileAccessException.from(e, otherwise: l10n.theTextPageCouldNot);
    }
    final words = (seen!['words']! as List).cast<String>();
    final lines = seen['lines']! as List<int>, corners = seen['corners']! as List<double>;
    // Android's reader only: x and y of the letters, and how many of them belong to each word.
    final letters = seen['letters'] as List<double>? ?? const [], counts = seen['counts'] as List<int>?;
    var at = 0;
    List<(double, double)> next(int count) => [for (var i = 0; i < count; i++, at += 2) (letters[at], letters[at + 1])];
    return takeApart(picture, [
      for (final (i, w) in words.indexed)
        SeenWord(w, lines[i], corners.sublist(i * 8, i * 8 + 8), next(counts?[i] ?? 0)),
    ]);
  }
}
