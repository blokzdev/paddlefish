/// Files made out of an open document: pictures, text, parts, and smaller copies.
library;

import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart' hide PdfPoint, PdfRect;

import '../../core/files.dart';
import '../../core/services.dart';
import '../../engine/engine.dart';
import '../../ui/feedback.dart';
import '../../ui/sheet.dart';
import '../../ui/tokens.dart';
import '../viewer/viewer_model.dart';

Future<void> _saveAs(BuildContext context, String path, String name, FileKind kind) async {
  final saved = await attempt(context, () => context.services.files.saveAs(path, name: name, kind: kind));
  if (File(path).existsSync()) await File(path).delete();
  if (saved != null && context.mounted) say(context, 'Saved as "${saved.name}"');
}

/// Packs [files], given as names and paths, and removes the loose ones.
Future<String> _zip(Services services, List<(String name, String path)> files) async {
  final to = services.folders.workFile('zip');
  await Isolate.run(() async {
    final zip = ZipFileEncoder()..create(to, level: ZipFileEncoder.store);
    for (final (name, path) in files) {
      await zip.addFile(File(path), name, ZipFileEncoder.store);
      File(path).deleteSync();
    }
    await zip.close();
  });
  return to;
}

// Pictures ------------------------------------------------------------------------------------------------------------

Future<void> exportPictures(BuildContext context, ViewerModel viewer) async {
  final session = viewer.session, services = context.services, count = session.pageCount;
  var kind = FileKind.jpeg;
  final all = await showChoices<bool>(
    context,
    title: 'Save as pictures',
    header: StatefulBuilder(
      builder: (context, setState) => Padding(
        padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.xs, Gap.xl, Gap.s),
        child: Segments(
          options: const {FileKind.jpeg: 'JPEG, smaller', FileKind.png: 'PNG, sharper'},
          value: kind,
          onChanged: (v) => setState(() => kind = v),
        ),
      ),
    ),
    choices: [
      SheetChoice(
        false,
        Icons.image_outlined,
        count == 1 ? 'Save picture' : 'This page',
        detail: 'Page ${viewer.page}',
      ),
      if (count > 1)
        SheetChoice(true, Icons.photo_library_outlined, 'Every page', detail: '$count pictures in a zip file'),
    ],
  );
  if (all == null || !context.mounted) return;
  final extension = kind.extensions.first, title = session.source.title;
  final made = await attemptSlowly(context, 'Making pictures', () async {
    final made = <(String, String)>[];
    for (final n in all ? [for (var n = 1; n <= count; n++) n] : [viewer.page]) {
      final path = services.folders.workFile(extension);
      await _draw(session.document.pages[n - 1], kind, path);
      made.add(('$title, page ${'$n'.padLeft('$count'.length, '0')}.$extension', path));
    }
    return all ? [('$title pictures.zip', await _zip(services, made))] : made;
  });
  if (made == null || !context.mounted) return;
  await _saveAs(context, made.single.$2, made.single.$1, all ? FileKind.zip : kind);
}

/// Draws [page] at 200 dots per inch, or as sharp as stays sensible for a very large page.
Future<void> _draw(PdfPage page, FileKind kind, String path) async {
  final scale = min(200 / 72, 5000 / max(page.width, page.height));
  final image = await page.render(
    fullWidth: page.width * scale,
    fullHeight: page.height * scale,
    backgroundColor: 0xFFFFFFFF,
  );
  if (image == null) throw EngineException('Page ${page.pageNumber} could not be drawn.');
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
  final path = await attemptSlowly(context, 'Reading the text', () async {
    final pages = [for (final page in session.document.pages) (await page.loadStructuredText()).fullText.trim()];
    if (pages.every((t) => t.isEmpty)) {
      throw const EngineException(
        'There is no text in this document yet. If it is a scan, choose "Make scans searchable" first.',
      );
    }
    final path = services.folders.workFile('txt');
    await File(path).writeAsString(pages.join('\n\n'));
    return path;
  });
  if (path != null && context.mounted) await _saveAs(context, path, '${session.source.title}.txt', FileKind.text);
}

// Parts ---------------------------------------------------------------------------------------------------------------

typedef _Part = ({String name, int from, int to});

