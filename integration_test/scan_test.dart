/// Runs on a real device, because the text readers are part of it: `flutter test integration_test -d <device>`.
library;

import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paddlefish/app.dart';
import 'package:paddlefish/core/files.dart';
import 'package:paddlefish/core/folders.dart';
import 'package:paddlefish/core/library.dart';
import 'package:paddlefish/core/services.dart';
import 'package:paddlefish/core/settings.dart';
import 'package:paddlefish/engine/engine.dart';
import 'package:paddlefish/engine/pictures.dart';
import 'package:paddlefish/features/scan/scan_reader.dart';
import 'package:paddlefish/ui/feedback.dart';
import 'package:pdfrx/pdfrx.dart' hide PdfPoint, PdfRect;
import 'package:shared_preferences/shared_preferences.dart';

const _size = Size(1240, 1754);
const _letter = '''
Harbor Street Library

Dear members,

The reading room opens again on Monday after
three weeks of repairs. New shelves have arrived,
and the lighting above every table was replaced.

Please bring your membership card. Questions can
be sent to library@example.com before the weekend.

With thanks for your patience,
Rosalind Achterberg''';
const _checked = ['Harbor', 'Monday', 'shelves', 'membership', 'Rosalind'];

/// The letter as a photo of paper, turned by [angle]. Says where the middle of each checked word is.
Future<(Picture, Map<String, Offset>)> _photograph(double angle) async {
  final size = (angle.abs() - pi / 2).abs() < 0.2 ? _size.flipped : _size;
  final recorder = ui.PictureRecorder(), canvas = Canvas(recorder);
  final painter = TextPainter(
    text: const TextSpan(
      text: _letter,
      style: TextStyle(fontFamily: 'Tinos', fontSize: 40, height: 1.5, color: Color(0xff202020)),
    ),
    textDirection: TextDirection.ltr,
  )..layout();
  const corner = Offset(150, 200);
  canvas
    ..drawColor(const Color(0xfff4f1ea), BlendMode.src)
    ..translate(size.width / 2, size.height / 2)
    ..rotate(angle)
    ..translate(-_size.width / 2, -_size.height / 2);
  painter.paint(canvas, corner);
  Offset turned(Offset p) {
    final q = p - _size.center(Offset.zero);
    return size.center(Offset(q.dx * cos(angle) - q.dy * sin(angle), q.dx * sin(angle) + q.dy * cos(angle)));
  }

  final places = {
    for (final word in _checked)
      word: turned(
        corner +
            painter
                .getBoxesForSelection(
                  TextSelection(baseOffset: _letter.indexOf(word), extentOffset: _letter.indexOf(word) + word.length),
                )
                .single
                .toRect()
                .center,
      ).scale(1 / size.width, 1 / size.height),
  };
  final image = await recorder.endRecording().toImage(size.width.round(), size.height.round());
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  return ((await preparePicture(png!.buffer.asUint8List()))!, places);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  late final Services services;

  setUpAll(() async {
    pdfrxFlutterInitialize();
    final folders = await Folders.locate();
    services = Services(
      files: Files.create(),
      folders: folders,
      settings: Settings(await SharedPreferences.getInstance()),
      library: Library(folders),
      engine: Engine(await folders.unpackFonts()),
    );
  });

  testWidgets('finds words where they are, even on tilted and sideways pages', (tester) async {
    await tester.runAsync(() async {
      final shots = [
        for (final angle in const [0.0, 0.035, pi / 2, -pi / 2, pi]) await _photograph(angle),
      ];
      final path = services.folders.workFile(), read = services.folders.workFile();
      await services.engine.fromPictures([for (final (picture, _) in shots) picture], path);
      final scan = await PdfDocument.openFile(path);
      final seen = await readScans(services, scan, Progress());
      await scan.dispose();
      expect(seen!.scans, shots.length);
      await services.engine.addReadings(from: path, readings: seen.readings, to: read);

      final document = await PdfDocument.openFile(read);
      final wrong = <String>[];
      for (final (i, (_, places)) in shots.indexed) {
        final page = document.pages[i], text = await page.loadStructuredText();
        // The way the page lies in the file, before it is turned for reading.
        final isTurned = page.rotation.index.isOdd;
        final width = isTurned ? page.height : page.width, height = isTurned ? page.width : page.height;
        // Shown in the test's log, to see what a reader makes of it.
        debugPrint('Page ${i + 1}, turned ${page.rotation.index}: ${text.fullText.replaceAll('\n', ' / ')}');
        for (final MapEntry(key: word, value: place) in places.entries) {
          final at = text.fullText.indexOf(word);
          if (at < 0) {
            wrong.add('page ${i + 1}: "$word" is missing');
            continue;
          }
          final box = text.charRects.sublist(at, at + word.length).reduce((a, b) => a.merge(b));
          final center = Offset((box.left + box.right) / 2 / width, 1 - (box.top + box.bottom) / 2 / height);
          final off = (center - place).distance;
          if (off > 0.012) wrong.add('page ${i + 1}: "$word" is off by $off, at $center instead of $place');
        }
      }
      await document.dispose();
      expect(wrong, isEmpty);
    });
  });

  testWidgets('reads and searches a scan in the app', (tester) async {
    // Where Android keeps documents that other apps sent. It opens nothing else from the app's own files.
    final file = File('${services.folders.data}/received/test/Letter.pdf');
    await tester.runAsync(() async {
      await file.parent.create(recursive: true);
      final (picture, _) = await _photograph(0.01);
      final path = services.folders.workFile();
      await services.engine.fromPictures([picture], path);
      await File(path).copy(file.path);
    });
    // Android hands documents over as addresses, never as bare paths.
    final source = Platform.isAndroid
        ? DocumentSource(uri: file.uri.toString(), name: 'Letter.pdf')
        : DocumentSource.file(file.path);
    services.library.put(LibraryEntry(source: source, openedAt: DateTime.now()));

    Future<void> waitFor(Finder finder) async {
      for (var i = 0; i < 300 && finder.evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(finder, findsWidgets);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await tester.pumpWidget(PaddlefishApp(services: services));
    await waitFor(find.text('Letter'));
    await tester.tap(find.text('Letter').last);
    // Where there is a keyboard, the tip names the key as well.
    final search = find.byTooltip(RegExp('^Search in document'));
    await waitFor(search);
    await tester.tap(search);
    await waitFor(find.byType(TextField));
    await tester.enterText(find.byType(TextField), 'membership');
    await waitFor(find.text('Read them'));
    await tester.tap(find.text('Read them'));
    await waitFor(find.text('1 of 1'));
    expect(tester.takeException(), isNull);
    await file.parent.delete(recursive: true);
  });
}
