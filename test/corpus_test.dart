import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:paddlefish/engine/edit_engine.dart';
import 'package:paddlefish/engine/native.dart';
import 'package:paddlefish/engine/page_look.dart';
import 'package:paddlefish/engine/page_parts.dart';
import 'package:pdfrx_engine/pdfrx_engine.dart' show PdfRect;

import 'engine/support.dart';

/// Writes parts of every document in a folder anew without changing them. Each page has to come out looking the same.
///
///     CORPUS=~/pdfs flutter test test/corpus_test.dart
void main() {
  final folder = Platform.environment['CORPUS'];

  test(
    'rewrites real documents without a trace',
    skip: folder == null ? 'Set CORPUS to a folder of PDFs' : false,
    () async {
      await startEngine();
      final files = [
        for (final f in Directory(folder!).listSync(recursive: true).whereType<File>())
          if (f.path.toLowerCase().endsWith('.pdf') && f.lengthSync() < 4e6) f.path,
      ]..sort();
      final tally = <String, int>{};
      for (final path in files) {
        stdout.writeln('FILE ${path.substring(folder.length)}');
        try {
          final results = await onEngine(_rewrite, (path, tempPath('corpus.pdf'))).timeout(const Duration(minutes: 2));
          for (final r in results) {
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
    },
    timeout: const Timeout(Duration(hours: 2)),
  );
}

List<String> _rewrite((String, String) m) {
  final (path, to) = m;
  final pages = withFile(path, pdf.FPDF_GetPageCount), out = <String>[];
  for (var n = 1; n <= pages && n <= 2; n++) {
    final parts = withFile(path, (doc) => readParts(doc, n));
    void attempt(String what, PageEdit edit) {
      try {
        editPage(from: path, edit: edit, to: to, fonts: testFonts);
        final same = withFile(to, (a) => withFile(path, (b) => looksTheSame(a, b, n, const [])));
        final shots = Platform.environment['SHOTS'];
        if (!same && shots != null) {
          final name = '$shots/${path.split('/').last}-$n-${out.length}';
          withFile(path, (b) => File('$name-a.png').writeAsBytesSync(img.encodePng(drawPage(b, n, 1.5))));
          withFile(to, (a) => File('$name-b.png').writeAsBytesSync(img.encodePng(drawPage(a, n, 1.5))));
        }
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
