import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paddlefish/app.dart';
import 'package:paddlefish/core/files.dart';
import 'package:paddlefish/core/folders.dart';
import 'package:paddlefish/core/library.dart';
import 'package:paddlefish/core/services.dart';
import 'package:paddlefish/core/settings.dart';
import 'package:paddlefish/core/text_reader.dart';
import 'package:paddlefish/engine/engine.dart';
import 'package:paddlefish/l10n/l10n.dart';
import 'package:paddlefish/features/viewer/viewer_model.dart';
import 'package:path/path.dart' as p;
import 'package:pdfrx_engine/pdfrx_engine.dart' show PdfDocument;
import 'package:shared_preferences/shared_preferences.dart';

import '../engine/support.dart';

const phone = Size(393, 852), desktop = Size(1280, 800);

/// The document on the screen.
ViewerModel viewerOf(WidgetTester tester) => tester.widget<ViewerScope>(find.byType(ViewerScope).first).notifier!;

/// Stands in for the system's file dialogs, which a test can't click. Everything else is real.
class StageFiles extends DesktopFiles {
  List<String> nextPick = [];
  String? nextSave;

  /// The name offered for the last file saved.
  String? suggested;

  /// The folder that will be chosen for several files.
  String? nextFolder;

  /// Pictures the camera will come back with. Null on a device without one.
  List<String>? nextScan;

  /// Why there is no scanner, if there is none.
  String? noScanner;

  /// The photo that the camera app will come back with. Null if the user backs out of it.
  String? nextPhoto;
  final shared = <String>[];

  @override
  Future<List<DocumentSource>> launchedWith() async => const [];

  @override
  Future<List<DocumentSource>> pick(FileKind kind, {bool many = false}) async => [
    for (final path in nextPick) DocumentSource.file(path),
  ];

  @override
  bool get canScan => nextScan != null;

  @override
  bool get canTakePhotos => canScan;

  @override
  Future<bool> takePhoto(String path) async {
    if (nextPhoto case final photo?) File(photo).copySync(path);
    return nextPhoto != null;
  }

  @override
  Future<List<String>> scan(String folder) async => [
    if (noScanner case final why?) throw NoScanner(why),
    for (final (i, path) in nextScan!.indexed) File(path).copySync('$folder/scan-$i.jpg').path,
  ];

  @override
  Future<DocumentSource?> saveAs(String path, {required String name, FileKind kind = FileKind.pdf}) async {
    suggested = name;
    final to = nextSave;
    if (to == null) return null;
    File(path).copySync(to);
    return DocumentSource.file(to);
  }

  @override
  Future<String?> saveAll(List<NewFile> files, {required FileKind kind}) async {
    final folder = Directory(nextFolder!)..createSync();
    for (final file in files) {
      File(file.path).copySync(Files.freePath(folder.path, file.name));
    }
    return p.basename(folder.path);
  }

  @override
  Future<void> share(List<NewFile> files, {FileKind kind = FileKind.pdf}) async =>
      shared.addAll(files.map((f) => f.path));
}

/// Stands in for the reader on a phone, which a test here can't reach. Knows its pages because it has the original.
class StageReader extends TextReader {
  StageReader(this.original);
  final PdfDocument original;

  @override
  Future<List<SeenWord>> read(ScanPicture picture) async =>
      (await readPerfectly(original, picture.page, picture)).words;
}

/// Makes out nothing, as with a photo of a wall.
class BlindReader extends TextReader {
  const BlindReader();

  @override
  Future<List<SeenWord>> read(ScanPicture picture) async => const [];
}

/// The real app on real PDFium, in a real-time test window.
class Stage {
  Stage(this.tester, this.services, this.files, this.root);
  final WidgetTester tester;
  final Services services;
  final StageFiles files;
  final Directory root;

