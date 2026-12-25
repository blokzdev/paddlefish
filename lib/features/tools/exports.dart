/// Files made out of an open document: pictures, text, parts, and smaller copies.
library;

import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:collection/collection.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart' hide PdfPoint, PdfRect;

import '../../core/files.dart';
import '../../core/library.dart';
import '../../core/services.dart';
import '../../engine/engine.dart';
import '../../l10n/l10n.dart';
import '../../ui/feedback.dart';
import '../../ui/keys.dart';
import '../../ui/sheet.dart';
import '../../ui/tokens.dart';
import '../library/covers.dart';
import '../viewer/viewer_model.dart';

/// Offers [files] that were just made, to keep or to send on. Whatever is not taken goes.
///
/// Saved PDFs join the library, and [open] shows one right away. [saves] says that saving is what was asked for. At a
/// computer that is all there is to it, and sharing is offered afterwards.
Future<void> _handOver(
  BuildContext context,
  List<NewFile> files, {
  required FileKind kind,
  required String title,
  String? note,
  bool locked = false,
  bool saves = false,
  void Function(DocumentSource source)? open,
}) async {
  final services = context.services, several = files.length > 1, atOnce = saves && hasKeyboard;
  final save = atOnce
      ? true
      : await showChoices<bool>(
          context,
          title: title,
          note: note,
          choices: [
            SheetChoice(true, Icons.save_outlined, l10n.save, detail: several ? l10n.chooseAFolder : files.single.name),
            SheetChoice(false, Icons.ios_share_rounded, l10n.share),
          ],
        );
  // The other app may read them later. The work folder is swept now and then.
  Future<void> share() async {
    if (context.mounted) await attempt(context, () => services.files.share(files, kind: kind));
  }

  if (save == false) return share();
  if (save == true && context.mounted) {
    if (several) {
      final folder = await attempt(context, () => services.files.saveAll(files, kind: kind));
      if (folder != null && context.mounted) {
        say(context, l10n.filesSavedIn(files.length, folder), action: atOnce ? l10n.share : null, onAction: share);
        if (atOnce) return;
      }
    } else {
      final file = files.single;
      final saved = await attempt(context, () => services.files.saveAs(file.path, name: file.name, kind: kind));
      if (saved != null && kind == FileKind.pdf) await _remember(services, saved, file.path, locked: locked);
      if (saved != null && context.mounted) {
        final canOpen = open != null && kind == FileKind.pdf;
        say(
          context,
          l10n.savedAs(saved.name),
          action: canOpen
              ? l10n.open
              : atOnce
              ? l10n.share
              : null,
          onAction: canOpen ? () => open(saved) : share,
        );
        if (atOnce) return;
      }
    }
  }
  if (save == null && context.mounted) {
    // A tap beside the sheet closes it, which may not have been meant. The work folder is swept now and then.
    final again = context;
    say(
      context,
      several ? l10n.theFilesWereNotSaved : l10n.theFileNotSaved,
      action: l10n.goBack,
      onAction: () {
        if (!again.mounted) return;
        _handOver(again, files, kind: kind, title: title, note: note, locked: locked, saves: saves, open: open);
      },
    );
    return;
  }
  for (final file in files) {
    if (File(file.path).existsSync()) File(file.path).deleteSync();
  }
}

/// Puts a PDF that was just saved in the library, where it is easy to find again.
Future<void> _remember(Services services, DocumentSource source, String path, {required bool locked}) async {
  final entry = LibraryEntry(source: source, openedAt: DateTime.now(), locked: locked);
  services.library.put(entry);
  if (locked) return;
  final document = await PdfDocument.openFile(path);
  try {
    services.library.update(source, (e) => e.copyWith(pageCount: document.pages.length));
    await drawCover(services.library, entry, document);
  } finally {
    await document.dispose();
  }
}

/// "page 3", "pages 3 to 7", or "4 pages" when they are not in a row. Numbers are as long as [last], so that files sort
/// the way pages do.
String _nameOf(List<int> pages, int last) {
  String pad(int n) => '$n'.padLeft('$last'.length, '0');
  if (pages.length == 1) return l10n.filePage(pad(pages.single));
  final inRow = Iterable<int>.generate(pages.length).every((i) => pages[i] == pages.first + i);
  return inRow ? l10n.filePages(pad(pages.first), pad(pages.last)) : l10n.filePageCount(pages.length);
}

