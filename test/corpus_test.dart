import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:paddlefish/engine/chapters.dart';
import 'package:paddlefish/engine/edit_engine.dart';
import 'package:paddlefish/engine/engine.dart';
import 'package:paddlefish/engine/native.dart';
import 'package:paddlefish/engine/page_engine.dart';
import 'package:paddlefish/engine/page_look.dart';
import 'package:paddlefish/engine/page_parts.dart';
import 'package:paddlefish/engine/print_engine.dart';
import 'package:pdfrx_engine/pdfrx_engine.dart' hide PdfPoint;

import 'engine/support.dart';

/// Puts every document in a folder through the engine in ways that should leave the pages looking the same.
///
///     CORPUS=~/pdfs flutter test test/corpus_test.dart
void main() {
  final folder = Platform.environment['CORPUS'];

  void overAll(String what, Future<List<String>> Function(String path) check) =>
      test(what, skip: folder == null ? 'Set CORPUS to a folder of PDFs' : false, () async {
        await startEngine();
        final files = [
          for (final f in Directory(folder!).listSync(recursive: true).whereType<File>())
            if (f.path.toLowerCase().endsWith('.pdf') && f.lengthSync() < 4e6) f.path,
        ]..sort();
        // Several runs can share the work.
        final part = int.parse(Platform.environment['PART'] ?? '0'), of = int.parse(Platform.environment['OF'] ?? '1');
        final tally = <String, int>{};
        for (final (i, path) in files.indexed) {
          if (i % of != part) continue;
          stdout.writeln('FILE ${path.substring(folder.length)}');
          try {
            for (final r in await check(path).timeout(const Duration(minutes: 2))) {
              final kind = r.split('|').first;
              tally[kind] = (tally[kind] ?? 0) + 1;
              if (kind != 'same') stdout.writeln('  $r');
            }
          } catch (e, stack) {
            if (e is! EngineException) stdout.writeln('$stack'.split('\n').take(12).join('\n'));
            final text = '$e'.split('\n').take(30).join('\n     ');
            tally['unopened'] = (tally['unopened'] ?? 0) + 1;
            stdout.writeln('  unopened|$text');
          }
        }
        stdout.writeln('TALLY $tally');
      }, timeout: const Timeout(Duration(hours: 2)));

  overAll('rewrites real documents without a trace', (path) => onEngine(_rewrite, (path, tempPath('corpus.pdf'))));
  overAll('redacts a word from them', _redact);
  overAll('marks, fills, flattens, shrinks and locks them', _use);
  overAll('prints on them, takes that off and picks out pages', (path) => onEngine(_pages, (path, tempPath('corpus'))));
  overAll('reads them, as they are and once scanned', _readScans);
  var last = '';
  overAll('joins, turns, repeats and splits them', (path) {
    final other = last.isEmpty ? path : last;
    return onEngine(_join, (last = path, other, tempPath('joined')));
  });
}

/// Keeps pictures of a page before and after in the folder `SHOTS`, if there is one.
void _show(String before, String after, int n, int index) {
  final shots = Platform.environment['SHOTS'];
  if (shots == null) return;
  final name = '$shots/${before.split('/').last}-$n-$index';
  withFile(before, (b) => File('$name-a.png').writeAsBytesSync(img.encodePng(drawPage(b, n, 1.5))));
  withFile(after, (a) => File('$name-b.png').writeAsBytesSync(img.encodePng(drawPage(a, n, 1.5))));
}

