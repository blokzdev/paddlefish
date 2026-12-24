import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paddlefish/core/files.dart';
import 'package:paddlefish/core/folders.dart';
import 'package:paddlefish/core/library.dart';

void main() {
  late Folders folders;
  setUp(() {
    final root = Directory.systemTemp.createTempSync('library');
    addTearDown(() => root.deleteSync(recursive: true));
    folders = Folders('${root.path}/data', '${root.path}/temp');
  });
  LibraryEntry entry(String name) => LibraryEntry(source: DocumentSource.file('/$name.pdf'), openedAt: DateTime.now());

  test('two windows leave each other\'s documents and bookmarks alone', () {
    final one = Library(folders), other = Library(folders), a = entry('a'), b = entry('b');
    one.put(a);
    other.put(b);
    one.update(a.source, (e) => e.copyWith(bookmarks: [2, 5]));
    other.update(b.source, (e) => e.copyWith(page: 3));
    other.update(a.source, (e) => e.copyWith(starred: true));

    final later = Library(folders);
    expect(later.entries, hasLength(2));
    expect(later.find(b.source)!.page, 3);
    expect(later.find(a.source)!.bookmarks, [2, 5]);
    expect(later.find(a.source)!.starred, isTrue);

    // What one takes off the list doesn't come back through the other.
    one.remove(b);
    other.update(b.source, (e) => e.copyWith(page: 4));
    expect(Library(folders).entries.single.source, a.source);
    one.refresh();
    expect(one.find(a.source)!.starred, isTrue);
  });

  test('a damaged list doesn\'t keep the app from starting', () {
    for (final damage in [
      <int>[],
      [0, 0, 0],
      [0x5b, 0xff, 0xfe],
      '{"a": 1}'.codeUnits,
      '[1, {}]'.codeUnits,
    ]) {
      File('${folders.data}/library.json').writeAsBytesSync(damage);
      final library = Library(folders);
      expect(library.entries, isEmpty);
      library.put(entry('a'));
      expect(Library(folders).entries, hasLength(1));
    }
  });
}