// Some pages ----------------------------------------------------------------------------------------------------------

/// Makes a new PDF or pictures of [plan], a choice of pages that may not be in the document itself yet. [numbers] are
/// what those pages are called on screen.
Future<void> exportPages(
  BuildContext context,
  ViewerModel viewer, {
  required List<PageSlot> plan,
  required List<int> numbers,
  Rect? from,
  void Function(DocumentSource source)? open,
}) async {
  final session = viewer.session, services = context.services, one = plan.length == 1;
  final kind = await showChoices<FileKind>(
    context,
    from: from,
    title: one ? l10n.pageAsFile(numbers.single) : l10n.pagesAsFiles(plan.length),
    note: l10n.theOpenDocumentNotChanged,
    choices: [
      SheetChoice(FileKind.pdf, Icons.picture_as_pdf_outlined, one ? l10n.pdf : l10n.onePdf),
      SheetChoice(
        FileKind.jpeg,
        Icons.image_outlined,
        one ? l10n.jpegPicture : l10n.jpegPictures,
        detail: l10n.smallerFile,
      ),
      SheetChoice(FileKind.png, Icons.image_outlined, one ? l10n.pngPicture : l10n.pngPictures, detail: l10n.sharper),
    ],
  );
  if (kind == null || !context.mounted) return;
  final last = max(session.pageCount, numbers.fold(0, max)), title = session.source.title;
  final files = await attemptSlowly(
    context,
    one || kind == FileKind.pdf ? l10n.creatingFile : l10n.creatingPictures,
    () async {
      Future<List<String>> arrange(String from) async {
        final to = services.folders.workFile();
        await services.engine.arrange(from: from, plan: plan, to: to);
        return [to];
      }

      if (kind == FileKind.pdf) {
        final made = await session.derive(arrange);
        return [(name: '$title, ${_nameOf(numbers, last)}.pdf', path: made.single)];
      }
      final loose = await session.derive(arrange, unlocked: true), document = await PdfDocument.openFile(loose.single);
      try {
        return await _picture(services, document, {
          for (final (i, n) in numbers.indexed) i + 1: '$title, ${_nameOf([n], last)}',
        }, kind);
      } finally {
        await document.dispose();
        File(loose.single).deleteSync();
      }
    },
  );
  if (files == null || !context.mounted) return;
  await _handOver(
    context,
    files,
    kind: kind,
    title: files.length == 1 ? l10n.fileReady : l10n.picturesReady(files.length),
    locked: kind == FileKind.pdf && session.needsPassword,
    open: open,
  );
}

// Pictures ------------------------------------------------------------------------------------------------------------

Future<void> exportPictures(BuildContext context, ViewerModel viewer) async {
  final session = viewer.session, services = context.services, count = session.pageCount;
  var kind = FileKind.jpeg;
  final all = await showChoices<bool>(
    context,
    title: l10n.saveAsPictures,
    header: StatefulBuilder(
      builder: (context, setState) => Padding(
        padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.xs, Gap.xl, Gap.s),
        child: Segments(
          options: {FileKind.jpeg: l10n.jpegSmaller, FileKind.png: l10n.pngSharper},
          value: kind,
          onChanged: (v) => setState(() => kind = v),
        ),
      ),
    ),
    choices: [
      SheetChoice(
        false,
        Icons.image_outlined,
        count == 1 ? l10n.createPicture : l10n.thisPage,
        detail: count == 1 ? null : l10n.pageNumber(viewer.page),
      ),
      if (count > 1) SheetChoice(true, Icons.photo_library_outlined, l10n.allPages, detail: l10n.allPictures(count)),
    ],
  );
  if (all == null || !context.mounted) return;
  final title = session.source.title;
  final made = await attemptSlowly(
    context,
    all ? l10n.creatingPictures : l10n.creatingPicture,
    () => _picture(services, session.document, {
      for (final n in all ? [for (var n = 1; n <= count; n++) n] : [viewer.page]) n: '$title, ${_nameOf([n], count)}',
    }, kind),
  );
  if (made == null || !context.mounted) return;
  final ready = l10n.picturesReady(made.length);
  await _handOver(context, made, kind: kind, title: ready, saves: true);
}

