import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paddlefish/core/files.dart';
import 'package:paddlefish/core/folders.dart';
import 'package:paddlefish/features/document/session.dart';

void main() {
  test('what an earlier run left behind goes, and what another window is using stays', () async {
    final root = Directory.systemTemp.createTempSync('folders');
    addTearDown(() => root.deleteSync(recursive: true));
    final folders = Folders('${root.path}/data', '${root.path}/temp'), all = Directory(folders.work).parent;
    final mine = File(folders.workFile())..writeAsStringSync('mine');

    /// A run that began [age] ago, with a document open.
    (File claim, File document) run(String name, Duration age) {
      final folder = Directory('${all.path}/$name')..createSync();
      final claim = File('${folder.path}/claimed')..writeAsStringSync('');
      claim.setLastModifiedSync(DateTime.now().subtract(age));
      return (claim, File('${folder.path}/1.pdf')..writeAsStringSync('theirs'));
    }

    final (_, ended) = run('ended', const Duration(minutes: 5));
    final (_, starting) = run('starting', const Duration(seconds: 1));
    final (claim, open) = run('open', const Duration(hours: 30));
    final loose = File('${all.path}/from-an-older-version.pdf')..writeAsStringSync('old');

    // Unsaved work of both.
    for (final name in ['ended', 'open']) {
      File('${folders.recovery}/$name-1.pdf').writeAsStringSync('');
      File('${folders.recovery}/$name-1.json').writeAsStringSync(jsonEncode(DocumentSource.file(name).toJson()));
    }
    // Cut off while they were being written. The second is still at it.
    final cut = File('${folders.recovery}/ended-2.pdf.part')..writeAsStringSync('');
    final writing = File('${folders.recovery}/open-2.pdf.part')..writeAsStringSync('');
    List<String> offered() => [for (final r in RecoveredDocument.all(folders)) r.source.uri]..sort();

    // A lock only keeps other programs out, so it takes another program to hold one.
    final other = await Process.start('python3', [
      '-c',
      'import fcntl, sys; f = open(sys.argv[1], "r+"); fcntl.lockf(f, fcntl.LOCK_EX); print("held", flush=True); input()',
      claim.path,
    ]);
    // Listened to until it ends: a program that can't get rid of what it says ends early, and lets go of the lock.
    final isHeld = Completer<void>();
    other.stdout.listen((_) => isHeld.isCompleted ? null : isHeld.complete());
    await isHeld.future;
    expect(offered(), ['ended']);
    await folders.sweep();
    expect(mine.existsSync(), isTrue);
    expect(open.existsSync(), isTrue);
    expect(starting.existsSync(), isTrue);
    expect(ended.parent.existsSync(), isFalse);
    expect(loose.existsSync(), isFalse);
    expect((cut.existsSync(), writing.existsSync()), (false, true));
    expect(offered(), ['ended'], reason: 'unsaved work stays until someone decides');

    other.stdin.writeln();
    await other.exitCode;
    expect(offered(), ['ended', 'open']);
    await folders.sweep();
    expect(open.parent.existsSync(), isFalse);
    expect(writing.existsSync(), isFalse);
    expect(mine.existsSync(), isTrue);
  });
}
