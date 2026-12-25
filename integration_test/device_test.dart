/// Runs on a real device, because the text readers are part of it: `flutter test integration_test -d <device>`.
library;

import 'dart:convert';
import 'dart:ffi' hide Size;
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paddlefish/app.dart';
import 'package:paddlefish/core/files.dart';
import 'package:paddlefish/core/folders.dart';
import 'package:paddlefish/core/library.dart';
import 'package:paddlefish/core/services.dart';
import 'package:paddlefish/core/settings.dart';
import 'package:paddlefish/engine/engine.dart';
import 'package:paddlefish/engine/paper.dart';
import 'package:paddlefish/engine/paper_finder.dart';
import 'package:paddlefish/engine/pictures.dart';
import 'package:paddlefish/engine/windows_print.dart';
import 'package:paddlefish/features/scan/scan_reader.dart';
import 'package:paddlefish/ui/feedback.dart';
import 'package:pdfrx/pdfrx.dart' hide PdfPoint, PdfRect;
import 'package:shared_preferences/shared_preferences.dart';

import '../test/engine/support.dart' show assembled, tempPath;
import 'papers.dart';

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
      expect(seen!.scans, hasLength(shots.length));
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

  testWidgets('finds the words on creased, dim, slanted and closely printed paper', (tester) async {
    await tester.runAsync(() async {
      final finder = PaperFinder(Uint8List.sublistView(await rootBundle.load('assets/paper/corners.net')));
      final poor = <String>[];
      for (final paper in papers) {
        final photo = await paper.photograph(), sheet = finder.find(photo), isSure = sheet?.isSure ?? false;
        if (!isSure) poor.add('${paper.name}: no paper was found');
        final flat = flatten(photo, isSure ? sheet!.corners : wholePhoto), path = services.folders.workFile();
        await services.engine.fromPictures([
          (bytes: img.encodeJpg(flat, quality: 88), width: flat.width, height: flat.height),
        ], path);
        final scan = await PdfDocument.openFile(path), seen = await readScans(services, scan, Progress());
        await scan.dispose();
        final found = {for (final r in seen!.readings) ...r.words.map((w) => w.text)};
        final words = paper.words.toList(), missing = words.where((w) => !found.contains(w)).toList();
        final share = 1 - missing.length / words.length;
        // Shown in the test's log, to see what a reader makes of it.
        debugPrint('${paper.name}: ${(share * 100).round()} % of ${words.length} words, without ${missing.join(' ')}');
        if (share < 0.9) poor.add('${paper.name}: only ${(share * 100).round()} %');
      }
      expect(poor, isEmpty);
    });
  });

  testWidgets('a photo as phones store it is read where the system can', (tester) async {
    final photo = await preparePicture(base64Decode(_heic));
    if (!Platform.isAndroid) return expect(photo, isNull);
    final look = img.decodeImage(photo!.bytes)!;
    expect((look.width, look.height), (96, 64));
    final dark = look.getPixel(8, 6), light = look.getPixel(88, 58);
    expect(dark.r + dark.g + dark.b, lessThan(180));
    expect(light.r + light.g + light.b, greaterThan(540));
  });

  testWidgets('prints on Windows, pages lying on their side too', (tester) async {
    if (!Platform.isWindows) return;
    const code = '0 g 72 684 144 36 re f';
    final from = assembled([
      '<</Type/Catalog/Pages 2 0 R>>',
      '<</Type/Pages/Kids[3 0 R 4 0 R]/Count 2>>',
      '<</Type/Page/Parent 2 0 R/MediaBox[0 0 612 792]/Contents 5 0 R>>',
      '<</Type/Page/Parent 2 0 R/MediaBox[0 0 792 612]/Contents 6 0 R>>',
      '<</Length ${code.length}>>stream\n$code\nendstream',
      '<</Length 22>>stream\n0 g 72 504 144 36 re f\nendstream',
    ]);
    final (:dc, :read) = _printer('Microsoft Print to PDF');
    expect(dc, isNot(0), reason: 'This Windows has no such printer.');
    final out = tempPath('printed.pdf'), doc = await PdfDocument.openFile(from);
    final width = read(8), height = read(10);
    await printOnWindows(
      doc,
      PrintJob(
        dc: dc,
        name: 'Print test',
        width: width,
        height: height,
        dpiX: read(88),
        dpiY: read(90),
        from: 1,
        to: 2,
        output: out,
      ),
    );
    await doc.dispose();
    // The printer writes it in its own time.
    PdfDocument? printed;
    for (var i = 0; i < 100 && printed == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      try {
        printed = await PdfDocument.openFile(out);
      } on Exception {
        // Not there yet, or only half of it.
      }
    }
    expect(printed?.pages, hasLength(2));
    for (final page in printed!.pages) {
      expect(page.width, lessThan(page.height));
      final drawn = await page.render(fullWidth: page.width, fullHeight: page.height, backgroundColor: 0xFFFFFFFF);
      bool isDark(double x, double y) => drawn!.pixels[(y.round() * drawn.width + x.round()) * 4] < 100;
      // An inch from the top and the left at its actual size, in the middle of whatever paper there is.
      final left = (page.width - 612) / 2, top = (page.height - 792) / 2;
      final (x, y) = page.pageNumber == 1 ? (left + 144, top + 90) : (left + 612 - 90, top + 144);
      expect(isDark(x, y), isTrue, reason: 'page ${page.pageNumber}');
      expect(isDark(left + 306, top + 396), isFalse);
      drawn!.dispose();
    }
    await printed.dispose();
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
    await waitFor(find.text('Recognize text'));
    await tester.tap(find.text('Recognize text'));
    await waitFor(find.text('1 of 1'));
    expect(tester.takeException(), isNull);
    await file.parent.delete(recursive: true);
  });
}

/// A printer to draw on, and a way to ask it for its size (8 and 10) and how fine it is (88 and 90).
({int dc, int Function(int what) read}) _printer(String name) => using((a) {
  final gdi = DynamicLibrary.open('gdi32.dll');
  final create = gdi
      .lookupFunction<
        IntPtr Function(Pointer<Utf16>, Pointer<Utf16>, Pointer<Utf16>, Pointer<Void>),
        int Function(Pointer<Utf16>, Pointer<Utf16>, Pointer<Utf16>, Pointer<Void>)
      >('CreateDCW');
  final caps = gdi.lookupFunction<Int32 Function(IntPtr, Int32), int Function(int, int)>('GetDeviceCaps');
  final dc = create('WINSPOOL'.toNativeUtf16(allocator: a), name.toNativeUtf16(allocator: a), nullptr, nullptr);
  return (dc: dc, read: (what) => caps(dc, what));
});

/// `test/fixtures/pictures/photo.heic`, as there are no files of ours on the device.
const _heic =
    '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';
