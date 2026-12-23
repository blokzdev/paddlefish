import 'dart:ui' as ui;

import 'package:collection/collection.dart';

/// The color most of [area] has in [look], which is the paper if there are letters on it. Null if there is no such color,
/// as in a photo.
Future<ui.Color?> commonColor(ui.Image look, ui.Rect area) async {
  const across = 64, down = 32;
  final from = area.intersect(ui.Rect.fromLTWH(0, 0, look.width.toDouble(), look.height.toDouble()));
  if (from.width < 1 || from.height < 1) return null;
  // A few thousand dots tell as much as all of them.
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawImageRect(
    look,
    from,
    ui.Rect.fromLTWH(0, 0, across.toDouble(), down.toDouble()),
    ui.Paint()..filterQuality = ui.FilterQuality.none,
  );
  final picture = recorder.endRecording(), small = picture.toImageSync(across, down);
  picture.dispose();
  final bytes = await small.toByteData();
  small.dispose();
  if (bytes == null) return null;
  final seen = <int, int>{};
  for (var i = 0; i < across * down * 4; i += 4) {
    seen.update(bytes.getUint32(i) >> 8, (n) => n + 1, ifAbsent: () => 1);
  }
  final (rgb, dots) = seen.entries.map((e) => (e.key, e.value)).sortedBy((e) => e.$2).last;
  return dots < across * down * 0.3 ? null : ui.Color(0xFF000000 | rgb);
}
