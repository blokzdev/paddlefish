import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:pdfrx/pdfrx.dart' show PdfDocument;

import '../../core/files.dart';
import '../../core/services.dart';
import '../../engine/engine.dart';
import '../../engine/pictures.dart';
import '../document/password.dart';
import '../document/session.dart';
import '../scan/camera_scan.dart';

/// A file brought in to become pages: an unlocked PDF of our own, open for previews.
class Incoming {
  Incoming(this.name, this.path, this.document);
  final String name, path;
  final PdfDocument document;

  int get pageCount => document.pages.length;

  /// Takes in a PDF, asking for its password if it has one. Null if the user gives up on that.
  static Future<Incoming?> pdf(BuildContext context, DocumentSource source) async {
    final services = context.services;
    var path = services.folders.workFile();
    await services.files.fetch(source, path);
    if (!context.mounted) return null;
    try {
      var (document, _) = await DocumentSession.openPdf(
        path,
        ({required wrong}) => askPassword(context, source.name, wrong: wrong),
      );
      if (document.isEncrypted) {
        final unlocked = services.folders.workFile();
        await services.engine.save(document, unlocked, keepPassword: false);
        await document.dispose();
        path = unlocked;
        document = await PdfDocument.openFile(path);
      }
      return Incoming(source.title, path, document);
    } on PasswordNeeded {
      return null;
    }
  }

  /// Takes in a picture as a one-page PDF.
  static Future<Incoming> picture(Services services, DocumentSource source) async {
    final raw = services.folders.workFile('picture'), path = services.folders.workFile();
    await services.files.fetch(source, raw);
    final picture = await preparePicture(await File(raw).readAsBytes());
    await File(raw).delete();
    if (picture == null) throw EngineException('"${source.name}" is a kind of picture Paddlefish can\'t read.');
    await services.engine.fromPictures([picture], path);
    return Incoming(source.title, path, await PdfDocument.openFile(path));
  }

  /// Scans paper with the camera. Null if the user backs out.
  static Future<Incoming?> scan(BuildContext context) async {
    final path = await scanPaper(context);
    return path == null ? null : Incoming('Scan', path, await PdfDocument.openFile(path));
  }

  /// Lets the user pick files of [kind] and takes them in.
  static Future<List<Incoming>> pick(BuildContext context, FileKind kind) async {
    final sources = await context.services.files.pick(kind, many: true);
    return context.mounted ? takeAll(context, kind, sources) : const [];
  }

  /// All of [sources], or none if one can't be read.
  static Future<List<Incoming>> takeAll(BuildContext context, FileKind kind, List<DocumentSource> sources) async {
    final services = context.services, taken = <Incoming>[];
    try {
      for (final source in sources) {
        if (!context.mounted) break;
        final one = kind == FileKind.image ? await picture(services, source) : await pdf(context, source);
        if (one != null) taken.add(one);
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
