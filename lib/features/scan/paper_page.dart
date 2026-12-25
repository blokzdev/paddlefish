import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../core/files.dart';
import '../../core/services.dart';
import '../../engine/native.dart' show EngineException, dropFile;
import '../../engine/paper.dart';
import '../../engine/paper_finder.dart';
import '../../engine/pictures.dart';
import '../../ui/dock.dart';
import '../../ui/feedback.dart';
import '../../ui/keys.dart';
import '../../ui/tokens.dart';
import 'camera_scan.dart';
import 'corners_page.dart';
import 'paper_draft.dart';

/// Makes a scan of photos: finds the paper in each, lays it flat and makes it white. Closes with the PDF.
class PaperPage extends StatefulWidget {
  const PaperPage({super.key, this.draft, this.startsWith, this.isMore = false});

  /// Pages to go on with.
  final PaperDraft? draft;
  final PhotoSource? startsWith;

  /// Whether the pages go into a document that is there already.
  final bool isMore;

  static Route<NewFile> route({PaperDraft? draft, PhotoSource? startsWith, bool isMore = false}) => MaterialPageRoute(
    builder: (_) => PaperPage(draft: draft, startsWith: startsWith, isMore: isMore),
  );

  @override
  State<PaperPage> createState() => _PaperPageState();
}

/// Where photos come from.
enum PhotoSource { camera, files }

class _PaperPageState extends State<PaperPage> {
  late final Services _services = context.services;
  late final PaperDraft _draft = widget.draft ?? PaperDraft(_services.folders);
  List<Sheet> get _sheets => _draft.sheets;
  int _shown = 0;

  final _strip = ScrollController();

  /// One photo at a time: each takes a lot of memory.
  Future<void> _work = Future.value();

  /// What finds the paper.
  late final _network = rootBundle.load('assets/paper/corners.net').then(Uint8List.sublistView);

  Sheet? get _sheet => _sheets.elementAtOrNull(_shown);