/// Takes the longest word out of the first page that has any.
Future<List<String>> _redact(String path) async {
  final doc = await PdfDocument.openFile(path), to = tempPath('redacted.pdf'), out = <String>[];
  try {
    for (final page in doc.pages.take(3)) {
      final text = await page.loadStructuredText();
      final words = RegExp(r'\p{L}{4,}', unicode: true).allMatches(text.fullText).toList()
        ..sort((a, b) => b[0]!.length - a[0]!.length);
      if (words.isEmpty) continue;
      final word = words.first, n = page.pageNumber;
      final box = text.charRects.sublist(word.start, word.end).reduce((a, b) => a.merge(b));
      try {
        final report = await const Engine(testFonts).redactFile(
          from: path,
          what: Redaction(
            {
              n: [box],
            },
            words: {word[0]!},
          ),
          to: to,
        );
        out.add(report.pictured.isEmpty ? 'cut' : 'pictured|$n "${word[0]}"');
        int count(List<PdfOutlineNode> chapters) => chapters.fold(0, (n, c) => n + 1 + count(c.children));
        final before = count(withFile(path, readChapters)), after = count(withFile(to, readChapters));
        if (after != before) out.add('LOST|$after chapters of $before');
        final area = PdfRect(box.left - 8, box.top + 8, box.right + 8, box.bottom - 8);
        // Cropped pages shrink to what can be seen of them, and a picture is a little softer than the page it was.
        if (!report.trimmed.contains(n) && !report.pictured.contains(n)) {
          final same = withFile(to, (a) => withFile(path, (b) => looksTheSame(a, b, n, [area])));
          if (!same) _show(path, to, n, out.length);
          out.add('${same ? 'same' : 'DIFFERS'}|$n without "${word[0]}"');
        }
      } on EngineException catch (e) {
        out.add('refused|$n "${word[0]}": $e');
      }
      return out;
    }
    return ['wordless'];
  } finally {
    await doc.dispose();
  }
}

/// Everything else people do, saving and opening the file again after each.
Future<List<String>> _use(String path) async {
  const engine = Engine(testFonts);
  final out = <String>[], to = tempPath('used.pdf');
  Future<T> open<T>(String at, Future<T> Function(PdfDocument doc) work, {String? password}) async {
    final doc = await PdfDocument.openFile(at, passwordProvider: password == null ? null : () => password);
    try {
      return await work(doc);
    } finally {
      await doc.dispose();
    }
  }

  void expectSame(Object? now, Object? was, String what) =>
      out.add('$now' == '$was' ? 'same' : 'DIFFERS|$what: $now instead of $was');

  final (pages, marks, fields) = await open(path, (doc) async {
    final marks = await engine.readMarkup(doc, 1);
    final fields = await engine.readFields(doc);
    await engine.readChapters(doc);
    await engine.readDetails(doc);
    return (doc.pages.length, marks, fields);
  });

  final fills = [
    for (final f in fields.where((f) => f.isFillable).take(12))
      if (f.type == FieldType.text)
        (f, FieldChange.text(f.maxLength == null ? 'Ada' : '1'))
      else if (f.type == FieldType.checkbox)
        (f, FieldChange.checked(!f.checked)),
  ];
  final added = await open(path, (doc) async {
    final page = doc.pages.first;
    final (w, h) = (page.width, page.height);
    final (left, right, top, bottom) = (w * 0.2, w * 0.6, h * 0.8, h * 0.7);
    final rect = PdfRect(left, top, right, bottom);
    final made = [
      Markup(id: 'ours1', type: MarkupType.highlight, page: 1, rect: rect, quads: [rect]),
      Markup(id: 'ours2', type: MarkupType.rectangle, page: 1, rect: rect),
      Markup(id: 'ours3', type: MarkupType.text, page: 1, rect: rect, text: 'Ünïcode ✓ “quotes”'),
      Markup(id: 'ours4', type: MarkupType.note, page: 1, rect: rect, text: 'A comment'),
      Markup(
        id: 'ours5',
        type: MarkupType.pen,
        page: 1,
        rect: rect,
        strokes: [
          [PdfPoint(left, bottom), PdfPoint(right, top)],
        ],
      ),
    ];
    await engine.applyMarkup(doc, MarkupChange(add: made));
    await engine.fillFields(doc, fills);
    await engine.save(doc, to);
    return made;
  });
  await open(to, (doc) async {
    final now = await engine.readMarkup(doc, 1);
    expectSame(now.length, marks.length + added.length, 'marks');
    for (final m in added) {
      final back = now.where((n) => n.id == m.id).firstOrNull;
      expectSame((back?.type, back?.text), (m.type, m.text), 'mark ${m.id}');
    }
    final filled = await engine.readFields(doc);
    for (final (f, change) in fills) {
      final back = filled.where((n) => n.name == f.name && n.page == f.page && n.index == f.index).firstOrNull;
      if (change.text != null) expectSame(back?.value, change.text, 'answer in ${f.name}');
      if (change.checked != null) expectSame(back?.checked, change.checked, 'tick in ${f.name}');
    }
    // Taking marks off again leaves those that were there.
    await engine.applyMarkup(doc, MarkupChange(remove: now.where((m) => added.any((a) => a.id == m.id)).toList()));
    expectSame((await engine.readMarkup(doc, 1)).length, marks.length, 'marks left');
  });

  final flat = tempPath('flat.pdf');
  await open(to, (doc) async {
    await engine.flatten(doc);
    await engine.save(doc, flat);
  });
  await open(flat, (doc) async {
    expectSame((await engine.readFields(doc)).where((f) => f.isFillable).length, 0, 'fields after making it final');
    expectSame(
      (await engine.readMarkup(doc, 1)).where((m) => added.any((a) => a.id == m.id)).length,
      0,
      'marks after making it final',
    );
  });
  final finalOff = await _farthest(path, flat, to);
  expectSame(finalOff < 60, true, 'looks once final ($finalOff)');

  final small = tempPath('small.pdf');
  await engine.shrink(path, small, dpi: 150, quality: 70);
  expectSame(await open(small, (doc) async => doc.pages.length), pages, 'pages once smaller');
  final smallerOff = await _farthest(path, small, path);
  expectSame(smallerOff < 60, true, 'looks once smaller ($smallerOff)');
  await finishPdf(small, tight: true);
  final packedOff = await _farthest(path, small, path);
  expectSame(packedOff < 60, true, 'looks once packed ($packedOff)');
  if (File(small).lengthSync() > File(path).lengthSync() * 1.05 + 2000) {
    out.add('GREW|${File(path).lengthSync()} to ${File(small).lengthSync()}');
  }

  // Once more from the start, as a packed file is finished.
  await engine.shrink(path, small, dpi: 150, quality: 70);
  await finishPdf(small, password: 'river', tight: true);
  expectSame(await open(small, (doc) async => doc.pages.length, password: 'river'), pages, 'pages once locked');
  return out;
}

