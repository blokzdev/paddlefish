import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:paddlefish/engine/engine.dart';
import 'package:paddlefish/engine/pictures.dart';
import 'package:pdfrx_engine/pdfrx_engine.dart' hide PdfPoint;

const testFonts = FontPaths('assets/fonts');

final _dir = Directory.systemTemp.createTempSync('paddlefish_test');
String tempPath(String name) => '${_dir.path}/$name';

Future<void> startEngine() => pdfrxInitialize(tmpPath: _dir.path);

/// Renders a page to `build/shots/engine/<name>.png` so a person can look at it, and returns the pixels.
Future<img.Image> snap(PdfDocument doc, int page, String name, {double scale = 1}) async {
  final p = doc.pages[page - 1];
  final r = (await p.render(fullWidth: p.width * scale, fullHeight: p.height * scale, backgroundColor: 0xFFFFFFFF))!;
  final image = img.Image.fromBytes(
    width: r.width,
    height: r.height,
    bytes: Uint8List.fromList(r.pixels).buffer,
    order: img.ChannelOrder.bgra,
    numChannels: 4,
  );
  r.dispose();
  File('build/shots/engine/$name.png')
    ..createSync(recursive: true)
    ..writeAsBytesSync(img.encodePng(image));
  return image;
}

/// The first pages of [real] as pictures, in a document of their own.
Future<String> scanOf(PdfDocument real, int pages, {double tilt = 0}) async {
  final path = tempPath('scan-$tilt.pdf'), pictures = <Picture>[];
  for (var n = 1; n <= pages; n++) {
    var image = (await snap(real, n, 'read-source-$n', scale: 2)).convert(numChannels: 3);
    if (tilt != 0) {
      final w = image.width, h = image.height;
      image = img.copyRotate(image..backgroundColor = img.ColorRgb8(255, 255, 255), angle: tilt * 180 / pi);
      image = img.copyCrop(image, x: (image.width - w) ~/ 2, y: (image.height - h) ~/ 2, width: w, height: h);
    }
    pictures.add((bytes: img.encodeJpg(image, quality: 85), width: image.width, height: image.height));
  }
  await const Engine(testFonts).fromPictures(pictures, path);
  return path;
}

/// Stands in for the phone's text reader: knows what page [n] of [real] says, and reports it as seen in [picture].
Future<PageReading> readPerfectly(PdfDocument real, int n, ScanPicture picture, {double tilt = 0}) async {
  final text = await real.pages[n - 1].loadStructuredText(), page = real.pages[n - 1];
  final scale = picture.width / page.width, words = <SeenWord>[];
  var line = 0, last = 0;
  for (final m in RegExp(r'\S+').allMatches(text.fullText)) {
    if (text.fullText.substring(last, m.start).contains('\n')) line++;
    last = m.end;
    final box = text.charRects.sublist(m.start, m.end).reduce((a, b) => a.merge(b));
    final (cx, cy) = (picture.width / 2, picture.height / 2);
    words.add(
      SeenWord(m[0]!, line, [
        for (final (x, y) in [
          (box.left, box.top),
          (box.right, box.top),
          (box.right, box.bottom),
          (box.left, box.bottom),
        ]) ...[
          cx + (x * scale - cx) * cos(tilt) - ((page.height - y) * scale - cy) * sin(tilt),
          cy + (x * scale - cx) * sin(tilt) + ((page.height - y) * scale - cy) * cos(tilt),
        ],
      ]),
    );
  }
  return PageReading(picture, words);
}
