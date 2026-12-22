import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../engine/fonts.dart';

/// The app's private folders.
class Folders {
  Folders(this.data, this.temp) {
    for (final d in [data, covers, recovery, signatures, work]) {
      Directory(d).createSync(recursive: true);
    }
  }

  static Future<Folders> locate() async {
    final data = await getApplicationSupportDirectory(), temp = await getTemporaryDirectory();
    return Folders(data.path, p.join(temp.path, 'paddlefish'));
  }

  final String data, temp;

  String get covers => p.join(data, 'covers');
  String get recovery => p.join(data, 'recovery');
  String get signatures => p.join(data, 'signatures');

  /// Working copies and undo snapshots. Emptied at start-up.
  String get work => p.join(temp, 'work');

  var _count = 0;
  String workFile([String extension = 'pdf']) =>
      p.join(work, '${DateTime.now().microsecondsSinceEpoch}-${_count++}.$extension');

  /// Leftovers from earlier runs. Another window may be using recent ones, so only old files go.
  Future<void> sweep() async {
    final cutoff = DateTime.now().subtract(const Duration(days: 1));
    await for (final f in Directory(work).list()) {
      try {
        if ((await f.stat()).modified.isBefore(cutoff)) await f.delete(recursive: true);
      } on FileSystemException {
        // In use. It will go next time.
      }
    }
  }

  /// Unpacks the fonts used inside documents, which PDFium needs as files.
  Future<FontPaths> unpackFonts() async {
    Future<String> unpack(String name) async {
      final file = File(p.join(data, 'fonts', name));
      final bytes = await rootBundle.load('assets/fonts/$name');
      if (!file.existsSync() || file.lengthSync() != bytes.lengthInBytes) {
        await file.create(recursive: true);
        await file.writeAsBytes(bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes));
      }
      return file.path;
    }

    return FontPaths(
      sans: await unpack('NotoSans-Regular.ttf'),
      serif: await unpack('NotoSerif-Regular.ttf'),
      hand: await unpack('Caveat-Medium.ttf'),
    );
  }
}