/// How far the first pages of two versions of the document [name] are apart as the app shows them, at the worst spot, once
/// seen from a little farther away. Keeps pictures of those far apart in the folder `SHOTS`, if there is one.
Future<int> _farthest(String name, String one, String other) async {
  Future<img.Image> look(String path) async {
    final doc = await PdfDocument.openFile(path), image = await snap(doc, 1, 'corpus');
    await doc.dispose();
    return image;
  }

  final a = await look(one), b = await look(other), x = _blurred(a), y = _blurred(b);
  final far = x.width != y.width || x.height != y.height
      ? 255
      : x.map((p) => (p.g - y.getPixel(p.x, p.y).g).abs().round()).reduce(max);
  if (Platform.environment['SHOTS'] case final shots? when far >= 60) {
    for (final (kind, image) in [('a', a), ('b', b)]) {
      File('$shots/${name.split('/').last}-$kind.png').writeAsBytesSync(img.encodePng(image));
    }
  }
  return far;
}

img.Image _blurred(img.Image of) => img.copyResize(
  of,
  width: max(1, of.width ~/ 6),
  height: max(1, of.height ~/ 6),
  interpolation: img.Interpolation.average,
);

Future<List<String>> _readScans(String path) async {
  const engine = Engine(testFonts);
  final out = <String>[], to = tempPath('read.pdf');
  String squeeze(String s) => s.replaceAll(RegExp(r'\s+'), '');

  Future<void> read(String kind, String from, PdfDocument real) async {
    final doc = await PdfDocument.openFile(from);
    try {
      final scanned = await engine.looksScanned(doc, 1), picture = await engine.drawForReading(doc, 1);
      final slipped = await engine.hasSlipped(doc, 1);
      final reading = await readPerfectly(real, 1, picture);
      final seen = reading.words.where((w) => w.text.trim().isNotEmpty).length;
      try {
        final added = await engine.addReadings(from: from, readings: [reading], to: to);
        out.add('$kind|scan: $scanned, beside: $slipped, $added of $seen words');
      } on EngineException catch (e) {
        return out.add('refused|$kind: $e');
      }
    } finally {
      await doc.dispose();
    }
    final off = await _farthest(path, to, from);
    out.add(off < 60 ? 'same' : 'DIFFERS|$kind, $off');
    final after = await PdfDocument.openFile(to);
    try {
      if (await engine.looksScanned(after, 1)) out.add('STILL|$kind looks like a scan');
      if (kind != 'scanned' || real.pages.first.rotation != PdfPageRotation.none) return;
      final want = squeeze((await real.pages.first.loadStructuredText()).fullText);
      final got = squeeze((await after.pages.first.loadStructuredText()).fullText);
      if (got.length < want.length * 0.9) out.add('LOST|${want.length - got.length} of ${want.length} letters');
    } finally {
      await after.dispose();
    }
  }

  final real = await PdfDocument.openFile(path);
  try {
    await read('as it is', path, real);
    await read('scanned', await scanOf(real, 1), real);
  } finally {
    await real.dispose();
  }
  return out;
}

