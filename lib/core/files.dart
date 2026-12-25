/// Getting documents in and out of the app.
///
/// Android hands out content URIs and Windows hands out paths. The rest of the app only sees a [DocumentSource] and
/// ordinary files in our private folders.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show StringCharacters;
import 'package:path/path.dart' as p;
import 'package:pdfrx_engine/pdfrx_engine.dart' show PdfDocument;
import 'package:share_plus/share_plus.dart';

import '../engine/native.dart' show dropFile;
import '../engine/windows_print.dart';
import '../l10n/l10n.dart';

/// Where a document lives outside the app: a path, or a content URI on Android.
@immutable
class DocumentSource {
  const DocumentSource({required this.uri, required this.name, this.canWrite = false});

  DocumentSource.file(String path) : uri = path, name = p.basename(path), canWrite = true;

  /// A document that was just made here, and has no place of its own until it is saved.
  DocumentSource.fresh(this.name) : uri = 'new:${DateTime.now().microsecondsSinceEpoch}', canWrite = false;

  final String uri;
  final String name;

  /// Whether we can save back to the same place.
  final bool canWrite;

  bool get isContentUri => uri.startsWith('content://');
  bool get isNew => uri.startsWith('new:');

  /// The folder it is in, as people would call it. Null if that isn't known, such as for something in the cloud.
  String? get folder {
    if (isNew) return null;
    if (!isContentUri) return canWrite ? p.dirname(uri) : null;
    // Android calls it "primary:Documents/Bills/March.pdf".
    final id = Uri.decodeComponent(uri.split('/').last), at = id.indexOf(':');
    if (!uri.contains('com.android.externalstorage.documents') || at < 0) return null;
    final path = p.posix.dirname(id.substring(at + 1));
    return path == '.' ? l10n.mainStorage : path;
  }

  /// The name without its extension.
  String get title => p.basenameWithoutExtension(name);

  /// The name to send it on under. Some apps hand over a PDF without saying in its name that it is one.
  String get pdfName => name.toLowerCase().endsWith('.pdf') ? name : '$name.pdf';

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

/// A file of ours that is ready to go somewhere, under [name].
typedef NewFile = ({String name, String path});

enum FileKind {
  pdf('application/pdf', ['pdf']),
  pages('application/pdf|image/*', ['pdf', 'jpg', 'jpeg', 'png', 'webp', 'bmp', 'gif', 'tif', 'tiff']),
  image('image/*', ['jpg', 'jpeg', 'png', 'webp', 'bmp', 'gif', 'tif', 'tiff']),
  jpeg('image/jpeg', ['jpg']),
  png('image/png', ['png']),
  text('text/plain', ['txt']);

  const FileKind(this.mime, this.extensions);

  /// Kinds of content, with a bar between them if there are more.
  final String mime;

  String get label => switch (this) {
    pdf => l10n.pdf,
    pages => l10n.pdfsAndPictures,
    image => l10n.images,
    jpeg => l10n.jpegPicture,
    png => l10n.pngPicture,
    text => l10n.text,
  };
  final List<String> extensions;
}

/// What the system's side of the app can run into. It only knows the names; the words are ours, in every language.
enum SystemProblem {
  notStored,
  readOnlyPlace,
  noRename,
  readOnlyFolder,
  noAccess,
  gone,
  expired,
  full,
  fileFailed,
  noFile,
  noPrinting,
  noPrinter,
  noCamera,
  noPicker,
  noScanner,
  readerFull,
  pageUnread,
  noTextReader;

  /// The words for the problem called [name]. Null if there is none.
  static String? said(String? name) => values.asNameMap()[name]?._words;

