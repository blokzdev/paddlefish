import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show FileImage;
import 'package:path/path.dart' as p;

import 'files.dart';
import 'folders.dart';

@immutable
class LibraryEntry {
  const LibraryEntry({
    required this.source,
    required this.openedAt,
    this.page = 1,
    this.down = 0,
    this.pageCount = 0,
    this.starred = false,
    this.bookmarks = const [],
    this.locked = false,
  });

  final DocumentSource source;
  final DateTime openedAt;

  /// Where the reader left off, 1-based.
  final int page;

  /// How far down that page, as a fraction of it.
  final double down;
  final int pageCount;
  final bool starred;
  final List<int> bookmarks;

  /// Needs a password, so we never keep a picture of it.
  final bool locked;

  String get id => sha1.convert(utf8.encode(source.uri)).toString();

  LibraryEntry copyWith({
    DocumentSource? source,
    DateTime? openedAt,
    int? page,
    double? down,
    int? pageCount,
    bool? starred,
    List<int>? bookmarks,
    bool? locked,
  }) => LibraryEntry(
    source: source ?? this.source,
    openedAt: openedAt ?? this.openedAt,
    page: page ?? this.page,
    down: down ?? this.down,
    pageCount: pageCount ?? this.pageCount,
    starred: starred ?? this.starred,
    bookmarks: bookmarks ?? this.bookmarks,
    locked: locked ?? this.locked,
  );

  Map<String, Object?> toJson() => {
    'source': source.toJson(),
    'opened': openedAt.millisecondsSinceEpoch,
    'page': page,
    'down': down,
    'pages': pageCount,
    'starred': starred,
    'bookmarks': bookmarks,
    'locked': locked,
  };

  static LibraryEntry? fromJson(Object? json) {
    if (json is! Map) return null;
    final source = DocumentSource.fromJson(json['source']);
    if (source == null) return null;
    return LibraryEntry(
      source: source,
      openedAt: DateTime.fromMillisecondsSinceEpoch(json['opened'] as int? ?? 0),
      page: json['page'] as int? ?? 1,
      down: (json['down'] as num? ?? 0).toDouble(),
      pageCount: json['pages'] as int? ?? 0,
      starred: json['starred'] == true,
      bookmarks: (json['bookmarks'] as List?)?.cast<int>() ?? const [],
      locked: json['locked'] == true,
    );
  }
}

/// Documents the user has opened. We remember where they are, never what is in them, apart from a small cover picture.
///
/// On a PC, every window is a run of the app with a list of its own, and all of them share one file. So a change is made
/// to what stands there now, or the window that saves last would undo what the others did.
class Library extends ChangeNotifier {
  Library(this._folders) {
    _alone(_read);
  }

  static const _limit = 200;
  final Folders _folders;
  final _entries = <String, LibraryEntry>{};
  File get _file => File(p.join(_folders.data, 'library.json'));

  /// Most recent first.
  List<LibraryEntry> get entries => _entries.values.toList()..sort((a, b) => b.openedAt.compareTo(a.openedAt));

  LibraryEntry? find(DocumentSource source) => _entries[source.uri];
  File cover(LibraryEntry e) => File(p.join(_folders.covers, '${e.id}.png'));

  void put(LibraryEntry entry) => _change(() {
    _entries[entry.source.uri] = entry;
    if (_entries.length > _limit) {
      final old = entries.where((e) => !e.starred).lastOrNull;
      if (old != null) _drop(old);
    }
  });

  void update(DocumentSource source, LibraryEntry Function(LibraryEntry e) change) =>
      _change(() => _entries.update(source.uri, change), onlyIf: () => _entries.containsKey(source.uri));

  void remove(LibraryEntry entry) => _change(() => _drop(entry));

  /// Keeps everything about [entry] when its document goes on as [to].
  void move(LibraryEntry entry, DocumentSource to) {
    final picture = cover(entry).existsSync() ? cover(entry).readAsBytesSync() : null;
    late LibraryEntry now;
    _change(() {
      now = (_entries[entry.source.uri] ?? entry).copyWith(source: to);
      _drop(entry);
      _entries[to.uri] = now;
    });
    if (picture != null) saveCover(now, picture);
  }

  void clear() => _change(() => entries.forEach(_drop));

  /// Takes in what other windows changed.
  void refresh() {
    _alone(_read);
    notifyListeners();
  }

  void _drop(LibraryEntry e) {
    _entries.remove(e.source.uri);
    final c = cover(e);
    if (c.existsSync()) c.deleteSync();
  }

  /// Copies we keep of documents other apps sent us once. Nothing else needs them after the entry has gone.
  Future<void> sweepReceived() async {
    final received = Directory(p.join(_folders.data, 'received'));
    if (!received.existsSync()) return;
    final wanted = {for (final e in _entries.values) p.dirname(e.source.uri)};
    final cutoff = DateTime.now().subtract(const Duration(days: 1));
    await for (final d in received.list()) {
      if (!wanted.contains(d.path) && (await d.stat()).modified.isBefore(cutoff)) await d.delete(recursive: true);
    }
  }

  void saveCover(LibraryEntry e, Uint8List png) {
    final file = cover(e)..writeAsBytesSync(png);
    // Pictures already shown are kept by name, and this one has a new look under its old name.
    unawaited(FileImage(file).evict());
    notifyListeners();
  }

  void _change(void Function() change, {bool Function()? onlyIf}) {
    var isChanged = false;
    _alone(() {
      _read();
      if (onlyIf != null && !onlyIf()) return;
      change();
      isChanged = true;
      final partial = File('${_file.path}.part')..writeAsStringSync(jsonEncode([for (final e in entries) e.toJson()]));
      partial.renameSync(_file.path);
    });
    if (isChanged) notifyListeners();
  }

  void _read() {
    if (!_file.existsSync()) return;
    try {
      final json = jsonDecode(utf8.decode(_file.readAsBytesSync(), allowMalformed: true));
      final all = [
        if (json is List)
          for (final item in json) ?LibraryEntry.fromJson(item),
      ];
      _entries
        ..clear()
        ..addAll({for (final e in all) e.source.uri: e});
    } on FormatException {
      // A damaged list only costs the recents. Go on without it rather than refuse to launch.
    }
  }

  /// Does [work] while no other window can read or change the list.
  void _alone(void Function() work) {
    final lock = File('${_file.path}.lock').openSync(mode: FileMode.append);
    try {
      lock.lockSync(FileLock.blockingExclusive);
      work();
    } finally {
      lock.closeSync();
    }
  }
}