/// Puts another document between the pages of this one, with a page turned, one twice and an empty one, and takes that
/// apart again.
List<String> _join((String, String, String) m) {
  final (path, other, to) = m;
  final count = withFile(path, pdf.FPDF_GetPageCount), out = <String>[];
  if (count > 40) return ['long|$count pages'];
  final all = '$to-all.pdf', part = '$to-part.pdf';
  arrangePages(
    from: path,
    plan: [
      for (var n = 1; n <= count; n++) PageSlot(n),
      PageSlot(1, file: other),
      const PageSlot(1, turns: 1),
      const PageSlot.blank(300, 400),
      const PageSlot(1),
    ],
    to: all,
  );
  void compare(String what, String made, int now, String from, int was) {
    final (x, y) = withFile(
      made,
      (a) => withFile(from, (b) => (drawPage(a, now, 1, marks: true), drawPage(b, was, 1, marks: true))),
    );
    final same = x.width == y.width && x.height == y.height;
    final off = same ? x.where((p) => (p.g - y.getPixel(p.x, p.y).g).abs() > 24).length : -1;
    out.add(off == 0 ? 'same' : 'DIFFERS|$what, $off pixels');
  }

  if (withFile(all, pdf.FPDF_GetPageCount) != count + 4) out.add('COUNT|');
  compare('first page', all, 1, path, 1);
  compare('last page', all, count, path, count);
  compare('from the other', all, count + 1, other, 1);
  // Pages are drawn here as if they had never been turned.
  compare('turned', all, count + 2, path, 1);
  int turns(String made, int n) => withFile(made, (doc) => withPage(doc, n, pdf.FPDFPage_GetRotation));
  if (turns(all, count + 2) != (turns(path, 1) + 1) & 3) out.add('TURN|');
  compare('repeated', all, count + 4, path, 1);

  arrangePages(from: all, plan: [PageSlot(count + 1), PageSlot(count)], to: part);
  compare('from the other, on its own', part, 1, other, 1);
  compare('last page, on its own', part, 2, path, count);
  // What the first page needs is there three times by now.
  final whole = File(path).lengthSync() * 3 + File(other).lengthSync();
  if (File(all).lengthSync() > whole * 1.1 + 20000) out.add('GREW|$whole to ${File(all).lengthSync()}');
  return out;
}

