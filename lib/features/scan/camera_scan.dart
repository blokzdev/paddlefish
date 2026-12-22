import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart' show PdfDocument;

import '../../core/files.dart';
import '../../core/services.dart';
import '../../engine/engine.dart';
import '../../engine/pictures.dart';
import '../../ui/feedback.dart';
import 'scan_reader.dart';

/// Scans paper with the camera into a searchable PDF in our own folder. Null if the user backs out or it fails, which
/// they have then been told.
Future<String?> scanPaper(BuildContext context) async {
  final services = context.services;
  final shots = await attempt(context, () => services.files.scan(services.folders.work));
  if (shots == null || shots.isEmpty || !context.mounted) return null;
  return attemptInSteps(context, 'Making a PDF', canStop: false, (progress) async {
    final pictures = <Picture>[];
    for (final path in shots) {
      final picture = await preparePicture(await File(path).readAsBytes());
      if (picture == null) throw const EngineException('The scanned pages could not be read. Please scan them again.');
      pictures.add(picture);
      await File(path).delete();
    }
    final path = services.folders.workFile();
    await services.engine.fromPictures(pictures, path);
    final document = await PdfDocument.openFile(path);
    try {
      final seen = await readScans(services, document, progress);
      if (seen == null || seen.readings.isEmpty) return path;
      final searchable = services.folders.workFile();
      await services.engine.addReadings(from: path, readings: seen.readings, to: searchable);
      return searchable;
    } catch (e, stack) {
      // The scan itself is what matters. Its text can still be read later on.
      debugPrint('$e\n$stack');
      return path;
    } finally {
      await document.dispose();
    }
  });
}

/// Saves a fresh scan where the user wants it. Backing out needs a second yes, because paper is a chore to scan again.
Future<DocumentSource?> saveScan(BuildContext context, String path) async {
  final files = context.services.files, now = DateTime.now().toString();
  final name = 'Scan ${now.substring(0, 10)} ${now.substring(11, 16).replaceAll(':', '.')}.pdf';
  final saved = await attempt(context, () => files.saveAs(path, name: name));
  if (saved != null || !context.mounted) return saved;
  final leave = await confirm(
    context,
    title: 'Throw away this scan?',
    body: "It hasn't been saved yet.",
    action: 'Throw away',
  );
  return leave || !context.mounted ? null : saveScan(context, path);
}