Future<void> splitDocument(BuildContext context, ViewerModel viewer) async {
  final session = viewer.session, services = context.services, count = session.pageCount, here = viewer.page;
  final chapters = <({int page, String title})>[];
  for (final node in await session.document.loadOutline()) {
    final page = node.dest?.pageNumber;
    if (page != null && (chapters.isEmpty ? page >= 1 : page > chapters.last.page)) {
      chapters.add((page: page, title: node.title.trim()));
    }
  }
  if (!context.mounted) return;
  String pages(int from, int to) => from == to ? 'page $from' : 'pages $from to $to';
  List<_Part> every(int size) => [
    for (var n = 1; n <= count; n += size)
      (name: pages(n, min(count, n + size - 1)), from: n, to: min(count, n + size - 1)),
  ];

  final choice = await showChoices<Future<List<_Part>?> Function()>(
    context,
    title: 'Split into several PDFs',
    choices: [
      if (here > 1)
        SheetChoice(
          () async => [
            (name: pages(1, here - 1), from: 1, to: here - 1),
            (name: pages(here, count), from: here, to: count),
          ],
          Icons.vertical_split_outlined,
          'In two, at this page',
          detail: '${_cap(pages(1, here - 1))}, then ${pages(here, count)}',
        ),
      if (chapters.length > 1)
        SheetChoice(
          () async => [
            if (chapters.first.page > 1) (name: 'Start', from: 1, to: chapters.first.page - 1),
            for (final (i, c) in chapters.indexed)
              (name: c.title, from: c.page, to: i + 1 < chapters.length ? chapters[i + 1].page - 1 : count),
          ],
          Icons.toc_rounded,
          'By chapter',
          detail: '${chapters.length} chapters in the outline',
        ),
      SheetChoice(() async => every(1), Icons.filter_1_rounded, 'Every page on its own', detail: '$count PDFs'),
      if (count > 2)
        SheetChoice(
          () async {
            final answer = await askText(
              context,
              title: 'Pages in each PDF',
              hint: 'For example 10',
              action: 'Split',
              keyboard: TextInputType.number,
            );
            final size = int.tryParse(answer ?? '');
            return size == null || size < 1 ? null : every(size);
          },
          Icons.view_week_outlined,
          'Every few pages',
        ),
    ],
  );
  final parts = await choice?.call();
  if (parts == null || !context.mounted) return;
  if (parts.length < 2) return say(context, 'That leaves it in one piece.');
  final title = session.source.title;
  final path = await attemptSlowly(context, 'Splitting', () async {
    final made = await session.derive((from) async {
      final made = <String>[];
      for (final part in parts) {
        final to = services.folders.workFile();
        await services.engine.arrange(
          from: from,
          plan: [for (var n = part.from; n <= part.to; n++) PageSlot(n)],
          to: to,
        );
        made.add(to);
      }
      return made;
    });
    final width = '${parts.length}'.length;
    return _zip(services, [
      for (final (i, part) in parts.indexed) ('${'${i + 1}'.padLeft(width, '0')} ${_fileName(part.name)}.pdf', made[i]),
    ]);
  });
  if (path != null && context.mounted) await _saveAs(context, path, '$title in parts.zip', FileKind.zip);
}

String _cap(String s) => s[0].toUpperCase() + s.substring(1);

/// Drops what file systems refuse.
String _fileName(String s) {
  final clean = s.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  return clean.isEmpty ? 'Part' : clean.substring(0, min(clean.length, 80)).trim();
}

// Smaller copies ------------------------------------------------------------------------------------------------------

Future<void> makeSmaller(BuildContext context, ViewerModel viewer) async {
  final session = viewer.session, services = context.services;
  final choice = await showChoices<(int dpi, int quality)>(
    context,
    title: 'Make a smaller copy',
    choices: const [
      SheetChoice((200, 82), Icons.print_outlined, 'Good for printing', detail: 'Photos stay sharp on paper'),
      SheetChoice((144, 72), Icons.devices_rounded, 'Good for screens', detail: 'Right for email and reading'),
      SheetChoice((96, 55), Icons.compress_rounded, 'As small as possible', detail: 'Photos get noticeably softer'),
    ],
  );
  if (choice == null || !context.mounted) return;
  final made = await attemptSlowly(context, 'Making it smaller', () async {
    var before = 0;
    final made = await session.derive((from) async {
      final to = services.folders.workFile();
      before = await File(from).length();
      await services.engine.shrink(from, to, dpi: choice.$1, quality: choice.$2);
      return [to];
    });
    return (path: made.single, before: before, after: await File(made.single).length());
  });
  if (made == null || !context.mounted) return;
  if (made.after > made.before * 0.97) {
    await File(made.path).delete();
    if (context.mounted) say(context, 'This PDF is already about as small as it gets.');
    return;
  }
  final save = await confirm(
    context,
    title: '${fileSize(made.after)} instead of ${fileSize(made.before)}',
    body: 'This saves a smaller copy. The document you have open stays as it is.',
    action: 'Save copy',
    danger: false,
  );
  if (!save) {
    await File(made.path).delete();
  } else if (context.mounted) {
    await _saveAs(context, made.path, '${session.source.title} (small).pdf', FileKind.pdf);
  }
}

String fileSize(int bytes) => switch (bytes) {
  < 1000 => '$bytes bytes',
  < 1000 * 1000 => '${(bytes / 1000).round()} KB',
  < 10 * 1000 * 1000 => '${(bytes / 1000 / 1000).toStringAsFixed(1)} MB',
  _ => '${(bytes / 1000 / 1000).round()} MB',
};
