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
class Library extends ChangeNotifier {
  Library(this._folders) {
    try {
      if (_file.existsSync()) {
        final json = jsonDecode(_file.readAsStringSync());
        if (json is List) {
          for (final item in json) {
            final e = LibraryEntry.fromJson(item);
            if (e != null) _entries[e.source.uri] = e;
          }
        }
      }
    } on FormatException {
      // A damaged list only costs the recents. Start again rather than refuse to launch.
      _entries.clear();
    }
  }

  static const _limit = 200;
  final Folders _folders;
  final _entries = <String, LibraryEntry>{};
  File get _file => File(p.join(_folders.data, 'library.json'));

  /// Most recent first.
  List<LibraryEntry> get entries => _entries.values.toList()..sort((a, b) => b.openedAt.compareTo(a.openedAt));

  LibraryEntry? find(DocumentSource source) => _entries[source.uri];
  File cover(LibraryEntry e) => File(p.join(_folders.covers, '${e.id}.png'));

  void put(LibraryEntry entry) {
    _entries[entry.source.uri] = entry;
    if (_entries.length > _limit) {
      final old = entries.where((e) => !e.starred).lastOrNull;
      if (old != null) _drop(old);
    }
    _save();
  }

  void update(DocumentSource source, LibraryEntry Function(LibraryEntry e) change) {
    final e = _entries[source.uri];
    if (e != null) put(change(e));
  }

  void remove(LibraryEntry entry) {
    _drop(entry);
    _save();
  }

  /// Keeps everything about [entry] when its document goes on as [to].
  void move(LibraryEntry entry, DocumentSource to) {
    final picture = cover(entry).existsSync() ? cover(entry).readAsBytesSync() : null, now = entry.copyWith(source: to);
    _drop(entry);
    _entries[to.uri] = now;
    if (picture != null) saveCover(now, picture);
    _save();
  }

  void clear() {
    entries.forEach(_drop);
    _save();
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

  void _save() {
    final partial = File('${_file.path}.part')..writeAsStringSync(jsonEncode([for (final e in entries) e.toJson()]));
    partial.renameSync(_file.path);
    notifyListeners();
  }
}
