/// Getting documents in and out of the app.
///
/// Android hands out content URIs and Windows hands out paths. The rest of the app only sees a [DocumentSource] and
/// ordinary files in our private folders.
library;

import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:pdfrx_engine/pdfrx_engine.dart' show PdfDocument;
import 'package:share_plus/share_plus.dart';

import '../engine/windows_print.dart';

/// Where a document lives outside the app: a path, or a content URI on Android.
@immutable
class DocumentSource {
  const DocumentSource({required this.uri, required this.name, this.canWrite = false});

  DocumentSource.file(String path) : uri = path, name = p.basename(path), canWrite = true;

  final String uri;
  final String name;

  /// Whether we can save back to the same place.
  final bool canWrite;

  bool get isContentUri => uri.startsWith('content://');

  /// The name without its extension.
  String get title => p.basenameWithoutExtension(name);

  Map<String, Object?> toJson() => {'uri': uri, 'name': name, 'write': canWrite};
  static DocumentSource? fromJson(Object? json) => switch (json) {
    {'uri': final String uri, 'name': final String name} => DocumentSource(
      uri: uri,
      name: name,
      canWrite: json['write'] == true,
    ),
    _ => null,
  };

  @override
  bool operator ==(Object other) => other is DocumentSource && other.uri == uri;
  @override
  int get hashCode => uri.hashCode;
}

enum FileKind {
  pdf('PDF', 'application/pdf', ['pdf']),
  image('Images', 'image/*', ['jpg', 'jpeg', 'png', 'webp', 'bmp', 'gif', 'tif', 'tiff']),
  jpeg('JPEG picture', 'image/jpeg', ['jpg']),
  png('PNG picture', 'image/png', ['png']),
  text('Text', 'text/plain', ['txt']),
  zip('Zip', 'application/zip', ['zip']);

  const FileKind(this.label, this.mime, this.extensions);
  final String label, mime;
  final List<String> extensions;
}

class FileAccessException implements Exception {
  const FileAccessException(this.message);
  final String message;
  @override
  String toString() => message;
}

abstract class Files {
  static Files create() => Platform.isAndroid ? AndroidFiles() : DesktopFiles();

  /// Documents handed to us by the system: "Open with", the share sheet, a double click.
  Stream<List<DocumentSource>> get incoming;

  /// Documents the app was launched with.
  Future<List<DocumentSource>> launchedWith();

  Future<List<DocumentSource>> pick(FileKind kind, {bool many = false});

  /// Whether paper can be scanned with a camera.
  bool get canScan => false;

  /// Lets the user scan paper. The pages arrive as pictures in [folder]. Empty if they back out.
  Future<List<String>> scan(String folder) async => const [];

  /// Copies the document to [path], which must be inside the app's own folders.
  Future<void> fetch(DocumentSource source, String path);

  /// Replaces the original with the file at [path].
  Future<void> store(DocumentSource source, String path);

  /// Asks where to save, then writes the file at [path] there. Null if the user backs out.
  Future<DocumentSource?> saveAs(String path, {required String name, FileKind kind = FileKind.pdf});

  Future<void> share(String path, {required String name, String mime = 'application/pdf'});

  bool get canPrint;
  Future<void> print(String path, {required String name});

  Future<void> shareFile(String path, String name, String mime) async {
    final result = await SharePlus.instance.share(
      ShareParams(
        files: [XFile(path, name: name, mimeType: mime)],
        fileNameOverrides: [name],
      ),
    );
    if (result.status == ShareResultStatus.unavailable) {
      throw const FileAccessException("Sharing isn't available on this device.");
    }
  }
}

