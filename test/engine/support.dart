import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:collection/collection.dart';
import 'package:flutter_test/flutter_test.dart' show fail;
import 'package:image/image.dart' as img;
import 'package:paddlefish/engine/engine.dart';
import 'package:paddlefish/engine/plain_pdf.dart';
import 'package:paddlefish/engine/pictures.dart';
import 'package:pdfrx_engine/pdfrx_engine.dart' hide PdfPoint;

const testFonts = FontPaths('assets/fonts');

final _dir = Directory.systemTemp.createTempSync('paddlefish_test');
String tempPath(String name) => '${_dir.path}/$name';

/// The path of a page with [code] on it, written in Helvetica, which it calls F1. [size] is stated on the page, or
/// [forAll] the pages there could be. Object 6 and on are [more].
String written(
  String code, {
  String size = '/MediaBox[0 0 612 792]',
  bool forAll = false,
  List<String> more = const [],
}) => assembled([
  '<</Type/Catalog/Pages 2 0 R>>',
  '<</Type/Pages/Kids[3 0 R]/Count 1${forAll ? size : ''}>>',
  '<</Type/Page/Parent 2 0 R${forAll ? '' : size}/Contents 4 0 R/Resources<</Font<</F1 5 0 R>>>>>>',
  '<</Length ${code.length}>>stream\n$code\nendstream',
  '<</Type/Font/Subtype/Type1/BaseFont/Helvetica/Encoding/WinAnsiEncoding>>',
  ...more,
]);

/// The path of a file made of these objects, the first of which is number 1 and the catalog.
String assembled(List<String> parts) {
  final out = StringBuffer('%PDF-1.7\n'), places = <int>[];
  for (final (i, p) in parts.indexed) {
    places.add(out.length);
    out.write('${i + 1} 0 obj$p\nendobj\n');
  }
  final table = out.length;
  out.write('xref\n0 ${parts.length + 1}\n0000000000 65535 f \n');
  for (final p in places) {
    out.write('${'$p'.padLeft(10, '0')} 00000 n \n');
  }
  out.write('trailer<</Size ${parts.length + 1}/Root 1 0 R>>\nstartxref\n$table\n%%EOF');
  final path = tempPath('written.pdf');
  File(path).writeAsStringSync('$out');
  return path;
}

Future<void> startEngine() => pdfrxInitialize(tmpPath: _dir.path);

/// The path of two pages with a form. The answers "Private Person", on page 1, and "Shared Secret", on both, stand one level
/// above the boxes that show them. "Hidden rate" is in no box at all. [twice] adds the second copy that only Acrobat reads, and the permit that comes with it.
String formWithParents({bool twice = false}) {
  const font = '/Resources<</Font<</F1 5 0 R>>>>', widget = '/Type/Annot/Subtype/Widget/F 4/Rect';
  String stream(String rest, String code) => '<<$rest/Length ${code.length}>>stream\n$code\nendstream';
  String look(String words) =>
      stream('/Type/XObject/Subtype/Form/BBox[0 0 200 30]$font', '/Tx BMC BT /F1 12 Tf 2 10 Td ($words) Tj ET EMC');
  String page(int contents, String marks) =>
      '<</Type/Page/Parent 2 0 R/MediaBox[0 0 300 300]$font/Contents $contents 0 R/Annots[$marks]>>';
  return assembled([
    '<</Type/Catalog/Pages 2 0 R/AcroForm<</Fields[8 0 R 11 0 R 15 0 R]/DR<</Font<</F1 5 0 R>>>>/DA(/F1 12 Tf 0 g)'
        '${twice ? '/XFA 16 0 R>>/Perms<</UR3 17 0 R>>>>' : '>>>>'}',
    '<</Type/Pages/Kids[3 0 R 4 0 R]/Count 2>>',
    page(6, '9 0 R 12 0 R'),
    page(7, '13 0 R'),
    '<</Type/Font/Subtype/Type1/BaseFont/Helvetica/Encoding/WinAnsiEncoding>>',
    stream('', 'BT /F1 12 Tf 30 270 Td (First page) Tj ET'),
    stream('', 'BT /F1 12 Tf 30 270 Td (Second page) Tj ET'),
    '<</FT/Tx/T(name)/V(Private Person)/DV(Private Default)/Kids[9 0 R]>>',
    '<<$widget[30 200 230 230]/Parent 8 0 R/P 3 0 R/AP<</N 10 0 R>>>>',
    look('Private Person'),
    '<</FT/Tx/T(both)/V(Shared Secret)/Kids[12 0 R 13 0 R]>>',
    '<<$widget[30 140 230 170]/Parent 11 0 R/P 3 0 R/AP<</N 14 0 R>>>>',
    '<<$widget[30 140 230 170]/Parent 11 0 R/P 4 0 R/AP<</N 14 0 R>>>>',
    look('Shared Secret'),
    '<</FT/Tx/T(rate)/V(Hidden rate)>>',
    if (twice) ...[stream('', '<xdp>Second copy</xdp>'), '<</Type/Sig/Reason(Permit)>>'],
  ]);
}

