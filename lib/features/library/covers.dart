import 'dart:ui' as ui;

import 'package:pdfrx/pdfrx.dart' hide PdfPoint, PdfRect;

import '../../core/library.dart';

/// Draws the first page of [document] for the library. Locked documents never get a cover.
Future<void> drawCover(Library library, LibraryEntry entry, PdfDocument document) async {
  if (entry.locked) return;
  final page = document.pages.first;
  const width = 420.0;
  final image = await page.render(
    fullWidth: width,
    fullHeight: width * page.height / page.width,
    backgroundColor: 0xFFFFFFFF,
  );
  if (image == null) return;
  final picture = await image.createImage();
  image.dispose();
  final png = await picture.toByteData(format: ui.ImageByteFormat.png);
  picture.dispose();
  if (png != null) library.saveCover(entry, png.buffer.asUint8List());
}
