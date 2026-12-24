import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart' show PdfDocument;

import '../../core/files.dart';
import '../../core/folders.dart';
import '../../core/services.dart';
import '../../engine/engine.dart';
import '../../engine/pictures.dart';
import '../../ui/feedback.dart';
import 'scan_reader.dart';

/// Scans paper with the camera into a searchable PDF in our own folder. Null if the user backs out or it fails, which
/// they have then been told. Without a scanner they are offered to [usePictures] instead.
Future<NewFile?> scanPaper(BuildContext context, {required VoidCallback usePictures}) async {
  final services = context.services;
  final shots = await attempt(context, () async {
    try {
      return await services.files.scan(services.folders.scans);
    } on NoScanner catch (e) {
      if (context.mounted) say(context, e.message, action: 'Choose pictures', onAction: usePictures);
      return null;
    }
  });
  return shots == null || shots.isEmpty || !context.mounted ? null : makeScan(context, shots);
}

/// Pages that were scanned, but that there is no PDF of yet: the app was closed in between, or it failed.
List<String> leftScans(Folders folders) =>
    [for (final file in Directory(folders.scans).listSync().whereType<File>()) file.path]..sort();

/// Makes a searchable PDF of the pages in [shots], which are kept until it is there. Null if that fails, which the user
/// has then been told.
Future<NewFile?> makeScan(BuildContext context, List<String> shots) async {
  final services = context.services;
  final now = DateTime.now().toString(), day = now.substring(0, 10);
  return attemptInSteps(context, 'Making a PDF', stop: 'Skip', (progress) async {
    final pictures = <Picture>[];
    for (final path in shots) {
      final picture = await preparePicture(await File(path).readAsBytes());
      if (picture == null) throw const EngineException('The scanned pages could not be read. Please scan them again.');
      pictures.add(picture);
    }
    final path = services.folders.workFile();
    await services.engine.fromPictures(pictures, path);
    final (path: searchable, :title) = await readPictures(services, path, progress);
    for (final path in shots) {
      await File(path).delete();
    }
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
