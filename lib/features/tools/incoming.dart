import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:pdfrx/pdfrx.dart' show PdfDocument;

import '../../core/files.dart';
import '../../core/services.dart';
import '../../engine/engine.dart';
import '../../engine/pictures.dart';
import '../../ui/feedback.dart';
import '../document/password.dart';
import '../document/session.dart';
import '../scan/camera_scan.dart';

/// A file brought in to become pages: an unlocked PDF of our own, open for previews.
class Incoming {
  Incoming(this.name, this.path, this.document, {this.isPicture = false, this.wasLocked = false});
  final String name, path;
  final PdfDocument document;

  /// Whether it came as a picture, so that its words aren't known yet.
  final bool isPicture;

  /// Whether it had a password, which its pages here are free of.
  final bool wasLocked;

  int get pageCount => document.pages.length;

  /// Takes in a PDF or a picture, whichever it turns out to be. Null if the user gives up on its password.
  static Future<Incoming?> take(BuildContext context, DocumentSource source) async {
    final services = context.services, path = services.folders.workFile();
    await services.files.fetch(source, path);
    if (!context.mounted) return null;
    final isPdf = await _isPdf(path);
    if (!context.mounted) return null;
    if (isPdf) return _pdf(context, source, path);
    final pictures = await preparePictures(await File(path).readAsBytes());
    if (pictures.isEmpty) throw EngineException('Paddlefish can\'t read "${source.name}".');
    await services.engine.fromPictures(pictures, path);
    return Incoming(source.title, path, await PdfDocument.openFile(path), isPicture: true);
  }

  /// Some PDFs have a little of something else in front.
  static Future<bool> _isPdf(String path) async {
    final start = await File(path).openRead(0, 1024).expand((b) => b).toList();
    return latin1.decode(start).contains('%PDF-');
  }

  static Future<Incoming?> _pdf(BuildContext context, DocumentSource source, String path) async {
    final services = context.services;
    try {
      var (document, _) = await DocumentSession.openPdf(
        path,
        ({required wrong}) => askPassword(context, source.name, wrong: wrong),
      );
      final wasLocked = document.isEncrypted;
      if (wasLocked) {
        final unlocked = services.folders.workFile();
        await services.engine.save(document, unlocked, keepPassword: false);
        await document.dispose();
        path = unlocked;
        document = await PdfDocument.openFile(path);
      }
      return Incoming(source.title, path, document, wasLocked: wasLocked);
    } on PasswordNeeded {
      return null;
    }
  }

  /// Scans paper with the camera, or makes a scan of [photos] that are there already. Null if the user backs out.
  static Future<Incoming?> scan(BuildContext context, {bool photos = false}) async {
    final scan = await (photos ? scanPhotos(context, isMore: true) : scanPaper(context, isMore: true));
    return scan == null ? null : Incoming(scan.name, scan.path, await PdfDocument.openFile(scan.path));
  }

  /// Lets the user pick PDFs and pictures, and takes them in.
  static Future<List<Incoming>> pick(BuildContext context) async {
    final sources = await context.services.files.pick(FileKind.pages, many: true);
    if (sources.isEmpty || !context.mounted) return const [];
    return await attemptSlowly(context, 'Getting files', () => takeAll(context, sources)) ?? const [];
  }

  /// All of [sources], or none if one can't be read.
  static Future<List<Incoming>> takeAll(BuildContext context, List<DocumentSource> sources) async {
    final taken = <Incoming>[];
    try {
      for (final source in sources) {
        if (!context.mounted) break;
        if (await take(context, source) case final one?) taken.add(one);
      }
      return taken;
    } catch (_) {
      for (final t in taken) {
        await t.dispose();
      }
      rethrow;
    }
  }

  Future<void> dispose() async {
    await document.dispose();
    final file = File(path);
    if (file.existsSync()) await file.delete();
  }
}