List<String> _pages((String, String) m) {
  final (path, to) = m;
  final count = withFile(path, pdf.FPDF_GetPageCount), out = <String>[];
  if (count > 40) return ['long|$count pages'];
  bool same(String made, int now, int was) => withFile(
    made,
    (a) => withFile(path, (b) {
      final x = drawPage(a, now, 1, marks: true), y = drawPage(b, was, 1, marks: true);
      return x.width == y.width && x.height == y.height && !x.any((p) => (p.g - y.getPixel(p.x, p.y).g).abs() > 24);
    }),
  );

  Map<int, PrintedWords> all(PrintedWords words) => {for (var n = 1; n <= count; n++) n: words};
  var from = path;
  for (final (i, (kind, words)) in [
    (PrintKind.numbers, all(const PrintedWords('1', place: PrintPlace.bottomRight))),
    (PrintKind.watermark, all(const PrintedWords('Draft', span: 0.6, angle: null, opacity: 0.25))),
    (PrintKind.numbers, all(const PrintedWords('Page 1', place: PrintPlace.bottomRight))),
    (PrintKind.watermark, const <int, PrintedWords>{}),
    (PrintKind.numbers, const <int, PrintedWords>{}),
  ].indexed) {
    printFile(from: from, kind: kind, words: words, to: '$to-$i.pdf', fonts: testFonts);
    from = '$to-$i.pdf';
  }
  out.add('${same(from, 1, 1) ? 'same' : 'DIFFERS'}|after printing and taking it off');

  final kept = [for (var n = count == 1 ? 1 : 2; n <= count; n += 2) n];
  arrangePages(from: path, plan: [for (final n in kept) PageSlot(n)], to: '$to-kept.pdf');
  out.add('${same('$to-kept.pdf', 1, kept.first) ? 'same' : 'DIFFERS'}|page ${kept.first} on its own');
  int lost(List<PdfOutlineNode> chapters, int pages) => chapters
      .map(
        (c) =>
            (c.dest != null && (c.dest!.pageNumber < 1 || c.dest!.pageNumber > pages) ? 1 : 0) +
            lost(c.children, pages),
      )
      .fold(0, (a, b) => a + b);
  final before = lost(withFile(path, readChapters), count);
  final after = lost(withFile('$to-kept.pdf', readChapters), kept.length);
  if (after > before) out.add('LOST|$after chapters lead nowhere, $before did before');

  wholePage(from: path, number: 1, to: '$to-whole.pdf');
  return out;
}

List<String> _rewrite((String, String) m) {
  final (path, to) = m;
  final pages = withFile(path, pdf.FPDF_GetPageCount), out = <String>[];
  for (var n = 1; n <= pages && n <= 2; n++) {
    final parts = withFile(path, (doc) => readParts(doc, n, testFonts));
    void attempt(String what, PageEdit edit) {
      try {
        editPage(from: path, edit: edit, to: to, fonts: testFonts);
        final same = withFile(to, (a) => withFile(path, (b) => looksTheSame(a, b, n, const [])));
        if (!same) _show(path, to, n, out.length);
        out.add('${same ? 'same' : 'DIFFERS'}|$n $what');
      } on EngineException catch (e) {
        out.add('refused|$n $what: $e');
      } catch (e, stack) {
        out.add('CRASH|$n $what: $e ${'$stack'.split('\n').take(4).join(' ')}');
      }
    }

    final step = (parts.texts.length / 8).ceil();
    for (var i = 0; i < parts.texts.length; i += step) {
      final t = parts.texts[i];
      attempt('text "${t.text.length > 40 ? t.text.substring(0, 40) : t.text}"', ChangeText(n, t));
      if (!t.canType || t.text.length < 3) continue;
      // Taking a letter off and putting it back sets the words anew.
      final cut = t.text.length ~/ 2;
      try {
        editPage(
          from: path,
          edit: ChangeText(n, t, text: t.text.replaceRange(cut, cut + 1, 'e')),
          to: to,
          fonts: testFonts,
        );
        out.add('typed|$n');
      } on EngineException catch (e) {
        out.add('untyped|$n "${t.text}": $e');
      } catch (e, stack) {
        out.add('CRASH|$n typing: $e ${'$stack'.split('\n').take(4).join(' ')}');
      }
    }
    for (final p in parts.pictures.take(3)) {
      attempt(
        'picture ${p.index}',
        ChangePicture(n, p, to: PdfRect(p.rect.left, p.rect.top, p.rect.right, p.rect.bottom)),
      );
    }
  }
  return out;
}
