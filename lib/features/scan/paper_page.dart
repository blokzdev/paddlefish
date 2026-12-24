import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../core/files.dart';
import '../../core/folders.dart';
import '../../core/services.dart';
import '../../engine/engine.dart';
import '../../engine/paper.dart';
import '../../engine/pictures.dart';
import '../../ui/dock.dart';
import '../../ui/feedback.dart';
import '../../ui/keys.dart';
import '../../ui/tokens.dart';
import 'camera_scan.dart';
import 'corners_page.dart';

/// Photos of paper that there is no PDF of yet, because the app was closed in between. Not those of another window.
List<String> leftPhotos(Folders folders) => [
  for (final file in Directory(folders.photos).listSync().whereType<File>())
    if (!folders.isOpen(p.basename(file.path).split('-').first)) file.path,
]..sort();

/// Makes a scan of photos: finds the paper in each, lays it flat and makes it white. Closes with the PDF.
class PaperPage extends StatefulWidget {
  const PaperPage({super.key, this.photos = const [], this.startsWith});

  /// Paths of photos to go on with. They are ours.
  final List<String> photos;
  final PhotoSource? startsWith;

  static Route<NewFile> route({List<String> photos = const [], PhotoSource? startsWith}) => MaterialPageRoute(
    builder: (_) => PaperPage(photos: photos, startsWith: startsWith),
  );

  @override
  State<PaperPage> createState() => _PaperPageState();
}

/// Where photos come from.
enum PhotoSource { camera, files }

/// A photo, and what is to become of it.
class _Sheet {
  _Sheet(this.photo);
  final String photo;

  /// Where the paper is. Null until the photo was looked at.
  Corners? corners;

  /// Where the paper was found, if it was.
  Corners? found;
  bool isClean = true;

  /// Quarter turns to the right.
  int turns = 0;

  /// The flat page as a picture, not turned yet. Null while it is being made.
  String? page;
}

class _PaperPageState extends State<PaperPage> {
  late final Services _services = context.services;
  late final _sheets = [for (final path in widget.photos) _Sheet(path)];

  /// Photos that were removed, until it is certain that they won't be brought back.
  final _removed = <_Sheet>[];
  int _shown = 0;

  /// One photo at a time: each takes a lot of memory.
  Future<void> _work = Future.value();

  _Sheet? get _sheet => _sheets.elementAtOrNull(_shown);

