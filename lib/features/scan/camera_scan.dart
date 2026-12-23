import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart' show PdfDocument;

import '../../core/services.dart';
import '../../engine/engine.dart';
import '../../engine/pictures.dart';
import '../../ui/feedback.dart';
import 'scan_reader.dart';

/// Scans paper with the camera into a searchable PDF in our own folder. Null if the user backs out or it fails, which
/// they have then been told.
Future<({String name, String path})?> scanPaper(BuildContext context) async {
  final services = context.services;
  final shots = await attempt(context, () => services.files.scan(services.folders.work));
  if (shots == null || shots.isEmpty || !context.mounted) return null;
  final now = DateTime.now().toString(), day = now.substring(0, 10);
  return attemptInSteps(context, 'Making a PDF', stop: 'Skip', (progress) async {
    final pictures = <Picture>[];
    for (final path in shots) {
      final picture = await preparePicture(await File(path).readAsBytes());
      if (picture == null) throw const EngineException('The scanned pages could not be read. Please scan them again.');
      pictures.add(picture);
      await File(path).delete();
    }
    final path = services.folders.workFile();
    await services.engine.fromPictures(pictures, path);
    final (path: searchable, :title) = await readPictures(services, path, progress);
    return (
      name: title == null ? 'Scan $day ${now.substring(11, 16).replaceAll(':', '.')}' : '$title $day',
      path: searchable,
    );
  });
}

/// Puts the words that can be seen on the [pages] of the PDF at [path] behind them, or on all of its pages, and turns
/// those upright. Also finds a title for it, if there is one. If the user stops this, or it fails, the PDF is good as it
/// is: its words can still be read later on.
Future<({String path, String? title})> readPictures(
  Services services,
  String path,
  Progress progress, {
  Set<int>? pages,
}) async {
  final document = await PdfDocument.openFile(path);
  try {
    final seen = await readScans(services, document, progress, pages: pages);
    if (seen == null || seen.readings.isEmpty) return (path: path, title: null);
    final searchable = services.folders.workFile(), first = seen.readings.first;
    await services.engine.addReadings(from: path, readings: seen.readings, to: searchable);
    return (path: searchable, title: first.page == 1 ? titleOf(first) : null);
  } catch (e, stack) {
    debugPrint('$e\n$stack');
    return (path: path, title: null);
  } finally {
    await document.dispose();
  }
}
