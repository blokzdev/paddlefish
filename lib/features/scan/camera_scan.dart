import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart' show PdfDocument;

import '../../core/files.dart';
import '../../core/folders.dart';
import '../../core/services.dart';
import '../../engine/engine.dart';
import '../../engine/pictures.dart';
import '../../l10n/l10n.dart';
import '../../ui/feedback.dart';
import 'paper_page.dart';
import 'scan_reader.dart';

/// Scans paper with the camera into a searchable PDF in our own folder. Null if the user backs out or it fails, which
/// they have then been told. Without Google's scanner, the camera app and [PaperPage] do. The pages may be [isMore] for a
/// document that is there already.
Future<NewFile?> scanPaper(BuildContext context, {bool isMore = false}) async {
  final services = context.services;
  var hasScanner = true;
  final shots = await attempt(context, () async {
    try {
      return await services.files.scan(services.folders.scans);
    } on NoScanner catch (e) {
      debugPrint('$e');
      hasScanner = false;
      return const <String>[];
    }
  });
  if (!context.mounted) return null;
  if (!hasScanner) return Navigator.push(context, PaperPage.route(startsWith: PhotoSource.camera, isMore: isMore));
  return shots == null || shots.isEmpty ? null : makeScan(context, Future.value(shots), kept: shots);
}

/// Makes a scan of photos of paper that the user has. Null if they back out.
Future<NewFile?> scanPhotos(BuildContext context, {bool isMore = false}) =>
    Navigator.push(context, PaperPage.route(startsWith: PhotoSource.files, isMore: isMore));

/// Pages that were scanned, but that there is no PDF of yet: the app was closed in between, or it failed.
List<String> leftScans(Folders folders) =>
    [for (final file in Directory(folders.scans).listSync().whereType<File>()) file.path]..sort();

/// Makes a searchable PDF of [pages], which are pictures. Those that are [kept] go once it is there. Null if that fails,
/// which the user has then been told.
Future<NewFile?> makeScan(BuildContext context, Future<List<String>> pages, {List<String> kept = const []}) async {
  final services = context.services;
  final now = DateTime.now().toString(), day = now.substring(0, 10);
  return attemptInSteps(context, l10n.creatingPdf, stop: l10n.skip, (progress) async {
    final pictures = <Picture>[];
    for (final path in await pages) {
      final picture = await preparePicture(await File(path).readAsBytes());
      if (picture == null) throw EngineException(l10n.theScannedPagesCouldNot);
      pictures.add(picture);
    }
    final path = services.folders.workFile();
    await services.engine.fromPictures(pictures, path);
    final (path: searchable, :title) = await readPictures(services, path, progress);
    kept.forEach(dropFile);
    return (
      name: title == null ? '${l10n.scanName} $day ${now.substring(11, 16).replaceAll(':', '.')}' : '$title $day',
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
  final reading = readScans(services, document, progress, pages: pages);
  try {
    final seen = await progress.unlessStopped(reading);
    if (seen == null || seen.readings.isEmpty) return (path: path, title: null);
    final searchable = services.folders.workFile(), first = seen.readings.first;
    await services.engine.addReadings(from: path, readings: seen.readings, to: searchable);
    return (path: searchable, title: first.page == 1 ? titleOf(first) : null);
  } catch (e, stack) {
    debugPrint('$e\n$stack');
    return (path: path, title: null);
  } finally {
    // A page may still be read after the user has stopped it.
    unawaited(reading.whenComplete(document.dispose).then((_) {}, onError: (_) {}));
  }
}