/// Draws the pages that are in [names], by their number, under those names.
Future<List<NewFile>> _picture(Services services, PdfDocument document, Map<int, String> names, FileKind kind) async {
  final extension = kind.extensions.first, made = <NewFile>[];
  for (final MapEntry(key: n, value: name) in names.entries) {
    final path = services.folders.workFile(extension);
    await _draw(document.pages[n - 1], kind, path);
    made.add((name: '$name.$extension', path: path));
  }
  return made;
}

/// Draws [page] at 200 dots per inch, or as sharp as stays sensible for a very large page.
Future<void> _draw(PdfPage page, FileKind kind, String path) async {
  final scale = min(200 / 72, 5000 / max(page.width, page.height));
  final image = await page.render(
    fullWidth: page.width * scale,
    fullHeight: page.height * scale,
    backgroundColor: 0xFFFFFFFF,
  );
  if (image == null) throw EngineException(l10n.pageNotDrawn(page.pageNumber));
  final pixels = Uint8List.fromList(image.pixels), width = image.width, height = image.height;
  image.dispose();
  final png = kind == FileKind.png;
  await Isolate.run(() {
    final picture = img.Image.fromBytes(
      width: width,
      height: height,
      bytes: pixels.buffer,
      order: img.ChannelOrder.bgra,
      numChannels: 4,
    ).convert(numChannels: 3);
    File(path).writeAsBytesSync(png ? img.encodePng(picture) : img.encodeJpg(picture, quality: 88));
  });
}

// Text ----------------------------------------------------------------------------------------------------------------

Future<void> exportText(BuildContext context, ViewerModel viewer) async {
  final session = viewer.session, services = context.services;
  final path = await attemptSlowly(context, l10n.recognizingText, () async {
    final pages = [for (final page in session.document.pages) (await page.loadStructuredText()).fullText.trim()];
    if (pages.every((t) => t.isEmpty)) {
      throw EngineException(l10n.thisDocumentNoTextIf);
    }
    final path = services.folders.workFile('txt');
    await File(path).writeAsString(pages.join('\n\n'));
    return path;
  });
  if (path == null || !context.mounted) return;
  final file = (name: '${session.source.title}.txt', path: path);
  await _handOver(context, [file], kind: FileKind.text, title: l10n.textFileReady, saves: true);
}

// Parts ---------------------------------------------------------------------------------------------------------------

/// Pages [from] up to and including [to], under a chapter's [name] if that is why they belong together.
typedef _Part = ({String? name, int from, int to});