/// Everything in the file that could be read, however it is packed.
String everythingIn(String path) {
  final out = StringBuffer(), file = PlainPdf.parse(File(path).readAsBytesSync());
  void read(Object? value) {
    switch (value) {
      case final Map<String, Object> m:
        m.forEach((k, v) => read(v));
      case final List<Object> l:
        l.forEach(read);
      case final PdfText t:
        out.writeln(t.words);
      case PdfData(:final dict):
        read(dict);
        if ('${dict['/Subtype']}' == '/Image') return;
        out.writeln(latin1.decode(file.unpack(value) ?? fail('The test cannot read ${dict['/Filter']}')));
    }
  }

  read(file.trailer);
  file.objects.values.forEach(read);
  return '$out';
}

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

/// The picture of page [n] that the last [scanOf] took. A file of its own, as other tests take theirs at the same time.
String scannedPage(int n) => tempPath('read-source-$n.png');

/// The first pages of [real] as pictures, in a document of their own.
Future<String> scanOf(PdfDocument real, int pages, {double tilt = 0}) async {
  final path = tempPath('scan-$tilt.pdf'), pictures = <Picture>[];
  for (var n = 1; n <= pages; n++) {
    final seen = await snap(real, n, 'read-source-$n', scale: 2);
    File(scannedPage(n)).writeAsBytesSync(img.encodePng(seen));
    var image = seen.convert(numChannels: 3);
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
      SeenWord(
        m[0]!,
        line,
        [
          for (final (x, y) in [
            (box.left, box.top),
            (box.right, box.top),
            (box.right, box.bottom),
            (box.left, box.bottom),
          ]) ...[
            cx + (x * scale - cx) * cos(tilt) - ((page.height - y) * scale - cy) * sin(tilt),
            cy + (x * scale - cx) * sin(tilt) + ((page.height - y) * scale - cy) * cos(tilt),
          ],
        ],
        [
          for (final box in text.charRects.sublist(m.start, m.end))
            (
              cx +
                  ((box.left + box.right) / 2 * scale - cx) * cos(tilt) -
                  ((page.height - (box.top + box.bottom) / 2) * scale - cy) * sin(tilt),
              cy +
                  ((box.left + box.right) / 2 * scale - cx) * sin(tilt) +
                  ((page.height - (box.top + box.bottom) / 2) * scale - cy) * cos(tilt),
            ),
        ],
      ),
    );
  }
  return PageReading(picture, words);
}

