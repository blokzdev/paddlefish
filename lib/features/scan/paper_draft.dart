import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../core/folders.dart';
import '../../engine/native.dart' show dropFile;
import '../../engine/paper.dart';

/// A photo of paper, and what is to become of it.
class Sheet {
  Sheet(this.photo, {this.name});
  final String photo;

  /// What the picture is called that this is a copy of. Null if it comes from the camera, and is nowhere else.
  final String? name;

  /// Where the paper is. Null until the photo was looked at.
  Corners? corners;

  /// Where the paper seemed to be, if anywhere.
  Corners? found;

  /// Whether that was certain, or the user has said where the paper is.
  bool isSettled = false;
  bool isClean = true;

  /// Quarter turns to the right.
  int turns = 0;

  /// The flat page as a picture, not turned yet. Null while it is being made.
  String? page;
  bool isBlurred = false;
}

/// Photos of paper that there is no PDF of yet. They are in a folder of their own, next to a note of what was done with
/// them. So the work goes on where it was after the app was closed.
class PaperDraft {
  PaperDraft(Folders folders) : _folder = folders.photoFolder();

  PaperDraft._read(this._folder) {
    final photos = {
      for (final file in Directory(_folder).listSync().whereType<File>())
        if (p.extension(file.path) == '.jpg') p.basename(file.path),
    };
    _count = photos.fold(0, (most, name) => max(most, (int.tryParse(p.basenameWithoutExtension(name)) ?? 0) + 1));
    try {
      final note = jsonDecode(File(_note).readAsStringSync()) as Map;
      _removed.addAll((note['removed'] as List).cast());
      for (final it in (note['sheets'] as List).cast<Map>()) {
        if (!photos.remove(it['photo'])) continue;
        sheets.add(
          Sheet(p.join(_folder, it['photo'] as String), name: it['name'] as String?)
            ..corners = _corners(it['corners'])
            ..found = _corners(it['found'])
            ..isSettled = it['isSettled'] as bool
            ..isClean = it['isClean'] as bool
            ..turns = it['turns'] as int,
        );
      }
    } on Object catch (e) {
      // The photos matter more than the note.
      debugPrint('$e');
    }
    // One that was being taken when the app was closed.
    for (final name in photos.difference(_removed).toList()..sort()) {
      sheets.add(Sheet(p.join(_folder, name)));
    }
  }

  /// Those that were left when the app was closed. Not those of another window.
  static List<PaperDraft> left(Folders folders) {
    final drafts = [
      for (final folder in Directory(folders.photos).listSync().whereType<Directory>())
        if (!folders.isOpen(p.basename(folder.path).split('-').first)) PaperDraft._read(folder.path),
    ]..sort((a, b) => a._folder.compareTo(b._folder));
    drafts.where((d) => d.sheets.isEmpty).forEach((d) => d.drop());
    return drafts.where((d) => d.sheets.isNotEmpty).toList();
  }

  final String _folder;
  String get _note => p.join(_folder, 'pages.json');
  int _count = 0;

  /// In the order of the pages.
  final sheets = <Sheet>[];

  /// The names of photos that aren't wanted any more. They stay for as long as they can be brought back.
  final _removed = <String>{};

  /// Where the next photo goes.
  String photoFile() {
    Directory(_folder).createSync(recursive: true);
    return p.join(_folder, '${'${_count++}'.padLeft(4, '0')}.jpg');
  }

  /// Makes [pages] all there is, in this order.
  void arrange(List<Sheet> pages) {
    String name(Sheet s) => p.basename(s.photo);
    _removed
      ..addAll(sheets.map(name))
      ..removeAll(pages.map(name));
    sheets
      ..clear()
      ..addAll(pages);
  }

  /// Writes down how things are. To be called after every change.
  void keep() {
    if (!Directory(_folder).existsSync()) return;
    final note = {
      'sheets': [
        for (final s in sheets)
          {
            'photo': p.basename(s.photo),
            'name': s.name,
            'corners': _points(s.corners),
            'found': _points(s.found),
            'isSettled': s.isSettled,
            'isClean': s.isClean,
            'turns': s.turns,
          },
      ],
      'removed': [..._removed],
    };
    try {
      (File('$_note.part')..writeAsStringSync(jsonEncode(note), flush: true)).renameSync(_note);
    } on FileSystemException catch (e) {
      // This is only for the case that the app is closed. What is on the screen doesn't depend on it.
      debugPrint('$e');
    }
  }

  /// Once there is a PDF, or they were thrown away.
  void drop() {
    final folder = Directory(_folder);
    if (!folder.existsSync()) return;
    folder.listSync().whereType<File>().forEach((file) => dropFile(file.path));
    try {
      folder.deleteSync();
    } on FileSystemException catch (e) {
      debugPrint('$e');
    }
  }

  static List<List<double>>? _points(Corners? corners) => corners == null
      ? null
      : [
          for (final c in corners) [c.x, c.y],
        ];

  static Corners? _corners(Object? points) => switch (points) {
    final List<Object?> all when all.length == 4 => [
      for (final at in all.cast<List<Object?>>()) Point((at[0]! as num).toDouble(), (at[1]! as num).toDouble()),
    ],
    _ => null,
  };
}
