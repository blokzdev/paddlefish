import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../engine/fonts.dart';
import '../engine/native.dart' show dropFile;

/// The app's private folders.
class Folders {
  Folders(this.data, this.temp) {
    for (final d in [data, covers, recovery, signatures, scans, photos, work]) {
      Directory(d).createSync(recursive: true);
    }
    _claim = File(p.join(work, _claimed)).openSync(mode: FileMode.write)..lockSync();
  }

  static Future<Folders> locate() async {
    final data = await getApplicationSupportDirectory(), temp = await getTemporaryDirectory();
    return Folders(data.path, p.join(temp.path, 'paddlefish'));
  }

  final String data, temp;

  String get covers => p.join(data, 'covers');
  String get recovery => p.join(data, 'recovery');
  String get signatures => p.join(data, 'signatures');

  /// Pages from the scanner, until there is a PDF of them.
  String get scans => p.join(data, 'scans');

  /// Photos of paper, until there is a PDF of them. Those that belong together have a folder, named after the run they were
  /// taken in.
  String get photos => p.join(data, 'photos');
  String photoFolder() => p.join(photos, '$run-${_count++}');

  /// Working copies and undo snapshots. Every run of the app has a folder of its own, as there may be several windows.
  late final work = p.join(temp, 'work', '${DateTime.now().microsecondsSinceEpoch}');

  /// Locked for as long as this run lasts. The system lets go of it however the app ends.
  // ignore: unused_field
  late final RandomAccessFile _claim;
  static const _claimed = 'claimed';

  /// What this run is known by to others.
  String get run => p.basename(work);

  /// Whether another window, known as [run], is still open.
  bool isOpen(String run) {
    // Opening our own claim would let go of it.
    if (run == this.run) return false;
    final claim = File(p.join(p.dirname(work), run, _claimed));
    if (!claim.existsSync()) return false;
    final file = claim.openSync(mode: FileMode.append);
    try {
      file.lockSync();
      return false;
    } on FileSystemException {
      return true;
    } finally {
      file.closeSync();
    }
  }

  var _count = 0;
  String workFile([String extension = 'pdf']) =>
      p.join(work, '${DateTime.now().microsecondsSinceEpoch}-${_count++}.$extension');

  /// Removes what earlier runs left behind. They can't do it themselves when the system ends them or a window is closed.
  Future<void> sweep() async {
    await for (final left in Directory(p.dirname(work)).list()) {
      try {
        if (p.basename(left.path) != run && !_isInUse(left)) await left.delete(recursive: true);
      } on FileSystemException {
        // In use after all. It will go next time.
      }
    }
    // Unsaved work that was being written when the app was ended. What was kept before that is still there.
    await for (final left in Directory(recovery).list()) {
      final of = p.basename(left.path).split('-').first;
      if (left.path.endsWith('.part') && of != run && !isOpen(of)) dropFile(left.path);
    }
  }

  bool _isInUse(FileSystemEntity left) {
    final claim = File(p.join(left.path, _claimed));
    if (!claim.existsSync()) return false;
    // Another window may be about to claim it.
    return DateTime.now().difference(claim.lastModifiedSync()) < const Duration(minutes: 1) ||
        isOpen(p.basename(left.path));
  }

  /// Unpacks the fonts used inside documents, which PDFium needs as files.
  Future<FontPaths> unpackFonts() async {
    final folder = p.join(data, 'fonts');
    for (final name in FontPaths.files) {
      final file = File(p.join(folder, name)), bytes = await rootBundle.load('assets/fonts/$name');
      if (!file.existsSync() || file.lengthSync() != bytes.lengthInBytes) {
        await file.create(recursive: true);
        await file.writeAsBytes(bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes));
      }
    }
    return FontPaths(folder);
  }
}