/// [reading] by a reader that takes every second space for none.
PageReading runTogether(ScanPicture picture, PageReading reading) {
  final words = <SeenWord>[];
  for (final (i, w) in reading.words.indexed) {
    final before = words.lastOrNull;
    if (i.isEven || before == null || before.line != w.line) {
      words.add(w);
      continue;
    }
    final [ax, ay, _, _, _, _, dx, dy] = before.corners;
    final [_, _, bx, by, cx, cy, _, _] = w.corners;
    words.last = SeenWord(
      before.text + w.text,
      w.line,
      [ax, ay, bx, by, cx, cy, dx, dy],
      [...before.letters, ...w.letters],
    );
  }
  return PageReading(picture, words);
}

/// [reading] the way some scanners write it down: whatever stands together too wide, and a little too high.
PageReading slipped(ScanPicture picture, PageReading reading) => PageReading(picture, [
  for (final part in reading.words.splitBetween(
    (a, b) => a.line != b.line || b.corners[0] - a.corners[2] > a.corners[7] - a.corners[1],
  ))
    for (final w in part)
      SeenWord(w.text, w.line, [
        for (final (i, v) in w.corners.indexed)
          i.isEven
              ? part.first.corners[0] + (v - part.first.corners[0]) * 1.35
              : v - (w.corners[7] - w.corners[1]) * 0.3,
      ]),
]);

/// How a sheet is seen whose corners are at [corners], clockwise. With x and y from 0 to 1 on the sheet, the photo has it at
/// (a x + b y + c, d x + e y + f) / (g x + h y + 1).
List<double> seenAs(List<(double, double)> corners) {
  final [p, q, r, s] = corners;
  final ex = p.$1 - q.$1 + r.$1 - s.$1, ey = p.$2 - q.$2 + r.$2 - s.$2;
  final ax = q.$1 - r.$1, ay = q.$2 - r.$2, bx = s.$1 - r.$1, by = s.$2 - r.$2, size = ax * by - bx * ay;
  final g = (ex * by - bx * ey) / size, h = (ax * ey - ex * ay) / size;
  final a = q.$1 - p.$1 + g * q.$1, b = s.$1 - p.$1 + h * s.$1;
  final d = q.$2 - p.$2 + g * q.$2, e = s.$2 - p.$2 + h * s.$2;
  return [a, b, p.$1, d, e, p.$2, g, h];
}

/// A photo of the page that is the picture at [page], lying on a table with its corners at [on], which are shares of the
/// photo. The light falls in from the left.
File photoOfPaper(
  String page,
  String to, {
  List<(double, double)> on = const [(0.2, 0.12), (0.74, 0.16), (0.82, 0.9), (0.12, 0.84)],
  int width = 1500,
  int height = 1800,
  (int, int, int) table = (112, 78, 52),
}) {
  final sheet = img.decodeImage(File(page).readAsBytesSync())!.convert(format: img.Format.uint8, numChannels: 3);
  final photo = img.Image(width: width, height: height), chance = Random(7);
  final [a, b, c, d, e, f, g, h] = seenAs([for (final (x, y) in on) (x * width, y * height)]);
  for (final dot in photo) {
    final x = dot.x.toDouble(), y = dot.y.toDouble();
    final z = (d * h - e * g) * x + (b * g - a * h) * y + a * e - b * d;
    final u = ((e - f * h) * x + (c * h - b) * y + b * f - c * e) / z;
    final v = ((f * g - d) * x + (a - c * g) * y + c * d - a * f) / z;
    final light = 1.0 - 0.35 * x / width, grain = chance.nextInt(8);
    if (u >= 0 && u < 1 && v >= 0 && v < 1) {
      final seen = sheet.getPixelInterpolate(
        u * (sheet.width - 1),
        v * (sheet.height - 1),
        interpolation: img.Interpolation.linear,
      );
      dot.setRgb(seen.r * 0.9 * light, seen.g * 0.88 * light, seen.b * 0.84 * light);
    } else {
      dot.setRgb((table.$1 + grain) * light, (table.$2 + grain) * light, (table.$3 + grain) * light);
    }
  }
  return File(to)
    ..createSync(recursive: true)
    ..writeAsBytesSync(img.encodeJpg(photo, quality: 92));
}