Future<void> splitDocument(BuildContext context, ViewerModel viewer) async {
  final session = viewer.session, services = context.services, count = session.pageCount, here = viewer.page;
  // In the order of the pages, which is another than the outline's once pages have moved.
  final chapters = <({int page, String title})>[];
  for (final node in (await services.engine.readChapters(session.document)).sortedBy((n) => n.dest?.pageNumber ?? 0)) {
    final page = node.dest?.pageNumber ?? 0;
    if (page > (chapters.lastOrNull?.page ?? 0)) chapters.add((page: page, title: node.title.trim()));
  }
  if (!context.mounted) return;
  String pages(int from, int to) => from == to ? '$from' : '$from–$to';
  List<_Part> every(int size) => [
    for (var n = 1; n <= count; n += size) (name: null, from: n, to: min(count, n + size - 1)),
  ];

  final choice = await showChoices<Future<List<_Part>?> Function()>(
    context,
    title: l10n.split,
    choices: [
      if (here > 1)
        SheetChoice(
          () async => [(name: null, from: 1, to: here - 1), (name: null, from: here, to: count)],
          Icons.vertical_split_outlined,
          l10n.beforeThisPage,
          detail: l10n.splitInto(here - 1, pages(1, here - 1), pages(here, count)),
        ),
      if (chapters.length > 1)
        SheetChoice(
          () async => [
            if (chapters.first.page > 1) (name: l10n.partStart, from: 1, to: chapters.first.page - 1),
            for (final (i, c) in chapters.indexed)
              (name: c.title, from: c.page, to: i + 1 < chapters.length ? chapters[i + 1].page - 1 : count),
          ],
          Icons.toc_rounded,
          l10n.byChapter,
          detail: l10n.chaptersCount(chapters.length),
        ),
      SheetChoice(() async => every(1), Icons.filter_1_rounded, l10n.singlePages, detail: l10n.pdfsCount(count)),
      if (count > 2)
        SheetChoice(
          () async {
            final answer = await askText(
              context,
              title: l10n.pagesPerPdf,
              hint: l10n.forExample10,
              action: l10n.split,
              keyboard: TextInputType.number,
            );
            final size = int.tryParse(answer ?? '');
            return size == null || size < 1 ? null : every(size);
          },
          Icons.view_week_outlined,
          l10n.byNumberOfPages,
        ),
    ],
  );
  final parts = await choice?.call();
  if (parts == null || !context.mounted) return;
  if (parts.length < 2) return say(context, l10n.theDocumentTooFewPages);
  final title = session.source.title, width = '${parts.length}'.length;
  String nameOf(int i, _Part part) => switch (part.name) {
    final name? => '$title, ${'${i + 1}'.padLeft(width, '0')} ${_fileName(name)}.pdf',
    null => '$title, ${_nameOf([for (var n = part.from; n <= part.to; n++) n], count)}.pdf',
  };
  final made = await attemptSlowly(
    context,
    l10n.splitting,
    () => session.derive((from) async {
      final made = <String>[];
      try {
        for (final part in parts) {
          final to = services.folders.workFile();
          await services.engine.arrange(
            from: from,
            plan: [for (var n = part.from; n <= part.to; n++) PageSlot(n)],
            to: to,
          );
          made.add(to);
        }
      } catch (_) {
        made.forEach(dropFile);
        rethrow;
      }
      return made;
    }),
  );
  if (made == null || !context.mounted) return;
  final files = [for (final (i, part) in parts.indexed) (name: nameOf(i, part), path: made[i])];
  await _handOver(context, files, kind: FileKind.pdf, title: l10n.pdfsReady(files.length));
}

/// Drops what file systems refuse.
String _fileName(String s) {
  final clean = Files.cleanName(s);
  return clean.isEmpty ? l10n.part : clean.substring(0, min(clean.length, 80)).trim();
}

// Smaller copies ------------------------------------------------------------------------------------------------------

Future<void> makeSmaller(BuildContext context, ViewerModel viewer) async {
  final session = viewer.session, services = context.services;
  final choice = await showChoices<(int dpi, int quality)>(
    context,
    title: l10n.compress,
    choices: [
      SheetChoice((200, 82), Icons.print_outlined, l10n.highQuality, detail: l10n.forPrinting),
      SheetChoice((144, 72), Icons.devices_rounded, l10n.mediumQuality, detail: l10n.forEmailAndScreens),
      SheetChoice((96, 55), Icons.compress_rounded, l10n.smallestSize, detail: l10n.picturesLoseSharpness),
    ],
  );
  if (choice == null || !context.mounted) return;
  final made = await attemptSlowly(context, l10n.compressing, () async {
    var before = 0;
    final made = await session.derive((from) async {
      final to = services.folders.workFile();
      before = await File(from).length();
      await services.engine.shrink(from, to, dpi: choice.$1, quality: choice.$2);
      return [to];
    }, tight: true);
    return (path: made.single, before: before, after: await File(made.single).length());
  });
  if (made == null || !context.mounted) return;
  if (made.after > made.before * 0.97) {
    await File(made.path).delete();
    if (context.mounted) say(context, l10n.thisPdfCannotCompressedFurther);
    return;
  }
  await _handOver(
    context,
    [(name: '${session.source.title} (${l10n.smallMark}).pdf', path: made.path)],
    kind: FileKind.pdf,
    title: l10n.insteadOf(fileSize(made.after), fileSize(made.before)),
    note: l10n.theOpenDocumentNotChanged,
    locked: session.needsPassword,
    open: viewer.onOpenAnother,
  );
}

String fileSize(int bytes) => switch (bytes) {
  < 1000 => l10n.sizeBytes('$bytes'),
  < 1000 * 1000 => l10n.sizeKb('${(bytes / 1000).round()}'),
  < 10 * 1000 * 1000 => l10n.sizeMb(numberText(bytes / 1000 / 1000, 1)),
  _ => l10n.sizeMb('${(bytes / 1000 / 1000).round()}'),
};