  static Future<Stage> open(
    WidgetTester tester, {
    Size size = phone,
    ThemeMode theme = ThemeMode.light,
    void Function(Folders)? before,
    TextReader reader = const TextReader(),
    List<String>? nextScan,
    String language = 'en',
  }) async {
    await loadFonts();
    await startEngine();
    await _setSize(tester, size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final root = Directory.systemTemp.createTempSync('stage');
    final folders = Folders('${root.path}/data', '${root.path}/temp');
    before?.call(folders);
    final files = StageFiles()..nextScan = nextScan;
    final services = Services(
      files: files,
      folders: folders,
      settings: Settings(await SharedPreferences.getInstance())
        ..theme = theme
        ..language = language,
      library: Library(folders),
      engine: const Engine(testFonts),
      reader: reader,
    );
    final stage = Stage(tester, services, files, root);
    await tester.pumpWidget(RepaintBoundary(child: PaddlefishApp(services: services)));
    await stage.settle();
    return stage;
  }

  static Future<void> _setSize(WidgetTester tester, Size size) async {
    await tester.binding.setSurfaceSize(size);
    final ratio = tester.view.devicePixelRatio;
    tester.view.physicalSize = size * ratio;
    // The room Android's status bar and gesture bar take. Without a word on the platform, a large size is a window on Windows.
    final bars = size.shortestSide < 600 || debugDefaultTargetPlatformOverride == TargetPlatform.android;
    tester.view.padding = tester.view.viewPadding = bars
        ? FakeViewPadding(top: 28 * ratio, bottom: 24 * ratio)
        : FakeViewPadding.zero;
  }

  /// Folds, turns or resizes the device in the middle of whatever is going on.
  Future<void> resize(Size size) async {
    await _setSize(tester, size);
    await settle();
  }

  /// Opens a keyboard of this [height], or closes it. While it is open it lies over the gesture bar.
  Future<void> keyboard(double height) async {
    final ratio = tester.view.devicePixelRatio;
    tester.view.viewInsets = FakeViewPadding(bottom: height * ratio);
    tester.view.padding = FakeViewPadding(top: tester.view.padding.top, bottom: height > 0 ? 0 : 24 * ratio);
    await settle();
  }

  String fixture(String name, {String? as}) =>
      File('test/fixtures/$name.pdf').copySync(p.join(root.path, '${as ?? name}.pdf')).path;

  /// Lets real work (PDFium, files, animations) finish. Real time, because PDFium runs on a real thread.
  Future<void> settle([int ms = 700]) async {
    for (var t = 0; t < ms; t += 50) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> waitFor(Finder finder) async {
    for (var i = 0; i < 100 && finder.evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(finder, findsWidgets);
    await settle(400);
  }

  Future<void> tap(Finder finder) async {
    await tester.tap(finder);
    await settle();
  }

  /// Types into the field that has the keyboard, and fails if there is none. A person can't type without one either.
  Future<void> type(String text) async {
    expect(tester.testTextInput.hasAnyClients, isTrue, reason: 'No keyboard to type "$text" with');
    tester.testTextInput.enterText(text);
    await settle(200);
  }

  Future<void> tapText(String text) => tap(find.text(text).last);

  /// Desktops add the shortcut to a tip. The finder that comes with Flutter misses tips kept from screen readers.
  static Finder tip(String tip) {
    final words = RegExp('^${RegExp.escape(tip)}( \\(.*\\))?\$');
    return find.byWidgetPredicate((w) => w is Tooltip && words.hasMatch(w.message ?? ''), description: 'tip "$tip"');
  }

  Future<void> tapTip(String tip) => tap(Stage.tip(tip).last);

  Future<void> openDocument(String path) async {
    files.nextPick = [path];
    await tapText(l10n.openPdf);
    await waitFor(find.byTooltip(l10n.back));
    await settle(900);
  }

  /// Saves what's on screen to build/shots when SHOTS is set. `tool/shots.sh` does that.
  Future<void> shot(String name) async {
    if (!Platform.environment.containsKey('SHOTS')) return;
    final boundary = tester.renderObject<RenderRepaintBoundary>(find.byType(RepaintBoundary).first);
    final image = await boundary.toImage(pixelRatio: double.parse(Platform.environment['SCALE'] ?? '1.5'));
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    File('build/shots/$name.png')
      ..createSync(recursive: true)
      ..writeAsBytesSync(png!.buffer.asUint8List());
  }

  static bool _fontsLoaded = false;

  /// The app's own fonts, which tests don't have by themselves.
  static Future<void> loadFonts() async {
    if (_fontsLoaded) return;
    _fontsLoaded = true;
    final manifest = jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
    for (final family in manifest.cast<Map<String, dynamic>>()) {
      final loader = FontLoader(family['family'] as String);
      for (final font in (family['fonts'] as List).cast<Map<String, dynamic>>()) {
        loader.addFont(rootBundle.load(font['asset'] as String));
      }
      await loader.load();
    }
    // The systems' own fonts, which a test doesn't have and would show as boxes.
    for (final own in ['sans-serif', 'Segoe UI']) {
      await (FontLoader(own)..addFont(rootBundle.load('assets/fonts/NotoSans-Regular.ttf'))).load();
    }
  }
}