  String get _words => switch (this) {
    notStored => l10n.notStored,
    readOnlyPlace => l10n.readOnlyPlace,
    noRename => l10n.noRename,
    readOnlyFolder => l10n.readOnlyFolder,
    noAccess => l10n.noAccess,
    gone => l10n.gone,
    expired => l10n.expired,
    full => l10n.notEnoughStorage,
    fileFailed => l10n.fileFailed,
    noFile => l10n.noFile,
    noPrinting => l10n.noPrinting,
    noPrinter => l10n.noPrinter,
    noCamera => l10n.noCamera,
    noPicker => l10n.noPicker,
    noScanner => l10n.noScanner,
    readerFull => l10n.notEnoughMemoryReadPage,
    pageUnread => l10n.theTextPageCouldNot,
    noTextReader => l10n.noTextReader,
  };
}

class FileAccessException implements Exception {
  const FileAccessException(this.message);

  /// What the system's side of the app ran into, or [otherwise] if it isn't a [SystemProblem]: when our own code there
  /// breaks, Flutter passes on what the language has to say about it.
  FileAccessException.from(PlatformException e, {String? otherwise})
    : message = SystemProblem.said(e.message) ?? otherwise ?? l10n.errorTryAgain;

  final String message;
  @override
  String toString() => message;
}

/// Google's scanner isn't there on this device, or not ready.
class NoScanner extends FileAccessException {
  const NoScanner(super.message);
}

extension Fullness on FileSystemException {
  /// Whether there was no space left, as Android puts it or as Windows does.
  bool get isFull => const [28, 112].contains(osError?.errorCode);
}

abstract class Files {
  /// What to say when [Fullness.isFull]. The system's side of the app says the same.
  static String get noSpace => l10n.notEnoughStorage;

  static Files create() => Platform.isAndroid ? AndroidFiles() : DesktopFiles();

  /// Documents handed to us by the system: "Open with", the share sheet, a double click. Or a [FileAccessException] for
  /// one that couldn't be taken in.
  Stream<List<DocumentSource>> get incoming;

  /// Documents the app was launched with.
  Future<List<DocumentSource>> launchedWith();

  Future<List<DocumentSource>> pick(FileKind kind, {bool many = false});

  /// Whether paper can be scanned with a camera.
  bool get canScan => false;

  /// Lets the user scan paper. The pages arrive as pictures in [folder], named in their order. Empty if they back out.
  /// Throws [NoScanner] if there is nothing to scan with.
  /// Android may close the app to make room for the camera. Then they are there when it starts again.
  Future<List<String>> scan(String folder) async => const [];

  /// Whether there is a camera to take photos with.
  bool get canTakePhotos => false;

  /// Lets the user take a photo with the camera app. It is then at [path]. False if they back out.
  /// Android may close the app to make room for the camera. The photo is there when it starts again.
  Future<bool> takePhoto(String path) async => false;

  /// Copies the document to [path], which must be inside the app's own folders.
  Future<void> fetch(DocumentSource source, String path);

  /// Replaces the original with the file at [path].
  Future<void> store(DocumentSource source, String path);

  /// Gives the document another name, in the place where it is.
  Future<DocumentSource> rename(DocumentSource source, String name);

  /// What a file can't have in its name, here or on another system.
  static final _refused = RegExp(r'[\\/:*?"<>|\x00-\x1F]');

