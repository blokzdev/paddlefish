import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paddlefish/core/files.dart';
import 'package:paddlefish/features/document/document_page.dart';
import 'package:paddlefish/features/pages/organize_page.dart';
import 'package:paddlefish/features/viewer/reader_page.dart';
import 'package:paddlefish/features/viewer/viewer_model.dart';
import 'package:paddlefish/features/viewer/viewer_screen.dart';

import 'screens/stage.dart';

/// Opens a folder of real PDFs in the app, one after the other, and visits every part of it with each. Prints whatever goes
/// wrong. Three at a time share the work with `PART` and `OF`, and `WIDE=1` does it on a desktop.
///
///     CORPUS=~/pdfs flutter test test/corpus_app_test.dart
void main() {
  LiveTestWidgetsFlutterBinding().framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  final env = Platform.environment, folder = env['CORPUS'];

  testWidgets('shows real documents without a slip', skip: folder == null, timeout: const Timeout(Duration(hours: 1)), (
    tester,
  ) async {
    final stage = await Stage.open(tester, size: env['WIDE'] == null ? phone : desktop);
    final files = [
      for (final f in Directory(folder!).listSync(recursive: true).whereType<File>())
        if (f.path.toLowerCase().endsWith('.pdf')) f.path,
    ]..sort();
    final part = int.parse(env['PART'] ?? '0'), of = int.parse(env['OF'] ?? '1');
    final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
    var doing = '', shown = 0, failed = 0;
    final onError = FlutterError.onError, print = debugPrint;
    FlutterError.onError = (d) {
      failed++;
      stdout.writeln('  ERROR|$doing: ${d.exceptionAsString().split('\n').take(3).join(' ')}');
      stdout.writeln('$d'.split('\n').where((l) => l.contains('paddlefish')).take(4).join('\n'));
    };
    debugPrint = (message, {wrapWidth}) => stdout.writeln('  said|$doing: ${message?.split('\n').first}');
    try {
      for (final (i, path) in files.indexed) {
        if (i % of != part) continue;
        stdout.writeln('FILE ${path.substring(folder.length)}');
        doing = 'opening';
        unawaited(navigator.push(DocumentPage.route(DocumentSource.file(path))));
        final time = Stopwatch()..start();
        final screen = find.byType(ViewerScreen);
        while (screen.evaluate().isEmpty && time.elapsedMilliseconds < 20000) {
          await stage.settle(50);
          if (find.byType(EditableText).evaluate().isNotEmpty || find.text('Try again').evaluate().isNotEmpty) break;
        }
        if (screen.evaluate().isEmpty) {
          final words = [for (final e in find.byType(Text).evaluate()) (e.widget as Text).data];
          stdout.writeln('  closed|${words.nonNulls.join(' / ')}');
        } else {
          if (time.elapsedMilliseconds > 1500) stdout.writeln('  slow|${time.elapsedMilliseconds} ms');
          shown++;
          await _visit(tester, stage, navigator, (what) => doing = what);
        }
        doing = 'closing';
        navigator.popUntil((r) => r.isFirst);
        await stage.settle(300);
      }
    } finally {
      FlutterError.onError = onError;
      debugPrint = print;
    }
    stdout.writeln('TALLY shown $shown, errors $failed');
    expect(failed, 0);
  });
}

Future<void> _visit(WidgetTester tester, Stage stage, NavigatorState navigator, ValueChanged<String> now) async {
  final viewer = tester.element(find.byType(ViewerScreen)).viewer;
  now('reading');
  await stage.settle(500);
  for (final mode in [ViewerMode.markup, ViewerMode.fill, ViewerMode.edit, ViewerMode.redact, ViewerMode.read]) {
    now(mode.name);
    viewer.enter(mode);
    await stage.settle(mode == ViewerMode.edit ? 500 : 200);
  }
  now('the last page');
  viewer.moves.goTo(viewer.session.pageCount);
  await stage.settle(500);
  now('contents');
  viewer.togglePanel();
  await stage.settle(200);
  now('search');
  viewer.search.open('the');
  await stage.settle(300);
  viewer.search.close();
  for (final (what, page) in [
    ('reader view', MaterialPageRoute<void>(builder: (_) => ReaderPage(viewer: viewer))),
    ('organizing', OrganizePage.route(viewer)),
  ]) {
    now(what);
    unawaited(navigator.push(page));
    await stage.settle(700);
    navigator.pop();
    await stage.settle(300);
  }
}