class AndroidFiles extends Files {
  AndroidFiles() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'incoming') _incoming.add(_sources(call.arguments));
    });
  }

  static const _channel = MethodChannel('app.paddlefish/files');
  final _incoming = StreamController<List<DocumentSource>>.broadcast();

  static List<DocumentSource> _sources(Object? raw) => [
    for (final m in (raw as List? ?? const [])) ?DocumentSource.fromJson((m as Map).cast<String, Object?>()),
  ];

  Future<T?> _call<T>(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on PlatformException catch (e) {
      throw FileAccessException(e.message ?? 'That file could not be reached.');
    }
  }

  @override
  Stream<List<DocumentSource>> get incoming => _incoming.stream;

  @override
  Future<List<DocumentSource>> launchedWith() async => _sources(await _call<Object>('launchedWith'));

  @override
  Future<List<DocumentSource>> pick(FileKind kind, {bool many = false}) async =>
      _sources(await _call<Object>('pick', {'mime': kind.mime, 'many': many}));

  @override
  bool get canScan => true;

  @override
  Future<List<String>> scan(String folder) async => (await _call<List<Object?>>('scan', folder) ?? const []).cast();

  @override
  Future<void> fetch(DocumentSource source, String path) => _call<void>('fetch', {'uri': source.uri, 'path': path});

  @override
  Future<void> store(DocumentSource source, String path) => _call<void>('store', {'uri': source.uri, 'path': path});

  @override
  Future<DocumentSource?> saveAs(String path, {required String name, FileKind kind = FileKind.pdf}) async =>
      _sources(await _call<Object>('saveAs', {'path': path, 'name': name, 'mime': kind.mime})).firstOrNull;

  @override
  Future<void> share(String path, {required String name, String mime = 'application/pdf'}) =>
      shareFile(path, name, mime);

  @override
  bool get canPrint => true;

  @override
  Future<void> print(String path, {required String name}) => _call<void>('print', {'path': path, 'name': name});
}

class DesktopFiles extends Files {
  DesktopFiles() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'incoming') _incoming.add(_fromPaths((call.arguments as List).cast<String>()));
    });
  }

  static const _channel = MethodChannel('app.paddlefish/files');

  /// Command line arguments, set by `main`.
  static List<String> arguments = const [];
  final _incoming = StreamController<List<DocumentSource>>.broadcast();

  static List<DocumentSource> _fromPaths(Iterable<String> paths) => [
    for (final path in paths)
      if (path.toLowerCase().endsWith('.pdf') && File(path).existsSync()) DocumentSource.file(p.absolute(path)),
  ];

  static XTypeGroup _group(FileKind kind) => XTypeGroup(label: kind.label, extensions: kind.extensions);

  @override
  Stream<List<DocumentSource>> get incoming => _incoming.stream;

  @override
  Future<List<DocumentSource>> launchedWith() async => _fromPaths(arguments);

  @override
  Future<List<DocumentSource>> pick(FileKind kind, {bool many = false}) async {
    final files = many
        ? await openFiles(acceptedTypeGroups: [_group(kind)])
        : [
            ?await openFile(acceptedTypeGroups: [_group(kind)]),
          ];
    return [for (final f in files) DocumentSource.file(f.path)];
  }

  @override
  Future<void> fetch(DocumentSource source, String path) => _guard(source, () => File(source.uri).copy(path));

  @override
  Future<void> store(DocumentSource source, String path) => _guard(source, () async {
    // Write beside the original and swap, so a crash can never leave half a file.
    final partial = '${source.uri}.paddlefish-saving';
    try {
      await File(path).copy(partial);
      await File(partial).rename(source.uri);
    } finally {
      final left = File(partial);
      if (left.existsSync()) await left.delete();
    }
  });

  static Future<void> _guard(DocumentSource source, Future<void> Function() body) async {
    try {
      await body();
    } on PathNotFoundException {
      throw FileAccessException('"${source.name}" has been moved or deleted.');
    } on FileSystemException {
      throw FileAccessException('"${source.name}" can\'t be reached. It may be open in another app or read-only.');
    }
  }

  @override
  Future<DocumentSource?> saveAs(String path, {required String name, FileKind kind = FileKind.pdf}) async {
    final place = await getSaveLocation(suggestedName: name, acceptedTypeGroups: [_group(kind)]);
    if (place == null) return null;
    var target = place.path;
    if (p.extension(target).isEmpty) target = '$target.${kind.extensions.first}';
    final source = DocumentSource.file(target);
    await store(source, path);
    return source;
  }

  @override
  Future<void> share(String path, {required String name, String mime = 'application/pdf'}) =>
      shareFile(path, name, mime);

  @override
  bool get canPrint => Platform.isWindows;

  @override
  Future<void> print(String path, {required String name}) async {
    final doc = await PdfDocument.openFile(path);
    try {
      final chosen = await _channel.invokeMapMethod<String, int>('choosePrinter', doc.pages.length);
      if (chosen == null) return;
      await printOnWindows(
        doc,
        PrintJob(
          dc: chosen['dc']!,
          name: name,
          width: chosen['width']!,
          height: chosen['height']!,
          dpiX: chosen['dpiX']!,
          dpiY: chosen['dpiY']!,
          from: chosen['from']!,
          to: chosen['to']!,
        ),
      );
    } on PlatformException catch (e) {
      throw FileAccessException(e.message ?? 'Printing failed.');
    } finally {
      await doc.dispose();
    }
  }
}