  /// [text] without what a file can't have in its name.
  static String cleanName(String text) => text.replaceAll(_refused, ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

  /// What is wrong with [name] for a file, if anything.
  static String? checkName(String name) => name.trim().isEmpty
      ? l10n.enterAName
      : name.contains(_refused)
      ? l10n.aNameCannotContainAny
      : null;

  /// Differs from before once another window or app has changed [source]. Null if we can't tell.
  String? stampOf(DocumentSource source) => null;

  /// Asks where to save, then writes the file at [path] there. Null if the user backs out.
  Future<DocumentSource?> saveAs(String path, {required String name, FileKind kind = FileKind.pdf});

  /// Asks for a folder, then writes [files] there without replacing anything. Returns the folder's name, or null if the
  /// user backs out.
  Future<String?> saveAll(List<NewFile> files, {required FileKind kind});

  Future<void> share(List<NewFile> files, {FileKind kind = FileKind.pdf}) async {
    final unavailable = FileAccessException(l10n.sharingNotAvailableDevice);
    final named = await _underTheirNames(files);
    try {
      final result = await SharePlus.instance.share(
        ShareParams(files: [for (final path in named) XFile(path, mimeType: kind.mime)]),
      );
      if (result.status == ShareResultStatus.unavailable) throw unavailable;
    } on UnimplementedError {
      // Windows can do this since 2018.
      throw unavailable;
    }
  }

  /// Copies [files] to where each is called by its name. The other app gets to see what a file is called on disk, which
  /// for ours is a number.
  static Future<List<String>> _underTheirNames(List<NewFile> files) async {
    final folder = await Directory(p.dirname(files.first.path)).createTemp('shared');
    final paths = <String>[];
    for (final (:name, :path) in files) {
      final to = freePath(folder.path, _fitting(name));
      await File(path).copy(to);
      paths.add(to);
    }
    return paths;
  }

  /// [name] in no more than the 255 bytes a file name can have, which are few letters in many scripts.
  static String _fitting(String name) {
    final extension = p.extension(name);
    var letters = p.basenameWithoutExtension(cleanName(name)).characters;
    while (utf8.encode(letters.string).length > 200) {
      letters = letters.skipLast(1);
    }
    return '${letters.string.trimRight()}$extension';
  }

  /// Where [name] can go in [folder]: "Page 1.jpg", or "Page 1 (2).jpg" if that is taken.
  static String freePath(String folder, String name) {
    final title = p.basenameWithoutExtension(name), extension = p.extension(name);
    var path = p.join(folder, name);
    for (var n = 2; FileSystemEntity.typeSync(path) != FileSystemEntityType.notFound; n++) {
      path = p.join(folder, '$title ($n)$extension');
    }
    return path;
  }

  bool get canPrint;
  Future<void> print(String path, {required String name, required int page});
}

class AndroidFiles extends Files {
  AndroidFiles() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'incoming') _incoming.add(_sources(call.arguments));
      if (call.method == 'refused') {
        _incoming.addError(FileAccessException(SystemProblem.said(call.arguments as String) ?? l10n.errorTryAgain));
      }
    });
  }

  static const _channel = MethodChannel('app.paddlefish/files');
  // Holds on to what arrives before the app is ready to hear of it.
  final _incoming = StreamController<List<DocumentSource>>();

  static List<DocumentSource> _sources(Object? raw) => [
    for (final m in (raw as List? ?? const [])) ?DocumentSource.fromJson((m as Map).cast<String, Object?>()),
  ];

  Future<T?> _call<T>(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on PlatformException catch (e) {
      throw e.code == 'scan' ? NoScanner(l10n.noScanner) : FileAccessException.from(e);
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
  bool get canTakePhotos => true;

  @override
  Future<bool> takePhoto(String path) async => (await _call<List<Object?>>('photo', path) ?? const []).isNotEmpty;

  @override
  Future<List<String>> scan(String folder) async => (await _call<List<Object?>>('scan', folder) ?? const []).cast();

  @override
  Future<void> fetch(DocumentSource source, String path) => _call<void>('fetch', {'uri': source.uri, 'path': path});

  /// Android can only write over what is there. So we keep that at hand meanwhile, and put it back if writing stops
  /// halfway.
  @override
  Future<void> store(DocumentSource source, String path) async {
    Future<void> write(String path) => _call<void>('store', {'uri': source.uri, 'path': path});
    final kept = '$path.kept';
    var isKept = true;
    try {
      try {
        await fetch(source, kept);
      } on FileAccessException catch (e) {
        // Without room for it there is hardly any for the new one. Otherwise there is nothing left to keep.
        if (e.message == Files.noSpace) rethrow;
        isKept = false;
      }
      try {
        await write(path);
      } catch (_) {
        if (isKept) await write(kept).onError<FileAccessException>((e, _) => debugPrint('Not put back: $e'));
        rethrow;
      }
    } finally {
      dropFile(kept);
    }
  }

  @override
  Future<DocumentSource> rename(DocumentSource source, String name) async =>
      _sources(await _call<Object>('rename', {'uri': source.uri, 'name': name})).single;

  @override
  Future<DocumentSource?> saveAs(String path, {required String name, FileKind kind = FileKind.pdf}) async =>
      _sources(await _call<Object>('saveAs', {'path': path, 'name': name, 'mime': kind.mime})).firstOrNull;

  @override
  Future<String?> saveAll(List<NewFile> files, {required FileKind kind}) async =>
      (await _call<List<Object?>>('saveAll', {
            'paths': [for (final f in files) f.path],
            'names': [for (final f in files) f.name],
            'mime': kind.mime,
          }))?.firstOrNull
          as String?;

  @override
  bool get canPrint => true;

  @override
  Future<void> print(String path, {required String name, required int page}) =>
      _call<void>('print', {'path': path, 'name': name, 'failed': l10n.notSentToPrinter});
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
  final _incoming = StreamController<List<DocumentSource>>();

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
  Future<void> fetch(DocumentSource source, String path) => _guard(source, () async {
    try {
      await File(source.uri).copy(path);
    } catch (_) {
      dropFile(path);
      rethrow;
    }
  });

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

  @override
  Future<DocumentSource> rename(DocumentSource source, String name) async {
    final to = p.join(p.dirname(source.uri), name);
    // Only the size of its letters may differ, which on Windows is still the same file.
    if (to.toLowerCase() != source.uri.toLowerCase() && File(to).existsSync()) {
      throw FileAccessException(l10n.nameTaken(name));
    }
    await _guard(source, () => File(source.uri).rename(to));
    return DocumentSource.file(to);
  }

  static Future<void> _guard(DocumentSource source, Future<void> Function() body) async {
    try {
      await body();
    } on PathNotFoundException {
      throw FileAccessException(l10n.fileGone(source.name));
    } on FileSystemException catch (e) {
      throw FileAccessException(e.isFull ? Files.noSpace : l10n.fileLocked(source.name));
    }
  }

  @override
  Future<DocumentSource?> saveAs(String path, {required String name, FileKind kind = FileKind.pdf}) async {
    final place = await getSaveLocation(suggestedName: name, acceptedTypeGroups: [_group(kind)]);
    if (place == null) return null;
    final source = DocumentSource.file(withExtension(place.path, kind));
    await store(source, path);
    return source;
  }

  /// [path] as a name for a file of this [kind], as people may type "Report" or "Report v1.2". Windows hasn't asked then
  /// whether to replace what has that name already.
  static String withExtension(String path, FileKind kind) {
    final extension = p.extension(path).toLowerCase().replaceFirst('.', '');
    if (kind.extensions.contains(extension) || kind.mime.endsWith('/$extension')) return path;
    return Files.freePath(p.dirname(path), '${p.basename(path)}.${kind.extensions.first}');
  }

  @override
  String? stampOf(DocumentSource source) {
    final now = File(source.uri).statSync();
    return now.type == FileSystemEntityType.file ? '${now.size}, ${now.modified}' : null;
  }

  @override
  Future<String?> saveAll(List<NewFile> files, {required FileKind kind}) async {
    final folder = await getDirectoryPath();
    if (folder == null) return null;
    for (final file in files) {
      await store(DocumentSource.file(Files.freePath(folder, file.name)), file.path);
    }
    return p.basename(folder);
  }

  @override
  bool get canPrint => Platform.isWindows;

  @override
  Future<void> print(String path, {required String name, required int page}) async {
    final doc = await PdfDocument.openFile(path);
    try {
      final chosen = await _channel.invokeMapMethod<String, int>('choosePrinter', [doc.pages.length, page]);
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
      throw FileAccessException.from(e, otherwise: l10n.printingFailed);
    } finally {
      await doc.dispose();
    }
  }
}
