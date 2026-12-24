import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:paddlefish/engine/engine.dart';
import 'package:paddlefish/engine/native.dart';
import 'package:paddlefish/engine/page_look.dart';
import 'package:paddlefish/engine/pictures.dart';

import 'support.dart';

/// The same small picture in the many ways that cameras, scanners, fax machines and apps store it.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(startEngine);

  File fixture(String name) => File('test/fixtures/pictures/$name');
  img.Image plain(String name) =>
      img.decodePng(fixture(name).readAsBytesSync())!.convert(format: img.Format.uint8, numChannels: 3);

  /// How far apart two pictures are on average, from 0 to 255.
  double apart(img.Image a, img.Image b) {
    if (a.width != b.width || a.height != b.height) return 255;
    var off = 0.0;
    for (final p in a) {
      final q = b.getPixel(p.x, p.y);
      off += (p.r - q.r).abs() + (p.g - q.g).abs() + (p.b - q.b).abs();
    }
    return off / (a.width * a.height * 3);
  }

  test('every kind of picture becomes a page that looks like it', () async {
    final files = Directory('test/fixtures/pictures').listSync().map((f) => f.uri.pathSegments.last).toList()..sort();
    final path = tempPath('picture.pdf');
    for (final name in files) {
      // Only phones read this one.
      if (name.endsWith('.heic')) continue;
      final found = await preparePictures(fixture(name).readAsBytesSync());
      expect(found, hasLength(name == 'pages.tif' ? 3 : 1), reason: name);
      await const Engine(testFonts).fromPictures(found, path);
      final looks = withFile(path, (doc) {
        final width = withPage(doc, 1, (page) => pdf.FPDF_GetPageWidthF(page));
        return [for (var n = 1; n <= found.length; n++) drawPage(doc, n, 96 / width)];
      });
      final expected = switch (name) {
        'pages.tif' => ['color.png', 'gray.png', 'bw.png'],
        _ when name.startsWith('bw') => ['bw.png'],
        _ when name.startsWith('gray') => ['gray.png'],
        _ => ['color.png'],
      };
      for (final (i, look) in looks.indexed) {
        // Readers mix the four inks of a printer in slightly different ways.
        final most = name.startsWith('inks') ? 45 : 6;
        final off = apart(look, plain(expected[i]));
        if (off >= most) img.encodePngFile('build/$name-$i.png', look);
        expect(off, lessThan(most), reason: '$name, page ${i + 1}');
      }
    }
  });

  test('a photo that is fine goes in untouched, and a large one gets smaller', () async {
    final photo = img.Image(width: 400, height: 300);
    for (final p in photo) {
      p.setRgb(p.x * 255 ~/ 400, p.y * 255 ~/ 300, (p.x * p.y) & 255);
    }
    final fine = img.encodeJpg(photo);
    expect((await preparePicture(fine))!.bytes, same(fine));
    final large = await preparePicture(img.encodeJpg(img.copyResize(photo, width: 4000)));
    expect((large!.width, large.height), (3000, 2250));
  });

  test('a screenshot stays sharp, and a photo gets small', () async {
    bool isPng(Picture? p) => p!.bytes[0] == 0x89;
    final shot = img.fill(img.Image(width: 500, height: 800), color: img.ColorRgb8(250, 250, 250));
    img.drawString(shot, 'Tide table', font: img.arial48, x: 40, y: 60, color: img.ColorRgb8(20, 40, 60));
    expect(isPng(await preparePicture(img.encodePng(shot))), isTrue);
    expect(isPng(await preparePicture(fixture('gray.png').readAsBytesSync())), isFalse);
  });

  test('what is no picture, or a broken one, is not read', () async {
    final whole = fixture('lzw.tif').readAsBytesSync();
    for (final bytes in ['Hello'.codeUnits, <int>[], whole.sublist(0, 9), whole.sublist(0, 60)]) {
      expect(await preparePictures(Uint8List.fromList(bytes)), isEmpty);
    }
  });
}
