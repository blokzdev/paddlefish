/// The real app with stand-ins for what this machine doesn't have, so people and agents can try it on a server.
/// Started by `try.sh`, never shipped.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paddlefish/app.dart';
import 'package:paddlefish/core/files.dart';
import 'package:paddlefish/core/folders.dart';
import 'package:paddlefish/core/library.dart';
import 'package:paddlefish/core/services.dart';
import 'package:paddlefish/core/settings.dart';
import 'package:paddlefish/core/text_reader.dart';
import 'package:paddlefish/engine/engine.dart';
import 'package:paddlefish/features/settings/licenses.dart';
import 'package:paddlefish/ui/keys.dart';
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart' show pdfrxFlutterInitialize;
import 'package:shared_preferences/shared_preferences.dart';

final _env = Platform.environment;
final _place = _env['TRY_DIR']!;
final _isTouch = _env['TRY_TOUCH'] == '1';
final _textScale = double.parse(_env['TRY_TEXT'] ?? '1');

Future<void> main(List<String> arguments) async {
  _isTouch ? _TouchBinding() : WidgetsFlutterBinding.ensureInitialized();
  // ignore: invalid_use_of_visible_for_testing_member
  standInKeyboard = !_isTouch;
  DesktopFiles.arguments = arguments;
  registerLicenses();
  pdfrxFlutterInitialize();
  final began = int.parse(_env['TRY_BEGAN'] ?? '0');
  int since() => DateTime.now().millisecondsSinceEpoch - began;
  final ready = since();
  final folders = Folders('$_place/app', '$_place/temp');
  final settings = Settings(await SharedPreferences.getInstance());
  if (_env['TRY_DARK'] == '1') settings.theme = ThemeMode.dark;
  final services = Services(
    files: _TryFiles(),
    folders: folders,
    settings: settings,
    library: Library(folders),
    engine: Engine(await folders.unpackFonts()),
    reader: const _TryReader(),
  );
  final set = since();
  runApp(_Phone(child: PaddlefishApp(services: services)));
  await WidgetsBinding.instance.waitUntilFirstFrameRasterized;
  unawaited(folders.sweep());
  // ignore: avoid_print
  print('Started in ${since()} ms: Flutter was ready after $ready, the app after $set');
}

/// Turns the mouse into a finger, so that dragging scrolls and nothing hovers.
class _TouchBinding extends WidgetsFlutterBinding {
  @override
  void handlePointerEvent(PointerEvent event) {
    if (event.kind != PointerDeviceKind.mouse || event is PointerSignalEvent) return super.handlePointerEvent(event);
    if (event is PointerHoverEvent || event is PointerAddedEvent || event is PointerRemovedEvent) return;
    super.handlePointerEvent(event.copyWith(kind: PointerDeviceKind.touch));
  }
}

/// The bars of a phone, and a gray block where its keyboard would be.
class _Phone extends StatefulWidget {
  const _Phone({required this.child});
  final Widget child;

  @override
  State<_Phone> createState() => _PhoneState();
}

class _PhoneState extends State<_Phone> {
  bool _keyboard = false;

  @override
  void initState() {
    super.initState();
    if (_isTouch) FocusManager.instance.addListener(_look);
  }

  void _look() {
    final isOpen = FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<EditableText>() != null;
    if (isOpen != _keyboard) setState(() => _keyboard = isOpen);
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context), isLow = media.size.height < 480;
    final height = _keyboard ? (isLow ? 190.0 : 290.0) : 0.0;
    // Turned on its side, a phone has its camera on the left, and a thinner bar on top.
    final bars = _isTouch ? EdgeInsets.fromLTRB(isLow ? 36 : 0, isLow ? 24 : 28, 0, 24) : null;
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Stack(
        children: [
          MediaQuery(
            data: media.copyWith(
              textScaler: TextScaler.linear(_textScale),
              viewPadding: bars,
              padding: _keyboard ? bars?.copyWith(bottom: 0) : bars,
              viewInsets: EdgeInsets.only(bottom: height),
            ),
            child: widget.child,
          ),
          if (_keyboard)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: height,
              child: const ColoredBox(
                color: Color(0xff8a9099),
                child: Center(
                  child: Text('Phone keyboard', style: TextStyle(color: Color(0xffffffff), fontSize: 16)),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The system's file dialogs, in a plain form that names itself. Files come from and go to `$TRY_DIR/files`.
class _TryFiles extends DesktopFiles {
  Directory get _folder => Directory('$_place/files');

  Future<T?> _dialog<T>(Widget Function(BuildContext) build) {
    BuildContext? top;
    void look(Element e) => e.widget is Navigator ? top = e : e.visitChildren(look);
    WidgetsBinding.instance.rootElement!.visitChildren(look);
    BuildContext? inside;
    top!.visitChildElements((e) => inside = e);
    return showDialog<T>(context: inside!, barrierDismissible: false, builder: build);
  }

  @override
  bool get canScan => _isTouch;

  @override
  bool get canPrint => true;

  @override
  Future<List<String>> scan(String folder) async {
    if (File('$_place/no-scanner').existsSync()) throw const NoScanner("Google's scanner isn't ready on this device.");
    final pages = Directory('$_place/paper').listSync().whereType<File>().toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    final go = await _dialog<bool>(
      (context) => AlertDialog(
        title: const Text('[System] Camera scanner'),
        content: Text('It has ${pages.length} pages of paper in view.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('[Back out]')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('[Scan them]')),
        ],
      ),
    );
    if (go != true) return const [];
    return [for (final (i, page) in pages.indexed) page.copySync('$folder/scan-$i${p.extension(page.path)}').path];
  }

  @override
  bool get canTakePhotos => _isTouch;
  int _taken = 0;

  /// What the camera sees is what lies in `$TRY_DIR/paper`, one after the other.
  @override
  Future<bool> takePhoto(String path) async {
    final paper = Directory('$_place/paper').listSync().whereType<File>().toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    final seen = paper[_taken++ % paper.length];
    final go = await _dialog<bool>(
      (context) => AlertDialog(
        title: const Text('[System] Camera'),
        content: Image.file(seen, height: 300),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('[Back out]')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('[Take the photo]')),
        ],
      ),
    );
    if (go == true) seen.copySync(path);
    return go == true;
  }

  @override
  Future<List<DocumentSource>> pick(FileKind kind, {bool many = false}) async {
    final all = [
      for (final f in _folder.listSync().whereType<File>())
        if (kind.extensions.contains(p.extension(f.path).toLowerCase().replaceFirst('.', ''))) f.path,
    ]..sort();
    final picked = <String>{};
    final done = await _dialog<bool>(
      (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: Text('[System] Choose ${many ? 'one or more files' : 'a file'}'),
          content: SizedBox(
            width: 360,
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final path in all)
                  ListTile(
                    leading: many
                        ? Icon(picked.contains(path) ? Icons.check_box : Icons.check_box_outline_blank)
                        : const Icon(Icons.description),
                    title: Text(p.basename(path)),
                    onTap: () {
                      setState(() => picked.contains(path) ? picked.remove(path) : picked.add(path));
                      if (!many) Navigator.pop(context, true);
                    },
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('[Cancel]')),
            if (many) TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('[Choose]')),
          ],
        ),
      ),
    );
    return done == true ? [for (final path in picked) DocumentSource.file(path)] : const [];
  }

