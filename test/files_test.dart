import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paddlefish/core/files.dart';
import 'package:paddlefish/core/text_reader.dart';
import 'package:paddlefish/engine/engine.dart' show ScanPicture;
import 'package:paddlefish/ui/feedback.dart';
import 'package:path/path.dart' as p;

/// What the app makes of answers from the system's side, which no other test hears from.
void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const files = MethodChannel('app.paddlefish/files'), reader = MethodChannel('app.paddlefish/reader');
  const java =
      "Attempt to invoke virtual method 'java.lang.Class java.lang.Object.getClass()' on a null object reference";

  void answer(MethodChannel channel, Future<Object?> Function() reply) {
    messenger.setMockMethodCallHandler(channel, (_) => reply());
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  }

  Future<String> said(Future<Object?> Function() work) => work().then((_) => 'nothing', onError: explain);

  Future<Object?> read() => const TextReader().read(ScanPicture(1, Uint8List(4), 2, 2, 0));

  test('what our own code says reaches the reader', () async {
    answer(files, () => throw PlatformException(code: 'file', message: 'gone'));
    answer(reader, () => throw PlatformException(code: 'reader', message: 'readerFull'));
    expect(await said(() => AndroidFiles().pick(FileKind.pdf)), 'This file was moved or deleted.');
    expect(await said(read), 'Not enough memory to read this page.');
  });

  test('every problem that the system may name has words', () {
    final native = [
      for (final folder in ['android/app/src/main/kotlin', 'windows/runner'])
        for (final file in Directory(folder).listSync(recursive: true).whereType<File>())
          if (file.path.endsWith('.kt') || file.path.endsWith('.cpp')) file.readAsStringSync(),
    ].join();
    for (final problem in SystemProblem.values) {
      expect(native, contains('"${problem.name}"'), reason: 'or nothing ever says it');
      expect(SystemProblem.said(problem.name), endsWith('.'));
    }
    final named = RegExp(r'(?:Problem\(|error\("\w+", |Error\("\w+", |fail\(next, "\w+", )"(\w+)"').allMatches(native);
    expect(named.map((m) => m[1]).toSet().difference(SystemProblem.values.asNameMap().keys.toSet()), isEmpty);
    expect(named, isNotEmpty);
  });

  test('what is written over on Android comes back if that stops halfway', () async {
    final folder = Directory.systemTemp.createTempSync('store');
    addTearDown(() => folder.deleteSync(recursive: true));
    final theirs = File('${folder.path}/theirs.pdf')..writeAsStringSync('as it was');
    final ours = File('${folder.path}/ours.pdf')..writeAsStringSync('as it is now');
    final source = DocumentSource.file(theirs.path);
    var room = true, roomToKeep = true;
    messenger.setMockMethodCallHandler(files, (call) async {
      final path = (call.arguments as Map)['path'] as String;
      switch (call.method) {
        case 'fetch' when !theirs.existsSync():
          throw PlatformException(code: 'file', message: 'gone');
        case 'fetch' when !roomToKeep:
          throw PlatformException(code: 'file', message: 'full');
        case 'fetch':
          theirs.copySync(path);
        case 'store' when path == ours.path && !room:
          theirs.writeAsStringSync('as it');
          throw PlatformException(code: 'file', message: 'full');
        case 'store':
          File(path).copySync(theirs.path);
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(files, null));

    room = false;
    expect(await said(() => AndroidFiles().store(source, ours.path)), Files.noSpace);
    expect(theirs.readAsStringSync(), 'as it was');
    room = true;
    roomToKeep = false;
    expect(await said(() => AndroidFiles().store(source, ours.path)), Files.noSpace);
    expect(theirs.readAsStringSync(), 'as it was');
    roomToKeep = true;
    await AndroidFiles().store(source, ours.path);
    expect(theirs.readAsStringSync(), 'as it is now');
    theirs.deleteSync();
    await AndroidFiles().store(source, ours.path);
    expect(theirs.readAsStringSync(), 'as it is now', reason: 'deleted meanwhile, so there is nothing to keep');
    expect(folder.listSync(), hasLength(2), reason: 'nothing else stays');
  });

  test('what a programming language says does not', () async {
    // Flutter answers like this when our code on Android breaks.
    answer(files, () => throw PlatformException(code: 'error', message: java));
    answer(reader, () => throw PlatformException(code: 'error', message: java));
    expect(await said(() => AndroidFiles().scan('/tmp')), 'An error occurred. Try again.');
    expect(await said(read), 'The text on this page could not be read.');
  });

  test('what is shared arrives under its own name', () async {
    const sheet = MethodChannel('dev.fluttercommunity.plus/share');
    late List<String> paths;
    messenger.setMockMethodCallHandler(sheet, (call) async {
      paths = ((call.arguments as Map)['paths'] as List).cast();
      return 'some.app';
    });
    addTearDown(() => messenger.setMockMethodCallHandler(sheet, null));
    final folder = Directory.systemTemp.createTempSync('share');
    NewFile file(String name) =>
        (name: name, path: (File('${folder.path}/${name.hashCode}-1.pdf')..writeAsStringSync(name)).path);

    // As Hindi: 3 bytes a letter, and far more than a file name can have.
    final long = 'किराया ' * 30;
    await AndroidFiles().share([file('Lease.pdf'), file('A/B: 2.pdf'), file('$long.pdf')]);
    expect(paths.map(p.basename).take(2), ['Lease.pdf', 'A B 2.pdf']);
    expect(p.basename(paths.last), allOf(startsWith('किराया किराया'), endsWith('.pdf')));
    expect(utf8.encode(p.basename(paths.last)).length, lessThan(220));
    expect(File(paths.first).readAsStringSync(), 'Lease.pdf');

    // Two of the same name stay two.
    await AndroidFiles().share([file('Page.pdf'), file('Page.pdf')]);
    expect(paths.map(p.basename), ['Page.pdf', 'Page (2).pdf']);
  });

  test('a saved file says of what kind it is, whatever name was typed, and replaces nothing unasked', () {
    final folder = Directory.systemTemp.createTempSync('names').path;
    String named(String name, [FileKind kind = FileKind.pdf]) =>
        p.basename(DesktopFiles.withExtension(p.join(folder, name), kind));
    expect(['Report', 'Report v1.2', 'Report.PDF'].map(named), ['Report.pdf', 'Report v1.2.pdf', 'Report.PDF']);
    expect([named('a.jpeg', FileKind.jpeg), named('a', FileKind.jpeg)], ['a.jpeg', 'a.jpg']);
    File(p.join(folder, 'Report v1.2.pdf')).createSync();
    // Asked about by the system in one case, and not in the other.
    expect(['Report v1.2.pdf', 'Report v1.2'].map(named), ['Report v1.2.pdf', 'Report v1.2 (2).pdf']);
  });

  test('a document that another app may not hand over is reported', () async {
    final android = AndroidFiles();
    final heard = expectLater(
      android.incoming,
      emitsInOrder([
        [const DocumentSource(uri: 'content://a/1', name: 'Bill.pdf')],
        emitsError(isA<FileAccessException>().having((e) => e.message, 'message', startsWith('Permission'))),
      ]),
    );
    Future<void> call(String method, Object arguments) => messenger.handlePlatformMessage(
      files.name,
      files.codec.encodeMethodCall(MethodCall(method, arguments)),
      (_) {},
    );
    await call('incoming', [
      {'uri': 'content://a/1', 'name': 'Bill.pdf', 'write': false},
    ]);
    await call('refused', 'expired');
    await heard;
  });
}