  @override
  void initState() {
    super.initState();
    _sheets.forEach(_develop);
    if (widget.startsWith case final source?) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _add(source));
    }
  }

  /// Before the page is gone, as the first screen then looks for photos that were left.
  void _drop() {
    for (final s in _removed) {
      dropFile(s.photo);
    }
  }

  Future<void> _add(PhotoSource source, {_Sheet? insteadOf}) async {
    final files = _services.files, folders = _services.folders;
    final photos = await attempt(context, () async {
      if (source == PhotoSource.camera) {
        final path = folders.photoFile();
        return [if (await files.takePhoto(path)) path];
      }
      final picked = await files.pick(FileKind.image, many: true);
      if (picked.isEmpty || !mounted) return const <String>[];
      return attemptSlowly(context, 'Getting pictures', () async {
        final paths = <String>[];
        for (final one in picked) {
          final path = folders.photoFile();
          await files.fetch(one, path);
          final isMany = const {'.tif', '.tiff'}.contains(p.extension(one.name).toLowerCase());
          final pages = isMany ? await preparePictures(await File(path).readAsBytes()) : const <Picture>[];
          if (pages.length < 2) {
            paths.add(path);
            continue;
          }
          dropFile(path);
          for (final page in pages) {
            final path = folders.photoFile();
            await File(path).writeAsBytes(page.bytes);
            paths.add(path);
          }
        }
        return paths;
      });
    });
    if (photos == null || photos.isEmpty || !mounted) return;
    final added = [for (final path in photos) _Sheet(path)];
    setState(() {
      final at = insteadOf == null ? _sheets.length : _sheets.indexOf(insteadOf);
      if (insteadOf != null) _removed.add(_sheets.removeAt(at));
      _sheets.insertAll(at, added);
      _shown = at;
    });
    added.forEach(_develop);
  }

  /// Makes the page anew that becomes of [sheet].
  void _develop(_Sheet sheet) {
    setState(() => sheet.page = null);
    final corners = sheet.corners, clean = sheet.isClean;
    bool isWanted() => mounted && _sheets.contains(sheet) && sheet.corners == corners && sheet.isClean == clean;
    _work = _work.then((_) async {
      if (!isWanted()) return;
      try {
        final photo = await readPicture(await File(sheet.photo).readAsBytes(), longest: 3000);
        if (photo == null) throw const EngineException("One of these pictures can't be read. It was left out.");
        final path = _services.folders.workFile('jpg');
        final made = await _flat(photo, corners, clean: clean, to: path);
        if (!isWanted()) return;
        setState(() {
          sheet
            ..corners = made.at
            ..found ??= made.found
            ..page = path;
        });
      } catch (e, stack) {
        debugPrint('$e\n$stack');
        if (!mounted) return;
        say(context, explain(e));
        // One that can't be read is of no use to anyone. Any other stays where it will be found the next time.
        _take(sheet, forGood: e is EngineException);
      }
    });
  }

  void _take(_Sheet sheet, {bool forGood = true}) => setState(() {
    _sheets.remove(sheet);
    if (forGood) _removed.add(sheet);
    _shown = _shown.clamp(0, _sheets.isEmpty ? 0 : _sheets.length - 1);
  });

  void _remove() {
    final sheet = _sheet!, at = _shown;
    _take(sheet);
    say(
      context,
      'Page ${at + 1} was removed',
      action: 'Undo',
      onAction: () {
        if (!mounted) return;
        setState(() {
          _removed.remove(sheet);
          _shown = at.clamp(0, _sheets.length);
          _sheets.insert(_shown, sheet);
        });
        if (sheet.page == null) _develop(sheet);
      },
    );
  }

  Future<void> _setCorners() async {
    final sheet = _sheet!;
    final corners = await Navigator.push(context, CornersPage.route(sheet.photo, sheet.corners!, found: sheet.found));
    if (corners == null || !mounted || corners == sheet.corners) return;
    sheet.corners = corners;
    _develop(sheet);
  }

  Future<void> _make() async {
    final made = await makeScan(context, _pages(), kept: [for (final s in _sheets) s.photo]);
    if (made == null || !mounted) return;
    setState(_sheets.clear);
    Navigator.pop(context, made);
  }

  /// The finished pages, once the last of them is.
  Future<List<String>> _pages() async {
    await _work;
    if (_sheets.isEmpty) throw const EngineException("These pictures can't be read.");
    final pages = <String>[];
    for (final s in _sheets) {
      final page = s.page!;
      if (s.turns == 0) {
        pages.add(page);
        continue;
      }
      final turned = _services.folders.workFile('jpg');
      await _turned(page, s.turns, to: turned);
      pages.add(turned);
    }
    return pages;
  }

  Future<void> _leave() async {
    final one = _sheets.length == 1;
    final sure = await confirm(
      context,
      title: one ? 'Throw this photo away?' : 'Throw these photos away?',
      body: _services.files.canTakePhotos
          ? 'There is no PDF of ${one ? 'it' : 'them'} yet.'
          : 'There is no PDF of ${one ? 'it' : 'them'} yet. Your own pictures stay where they are.',
      action: 'Throw away',
    );
    if (!sure || !mounted) return;
    _removed.addAll(_sheets);
    setState(_sheets.clear);
    Navigator.pop(context);
  }

  void _show(int i) => setState(() => _shown = i.clamp(0, _sheets.length - 1));

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: _sheets.isEmpty,
    onPopInvokedWithResult: (popped, _) => popped ? _drop() : _leave(),
    child: CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.maybePop(context),
        if (_sheet case final sheet?) ...{
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _show(_shown - 1),
          const SingleActivator(LogicalKeyboardKey.arrowUp): () => _show(_shown - 1),
          const SingleActivator(LogicalKeyboardKey.arrowRight): () => _show(_shown + 1),
          const SingleActivator(LogicalKeyboardKey.arrowDown): () => _show(_shown + 1),
          const SingleActivator(LogicalKeyboardKey.delete): _remove,
          const SingleActivator(LogicalKeyboardKey.keyR): () => _turn(sheet),
        },
      },
      child: Focus(autofocus: true, child: _page(context)),
    ),
  );

  Widget _page(BuildContext context) {
    final window = MediaQuery.sizeOf(context), isBeside = context.isRoomy && window.width > window.height;
    final sheet = _sheet;
    return Scaffold(
      backgroundColor: context.palette.desk,
      appBar: AppBar(
        title: const Text('Photos of paper'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: Gap.m),
            child: FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
              onPressed: sheet == null ? null : _make,
              child: const Text('Make PDF'),
            ),
          ),
        ],
      ),
      body: sheet == null
          ? _empty()
          : Flex(
              direction: isBeside ? Axis.horizontal : Axis.vertical,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (isBeside) _strip(context, Axis.vertical),
                Expanded(
                  child: Column(
                    children: [
                      Expanded(child: _stage(context, sheet)),
                      _tools(context, sheet),
                    ],
                  ),
                ),
                if (!isBeside) _strip(context, Axis.horizontal),
              ],
            ),
    );
  }

  Widget _empty() => Notice(
    icon: Icons.document_scanner_outlined,
    title: 'One photo for each page',
    body: 'Paddlefish finds the paper in it, lays it flat and makes it white.',
    actions: [
      if (_services.files.canTakePhotos)
        FilledButton.icon(
          onPressed: () => _add(PhotoSource.camera),
          icon: const Icon(Icons.photo_camera_outlined),
          label: const Text('Take a photo'),
        ),
      (_services.files.canTakePhotos ? OutlinedButton.icon : FilledButton.icon)(
        onPressed: () => _add(PhotoSource.files),
        icon: const Icon(Icons.photo_library_outlined),
        label: const Text('Choose pictures'),
      ),
    ],
  );

  /// The page that is shown, large. While it is made, the photo it is made of.
  Widget _stage(BuildContext context, _Sheet sheet) => Semantics(
    label: 'Page ${_shown + 1} of ${_sheets.length}',
    value: sheet.page == null ? 'Being made' : null,
    image: true,
    child: Stack(
      alignment: Alignment.center,
      children: [
        Positioned.fill(
          child: Padding(
            padding: const EdgeInsets.all(Gap.l),
            child: AnimatedSwitcher(
              duration: Motion.quick,
              child: _Paper(key: ValueKey((sheet, sheet.page, sheet.turns)), sheet: sheet, longest: 1600),
            ),
          ),
        ),
        if (sheet.page == null)
          const CircularProgressIndicator()
        else if (sheet.found == null && sheet.corners == wholePhoto)
          Positioned(
            bottom: Gap.l,
            child: ActionChip(
              avatar: const Icon(Icons.crop_free_rounded),
              label: const Text('No paper found. Set its corners'),
              onPressed: _setCorners,
            ),
          ),
      ],
    ),
  );

  void _turn(_Sheet sheet) => setState(() => sheet.turns = (sheet.turns + 1) % 4);

  Widget _tools(BuildContext context, _Sheet sheet) {
    final isReady = sheet.page != null, small = context.isLow;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Gap.s, 0, Gap.s, Gap.s),
      child: Wrap(
        alignment: WrapAlignment.center,
        children: [
          DockButton(
            icon: Icons.crop_free_rounded,
            label: 'Corners',
            compact: small,
            onPressed: isReady ? _setCorners : null,
          ),
          DockButton(
            icon: Icons.rotate_right_rounded,
            label: 'Turn',
            compact: small,
            keys: 'R',
            onPressed: () => _turn(sheet),
          ),
          DockButton(
            icon: Icons.auto_fix_high_outlined,
            label: 'Clean',
            name: 'Make the paper white',
            compact: small,
            selected: sheet.isClean,
            onPressed: isReady
                ? () {
                    sheet.isClean = !sheet.isClean;
                    _develop(sheet);
                  }
                : null,
          ),
          if (_services.files.canTakePhotos)
            DockButton(
              icon: Icons.replay_rounded,
              label: 'Retake',
              name: 'Take this photo again',
              compact: small,
              onPressed: () => _add(PhotoSource.camera, insteadOf: sheet),
            ),
          DockButton(
            icon: Icons.delete_outline_rounded,
            label: 'Remove',
            compact: small,
            keys: 'Delete',
            onPressed: _remove,
          ),
        ],
      ),
    );
  }

  static const _across = 64.0, _high = 88.0;

  /// All pages in their order, and ways to add more.
  Widget _strip(BuildContext context, Axis axis) {
    final isRow = axis == Axis.horizontal;
    return Material(
      color: context.colors.surface,
      child: SafeArea(
        top: false,
        right: isRow,
        child: SizedBox(
          width: isRow ? null : _across + Gap.l * 2,
          height: isRow ? _high + Gap.m * 2 : null,
          child: Flex(
            direction: axis,
            children: [
              Expanded(
                child: ReorderableListView.builder(
                  scrollDirection: axis,
                  padding: isRow
                      ? const EdgeInsets.fromLTRB(Gap.l, Gap.m, Gap.s, Gap.m)
                      : const EdgeInsets.fromLTRB(Gap.l, Gap.l, Gap.l, Gap.s),
                  buildDefaultDragHandles: false,
                  itemCount: _sheets.length,
                  onReorderItem: (from, to) => setState(() {
                    final shown = _sheets[_shown];
                    _sheets.insert(to, _sheets.removeAt(from));
                    _shown = _sheets.indexOf(shown);
                  }),
                  itemBuilder: _thumb,
                ),
              ),
              Padding(
                padding: isRow ? const EdgeInsets.only(right: Gap.s) : const EdgeInsets.symmetric(vertical: Gap.s),
                child: Flex(
                  direction: axis,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_services.files.canTakePhotos)
                      IconButton(
                        tooltip: 'Take a photo of the next page',
                        color: context.colors.primary,
                        onPressed: () => _add(PhotoSource.camera),
                        icon: const Icon(Icons.add_a_photo_outlined),
                      ),
                    IconButton(
                      tooltip: 'Add pictures',
                      color: context.colors.primary,
                      onPressed: () => _add(PhotoSource.files),
                      icon: const Icon(Icons.add_photo_alternate_outlined),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _thumb(BuildContext context, int i) {
    final isShown = i == _shown;
    return (hasKeyboard ? ReorderableDragStartListener.new : ReorderableDelayedDragStartListener.new)(
      key: ObjectKey(_sheets[i]),
      index: i,
      child: Semantics(
        button: true,
        selected: isShown,
        label: 'Page ${i + 1}',
        excludeSemantics: true,
        onTap: () => _show(i),
        child: GestureDetector(
          onTap: () => _show(i),
          child: Container(
            width: _across,
            height: _high,
            margin: const EdgeInsets.only(right: Gap.s, bottom: Gap.s),
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: context.palette.desk,
              borderRadius: BorderRadius.circular(Corner.s),
              border: Border.all(color: isShown ? context.palette.roe : Colors.transparent, width: 2.5),
            ),
            child: _Paper(sheet: _sheets[i], longest: 260),
          ),
        ),
      ),
    );
  }
}

/// The page that becomes of a photo, or the photo as long as there is none.
class _Paper extends StatelessWidget {
  const _Paper({super.key, required this.sheet, required this.longest});
  final _Sheet sheet;
  final int longest;

  @override
  Widget build(BuildContext context) => RotatedBox(
    quarterTurns: sheet.turns,
    child: Image(
      image: ResizeImage(
        FileImage(File(sheet.page ?? sheet.photo)),
        width: longest,
        height: longest,
        policy: ResizeImagePolicy.fit,
      ),
      gaplessPlayback: true,
      errorBuilder: (_, _, _) => const SizedBox.expand(),
    ),
  );
}

/// Makes a flat page of [photo] at [to]. Finds the paper first if its [corners] aren't known.
Future<({Corners at, Corners? found})> _flat(
  img.Image photo,
  Corners? corners, {
  required bool clean,
  required String to,
}) => Isolate.run(() {
  final found = corners == null ? findPaper(photo) : null, at = corners ?? found ?? wholePhoto;
  File(to).writeAsBytesSync(img.encodeJpg(flatten(photo, at, clean: clean), quality: 88));
  return (at: at, found: found);
});

Future<void> _turned(String page, int turns, {required String to}) => Isolate.run(() {
  final flat = img.decodeJpg(File(page).readAsBytesSync())!;
  File(to).writeAsBytesSync(img.encodeJpg(img.copyRotate(flat, angle: 90 * turns), quality: 88));
});