  @override
  void initState() {
    super.initState();
    _sheets.forEach(_develop);
    if (widget.startsWith case final source?) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _add(source));
    }
  }

  @override
  void dispose() {
    _strip.dispose();
    super.dispose();
  }

  /// Takes back what the user did, the last thing first.
  final _undo = <VoidCallback>[];

  /// Changes something that can be taken back.
  void _do(VoidCallback change) {
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    final shown = _shown, was = [for (final s in _sheets) (s, s.corners, s.isSettled, s.isClean, s.turns)];
    _undo.add(() {
      _change(() {
        _draft.arrange([for (final (sheet, _, _, _, _) in was) sheet]);
        _shown = shown;
      });
      for (final (sheet, corners, isSettled, isClean, turns) in was) {
        final isSame = sheet.page != null && sheet.corners == corners && sheet.isClean == isClean;
        sheet
          ..corners = corners
          ..isSettled = isSettled
          ..isClean = isClean
          ..turns = turns;
        if (!isSame) _develop(sheet);
      }
    });
    _change(change);
  }

  void _takeBack() {
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    if (_undo.isNotEmpty) _undo.removeLast()();
  }

  void _change(VoidCallback change) {
    setState(change);
    _draft.keep();
    _reveal();
  }

  /// Keeps the page that is shown in sight among the small ones.
  void _reveal() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted || !_strip.hasClients) return;
    final at = _strip.position, long = (at.axis == Axis.horizontal ? _across : _high) + Gap.s, start = _shown * long;
    final most = min(start, at.maxScrollExtent), least = max(0.0, start + long + Gap.l - at.viewportDimension);
    if (at.pixels >= least && at.pixels <= most) return;
    _strip.animateTo(at.pixels > most ? most : least, duration: Motion.quick, curve: Motion.curve);
  });

  Future<void> _add(PhotoSource source, {Sheet? insteadOf}) async {
    final files = _services.files;
    final added = await attempt(context, () async {
      if (source == PhotoSource.camera) {
        final path = _draft.photoFile();
        return [if (await files.takePhoto(path)) Sheet(path)];
      }
      final picked = await files.pick(FileKind.image, many: true);
      if (picked.isEmpty || !mounted) return const <Sheet>[];
      return attemptSlowly(context, 'Loading pictures', () async {
        final sheets = <Sheet>[];
        for (final one in picked) {
          final path = _draft.photoFile();
          await files.fetch(one, path);
          final isMany = const {'.tif', '.tiff'}.contains(p.extension(one.name).toLowerCase());
          final pages = isMany ? await preparePictures(await File(path).readAsBytes()) : const <Picture>[];
          if (pages.length < 2) {
            sheets.add(Sheet(path, name: one.name));
            continue;
          }
          dropFile(path);
          for (final page in pages) {
            final path = _draft.photoFile();
            await File(path).writeAsBytes(page.bytes);
            sheets.add(Sheet(path, name: one.name));
          }
        }
        return sheets;
      });
    });
    if (added == null || added.isEmpty || !mounted) return;
    _do(() {
      _shown = insteadOf == null ? _sheets.length : _sheets.indexOf(insteadOf);
      _draft.arrange([..._sheets.take(_shown), ...added, ..._sheets.skip(insteadOf == null ? _shown : _shown + 1)]);
    });
    added.forEach(_develop);
    if (insteadOf != null) _say('Page ${_shown + 1} replaced');
  }

  void _say(String what) => say(context, what, action: 'Undo', onAction: _takeBack);

  /// Makes the page anew that becomes of [sheet].
  void _develop(Sheet sheet) {
    setState(() => sheet.page = null);
    final corners = sheet.corners, clean = sheet.isClean;
    bool isWanted() => mounted && _sheets.contains(sheet) && sheet.corners == corners && sheet.isClean == clean;
    _work = _work.then((_) async {
      if (!isWanted()) return;
      try {
        final photo = await readPicture(await File(sheet.photo).readAsBytes(), longest: 3000);
        if (photo == null) {
          throw EngineException('${sheet.name ?? 'The photo'} cannot be read and was skipped.');
        }
        final path = _services.folders.workFile('jpg');
        final made = await _flat(photo, corners, await _network, clean: clean, to: path);
        if (!isWanted()) return;
        _change(() {
          sheet
            ..corners ??= made.at
            ..found ??= made.found
            ..isSettled |= made.isSure
            ..isBlurred = made.isBlurred
            ..isClean = made.isClean
            ..page = path;
        });
      } catch (e, stack) {
        debugPrint('$e\n$stack');
        if (!mounted) return;
        say(context, explain(e));
        // One that can't be read is of no use to anyone. Any other stays where it will be found the next time.
        final others = [..._sheets]..remove(sheet);
        _change(() {
          e is EngineException ? _draft.arrange(others) : _sheets.remove(sheet);
          _stay();
        });
      }
    });
  }

  /// Shows a page that is there.
  void _stay() => _shown = _shown.clamp(0, max(0, _sheets.length - 1));

  void _remove() {
    final sheet = _sheet!, page = _shown + 1;
    _do(() {
      _draft.arrange([..._sheets]..remove(sheet));
      _stay();
    });
    _say('Page $page removed');
  }

  Future<void> _setCorners() async {
    final sheet = _sheet!;
    final start = sheet.isSettled ? sheet.corners! : sheet.found ?? sheet.corners!;
    final corners = await Navigator.push(context, CornersPage.route(sheet.photo, start, found: sheet.found));
    if (corners == null || !mounted) return;
    final isSame = corners == sheet.corners;
    _do(
      () => sheet
        ..isSettled = true
        ..corners = corners,
    );
    if (!isSame) _develop(sheet);
  }

  Future<void> _make() async {
    final made = await makeScan(context, _finished());
    if (made == null || !mounted) return;
    Navigator.pop(context, made);
  }

  /// The finished pages, once the last of them is.
  Future<List<String>> _finished() async {
    await _work;
    if (_sheets.isEmpty) throw const EngineException('These pictures cannot be read.');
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
    final one = _sheets.length == 1, isCopy = _sheets.any((s) => s.name != null);
    final sure = await confirm(
      context,
      title: one ? 'Discard this photo?' : 'Discard these photos?',
      body:
          '${one ? 'It has' : 'They have'} not been saved as a PDF.'
          '${isCopy ? ' The original pictures are not affected.' : ''}',
      action: 'Discard',
    );
    if (!sure || !mounted) return;
    Navigator.pop(context);
  }

  void _show(int i) {
    setState(() => _shown = i.clamp(0, _sheets.length - 1));
    _reveal();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: _sheets.isEmpty,
    onPopInvokedWithResult: (popped, _) => popped ? _draft.drop() : _leave(),
    child: CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.maybePop(context),
        const SingleActivator(LogicalKeyboardKey.keyZ, control: true): _takeBack,
        if (_sheet != null) ...{
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _show(_shown - 1),
          const SingleActivator(LogicalKeyboardKey.arrowUp): () => _show(_shown - 1),
          const SingleActivator(LogicalKeyboardKey.arrowRight): () => _show(_shown + 1),
          const SingleActivator(LogicalKeyboardKey.arrowDown): () => _show(_shown + 1),
          const SingleActivator(LogicalKeyboardKey.home): () => _show(0),
          const SingleActivator(LogicalKeyboardKey.end): () => _show(_sheets.length - 1),
          const SingleActivator(LogicalKeyboardKey.delete): _remove,
          const SingleActivator(LogicalKeyboardKey.keyR): () => _turn(_sheet!),
        },
      },
      child: Focus(autofocus: true, child: _page(context)),
    ),
  );

  Widget _page(BuildContext context) {
    final window = MediaQuery.sizeOf(context), isBeside = window.width > window.height;
    // Where every line counts, the tools go to the top.
    final isLow = isBeside && window.height < 480, sheet = _sheet;
    return Scaffold(
      backgroundColor: context.palette.desk,
      appBar: AppBar(
        titleSpacing: 0,
        title: Text(_sheets.length > 1 ? '${_shown + 1} of ${_sheets.length}' : 'Scan from photos'),
        actions: [
          if (isLow && sheet != null) ..._tools(sheet, compact: true),
          Padding(
            padding: const EdgeInsets.only(left: Gap.s, right: Gap.m),
            child: FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
              onPressed: sheet == null ? null : _make,
              child: Text(widget.isMore ? 'Add' : 'Create PDF'),
            ),
          ),
        ],
      ),
      body: sheet == null
          ? _empty()
          : isBeside
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _pages(context, Axis.vertical),
                Expanded(
                  child: Column(
                    children: [
                      Expanded(child: _stage(context, sheet)),
                      if (!isLow) _dock(sheet),
                    ],
                  ),
                ),
              ],
            )
          : Column(
              children: [
                Expanded(child: _stage(context, sheet)),
                _pages(context, Axis.horizontal),
                _dock(sheet),
              ],
            ),
    );
  }

  Widget _empty() => Notice(
    icon: Icons.document_scanner_outlined,
    title: 'One photo for each page',
    body: 'Pages are cropped, straightened and cleaned.',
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
        label: const Text('Choose photos'),
      ),
    ],
  );

  /// The page that is shown, large. While it is made, the photo it is made of.
  Widget _stage(BuildContext context, Sheet sheet) => Semantics(
    label: 'Page ${_shown + 1} of ${_sheets.length}',
    value: sheet.page == null ? 'In progress' : null,
    container: true,
    child: Stack(
      alignment: Alignment.center,
      children: [
        Positioned.fill(
          child: AnimatedSwitcher(
            duration: Motion.quick,
            child: _CloseLook(
              key: ValueKey((sheet, sheet.page, sheet.turns)),
              onSwipe: (by) => _show(_shown + by),
              child: Padding(
                padding: const EdgeInsets.all(Gap.l),
                child: _Paper(sheet: sheet, longest: 2400),
              ),
            ),
          ),
        ),
        if (sheet.page == null)
          // Filling the stage. On its own, it would shrink the stage to its size, and the photo with it.
          const Center(child: CircularProgressIndicator())
        else if (_advice(sheet) case (final icon, final words, final onPressed)?)
          Positioned(
            bottom: Gap.s,
            left: Gap.l,
            right: Gap.l,
            child: Center(
              child: ActionChip(
                avatar: Icon(icon),
                label: Text(words, overflow: TextOverflow.ellipsis),
                onPressed: onPressed,
              ),
            ),
          ),
      ],
    ),
  );

  /// What would make a better page of [sheet], if anything.
  (IconData, String, VoidCallback)? _advice(Sheet sheet) => sheet.isBlurred
      ? _services.files.canTakePhotos
            ? (Icons.replay_rounded, 'Blurred photo. Retake', () => _retake(sheet))
            : (Icons.delete_outline_rounded, 'Blurred photo. Remove', _remove)
      : sheet.isSettled
      ? null
      : (Icons.crop_free_rounded, 'Edges not detected', _setCorners);

  void _retake(Sheet sheet) => _add(PhotoSource.camera, insteadOf: sheet);

  void _turn(Sheet sheet) => _do(() => sheet.turns = (sheet.turns + 1) % 4);

  Widget _dock(Sheet sheet) => SafeArea(
    top: false,
    minimum: const EdgeInsets.fromLTRB(Gap.m, Gap.s, Gap.m, Gap.m),
    child: Dock(id: 'paper', children: _tools(sheet)),
  );

  List<Widget> _tools(Sheet sheet, {bool compact = false}) {
    final isReady = sheet.page != null;
    return [
      DockButton(
        icon: Icons.crop_free_rounded,
        label: 'Corners',
        compact: compact,
        onPressed: isReady ? _setCorners : null,
      ),
      DockButton(
        icon: Icons.rotate_right_rounded,
        label: 'Rotate',
        compact: compact,
        keys: 'R',
        onPressed: () => _turn(sheet),
      ),
      DockButton(
        icon: Icons.auto_fix_high_outlined,
        label: 'Clean',
        name: 'Clean the background',
        compact: compact,
        selected: sheet.isClean,
        onPressed: isReady
            ? () {
                _do(() => sheet.isClean = !sheet.isClean);
                _develop(sheet);
              }
            : null,
      ),
      if (_services.files.canTakePhotos)
        DockButton(
          icon: Icons.replay_rounded,
          label: 'Retake',
          name: 'Retake this photo',
          compact: compact,
          onPressed: () => _retake(sheet),
        ),
      DockButton(
        icon: Icons.delete_outline_rounded,
        label: 'Remove',
        compact: compact,
        keys: 'Delete',
        onPressed: _remove,
      ),
    ];
  }

  static const _across = 64.0, _high = 88.0;

  /// All pages in their order, and ways to add more.
  Widget _pages(BuildContext context, Axis axis) {
    final isRow = axis == Axis.horizontal;
    return Material(
      color: context.colors.surface,
      child: SafeArea(
        top: false,
        right: isRow,
        bottom: !isRow,
        child: SizedBox(
          width: isRow ? null : _across + Gap.l * 2,
          height: isRow ? _high + Gap.m * 2 : null,
          child: Flex(
            direction: axis,
            children: [
              Expanded(
                child: ReorderableListView.builder(
                  scrollController: _strip,
                  scrollDirection: axis,
                  padding: isRow
                      ? const EdgeInsets.fromLTRB(Gap.l, Gap.m, Gap.s, Gap.m)
                      : const EdgeInsets.fromLTRB(Gap.l, Gap.l, Gap.l, Gap.s),
                  buildDefaultDragHandles: false,
                  itemCount: _sheets.length,
                  onReorderItem: (from, to) => _do(() {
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
    final isShown = i == _shown, needsLook = _sheets[i].page != null && _advice(_sheets[i]) != null;
    return (hasKeyboard ? ReorderableDragStartListener.new : ReorderableDelayedDragStartListener.new)(
      key: ObjectKey(_sheets[i]),
      index: i,
      child: Semantics(
        button: true,
        selected: isShown,
        label: 'Page ${i + 1}${needsLook ? ', check this page' : ''}',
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
            child: Badge(
              isLabelVisible: needsLook,
              smallSize: 10,
              backgroundColor: context.palette.roe,
              child: SizedBox.expand(child: _Paper(sheet: _sheets[i], longest: 260)),
            ),
          ),
        ),
      ),
    );
  }
}

/// The page that becomes of a photo, or the photo as long as there is none.
class _Paper extends StatelessWidget {
  const _Paper({required this.sheet, required this.longest});
  final Sheet sheet;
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

/// Lets the user look closely at what is in it, and swipe to what comes before or after it.
class _CloseLook extends StatefulWidget {
  const _CloseLook({required super.key, required this.onSwipe, required this.child});
  final ValueChanged<int> onSwipe;
  final Widget child;

  @override
  State<_CloseLook> createState() => _CloseLookState();
}

class _CloseLookState extends State<_CloseLook> {
  final _view = TransformationController();
  Offset _tapped = Offset.zero;
  int _fingers = 0;

  bool get _isWhole => _view.value.getMaxScaleOnAxis() < 1.01;

  @override
  void dispose() {
    _view.dispose();
    super.dispose();
  }

  void _zoom() {
    const by = 2.5;
    _view.value = _isWhole
        ? (Matrix4.identity()
            ..translateByDouble(_tapped.dx * (1 - by), _tapped.dy * (1 - by), 0, 1)
            ..scaleByDouble(by, by, 1, 1))
        : Matrix4.identity();
  }

  void _end(ScaleEndDetails details) {
    final Offset(:dx, :dy) = details.velocity.pixelsPerSecond;
    if (_fingers == 1 && _isWhole && dx.abs() > 300 && dx.abs() > dy.abs() * 1.5) widget.onSwipe(dx < 0 ? 1 : -1);
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    onDoubleTapDown: (d) => _tapped = d.localPosition,
    onDoubleTap: _zoom,
    child: InteractiveViewer(
      transformationController: _view,
      minScale: 1,
      maxScale: 6,
      onInteractionStart: (d) => _fingers = d.pointerCount,
      onInteractionUpdate: (d) => _fingers = max(_fingers, d.pointerCount),
      onInteractionEnd: _end,
      child: widget.child,
    ),
  );
}

/// Makes a flat page of [photo] at [to]. Finds the paper first if its [corners] aren't known. The photo stays whole if that
/// isn't certain, as cutting off words would be worse. A blurred page isn't made white at first, which would wipe it out.
Future<({Corners at, Corners? found, bool isSure, bool isBlurred, bool isClean})> _flat(
  img.Image photo,
  Corners? corners,
  Uint8List network, {
  required bool clean,
  required String to,
}) => Isolate.run(() {
  final found = corners == null ? PaperFinder(network).find(photo) : null, isSure = found?.isSure ?? false;
  final at = corners ?? (isSure ? found!.corners : wholePhoto);
  final page = flatten(photo, at, clean: false), isBlurred = looksBlurred(page);
  final isClean = clean && !(corners == null && isBlurred);
  if (isClean) whiten(page);
  File(to).writeAsBytesSync(img.encodeJpg(page, quality: 88));
  return (at: at, found: found?.corners, isSure: isSure, isBlurred: isBlurred, isClean: isClean);
});

Future<void> _turned(String page, int turns, {required String to}) => Isolate.run(() {
  final flat = img.decodeJpg(File(page).readAsBytesSync())!;
  File(to).writeAsBytesSync(img.encodeJpg(img.copyRotate(flat, angle: 90 * turns), quality: 88));
});