  @override
  Future<DocumentSource?> saveAs(String path, {required String name, FileKind kind = FileKind.pdf}) async {
    final typed = TextEditingController(text: name);
    final to = await _dialog<String>(
      (context) => AlertDialog(
        title: const Text('[System] Save as'),
        content: TextField(controller: typed),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('[Cancel]')),
          TextButton(onPressed: () => Navigator.pop(context, typed.text), child: const Text('[Save]')),
        ],
      ),
    );
    if (to == null) return null;
    final source = DocumentSource.file(p.join(_folder.path, to));
    await store(source, path);
    return source;
  }

  Future<void> _tell(String what) => _dialog<void>(
    (context) => AlertDialog(
      title: Text(what),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('[Close]'))],
    ),
  );

  @override
  Future<String?> saveAll(List<NewFile> files, {required FileKind kind}) async {
    final typed = TextEditingController(text: 'New folder');
    final to = await _dialog<String>(
      (context) => AlertDialog(
        title: const Text('[System] Choose a folder'),
        content: TextField(controller: typed),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('[Cancel]')),
          TextButton(onPressed: () => Navigator.pop(context, typed.text), child: const Text('[Use this folder]')),
        ],
      ),
    );
    if (to == null) return null;
    final folder = Directory(p.join(_folder.path, to))..createSync(recursive: true);
    for (final file in files) {
      await store(DocumentSource.file(Files.freePath(folder.path, file.name)), file.path);
    }
    return to;
  }

  @override
  Future<void> share(List<NewFile> files, {FileKind kind = FileKind.pdf}) async {
    for (final f in files) {
      File(f.path).copySync('$_place/shared-${f.name}');
    }
    await _tell('[System] Share sheet for ${files.map((f) => '"${f.name}"').join(', ')}');
  }

  @override
  Future<void> print(String path, {required String name, required int page}) =>
      _tell('[System] Print dialog for "$name"');
}

/// Reads with Tesseract, which is close enough to a phone's reader to try things out.
class _TryReader extends TextReader {
  const _TryReader();

  @override
  Future<List<SeenWord>> read(ScanPicture picture) async {
    final file = File('$_place/temp/${DateTime.now().microsecondsSinceEpoch}.pgm');
    await file.writeAsBytes([...ascii.encode('P5 ${picture.width} ${picture.height} 255\n'), ...picture.pixels]);
    final result = await Process.run(
      'tesseract',
      [file.path, '-', '--psm', '3', 'tsv'],
      // Several devices at once would only wait for each other.
      environment: const {'OMP_THREAD_LIMIT': '1'},
    );
    await file.delete();
    final words = <SeenWord>[];
    for (final row in LineSplitter.split(result.stdout as String).skip(1)) {
      final cells = row.split('\t');
      if (cells.length < 12 || cells[0] != '5' || cells[11].trim().isEmpty) continue;
      final [x, y, w, h] = [for (final c in cells.sublist(6, 10)) double.parse(c)];
      final line = int.parse(cells[2]) * 10000 + int.parse(cells[3]) * 100 + int.parse(cells[4]);
      words.add(SeenWord(cells[11], line, [x, y, x + w, y, x + w, y + h, x, y + h]));
    }
    return words;
  }
}
