import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:paddlefish/engine/paper.dart';
import 'package:paddlefish/engine/paper_finder.dart';
import 'package:pdfrx_engine/pdfrx_engine.dart';

import 'support.dart';

/// What was measured on real photos is in docs/NOTES.md. These make sure that it stays that way.
void main() {
  final finder = PaperFinder(File('assets/paper/corners.net').readAsBytesSync());
  late String page;
  setUpAll(() async {
    await startEngine();
    await scanOf(await PdfDocument.openFile('test/fixtures/report.pdf'), 1);
    page = 'build/shots/engine/read-source-1.png';
  });

  img.Image look(List<(double, double)> on, {(int, int, int) table = (112, 78, 52)}) =>
      img.decodeJpg(photoOfPaper(page, 'build/shots/engine/paper.jpg', on: on, table: table).readAsBytesSync())!;

  void expectAt(Corners? found, List<(double, double)> on, {double within = 0.008}) {
    expect(found, isNotNull);
    for (final (i, (x, y)) in on.indexed) {
      expect(found![i].distanceTo(Point(x, y)), lessThan(within), reason: 'corner $i of $found');
    }
  }

  test('finds a sheet that lies at a slant, and gives it back its shape', () {
    // A4, as a phone sees it that is tilted towards it and turned a little.
    List<(double, double)> seen({required double tilt, required double turn}) => [
      for (final (x, y) in const [(-0.5, -0.7071), (0.5, -0.7071), (0.5, 0.7071), (-0.5, 0.7071)])
        () {
          final u = x * cos(turn) - y * sin(turn), v = x * sin(turn) + y * cos(turn);
          final away = 1.75 - v * sin(tilt), focus = 0.8 * 1800;
          return (0.5 + focus * u / away / 1500, 0.5 + focus * v * cos(tilt) / away / 1800);
        }(),
    ];
    for (final (tilt, turn) in const [(0.5, 0.1), (0.8, -0.15), (0.3, 0.3)]) {
      final on = seen(tilt: tilt, turn: turn), photo = look(on), found = finder.find(photo)?.corners;
      expectAt(found, on);
      final flat = flatten(photo, found!);
      expect(flat.height / flat.width, closeTo(1.4142, 0.002), reason: 'tilted by $tilt');
    }
  });

  test('a sheet seen from above keeps the shape of known paper', () {
    // A4 across a photo of 1500 by 1800.
    const wide = 900 / 1500, high = 900 * 1.42 / 1800;
    const on = [(0.2, 0.15), (0.2 + wide, 0.15), (0.2 + wide, 0.15 + high), (0.2, 0.15 + high)];
    final photo = look(on), found = finder.find(photo)?.corners;
    expectAt(found, on);
    final flat = flatten(photo, found!);
    expect(flat.height / flat.width, closeTo(1.4142, 0.002));
  });

  test('makes the paper white where there is a shadow, and leaves it alone if asked to', () {
    const on = [(0.12, 0.08), (0.86, 0.09), (0.9, 0.93), (0.09, 0.9)];
    final photo = look(on), found = finder.find(photo)!.corners;
    int darkest(img.Image flat) => [
      // Along the margins, where nothing is printed.
      for (final u in const [0.02, 0.98])
        for (var v = 0.1; v < 0.9; v += 0.05)
          flat.getPixel((u * flat.width).floor(), (v * flat.height).floor()).g.toInt(),
    ].reduce(min);
    expect(darkest(flatten(photo, found)), greaterThan(245));
    expect(darkest(flatten(photo, found, clean: false)), lessThan(180));
  });

  test('is sure of white paper on a white table, and not of paper under other things', () {
    const on = [(0.15, 0.12), (0.84, 0.1), (0.88, 0.9), (0.11, 0.88)];
    final pale = look(on, table: (208, 203, 193)), seen = finder.find(pale)!;
    expectAt(seen.corners, on);
    expect(seen.isSure, isTrue);
    final covered = look(on);
    for (final (x, y) in on) {
      for (final (dx, dy) in const [(0.0, 0.0), (0.2, 0.0), (0.0, 0.25), (-0.2, 0.0), (0.0, -0.25)]) {
        final color = img.ColorRgb8(150, 60, 60), at = ((x + dx) * 1500).round();
        img.fillCircle(covered, x: at, y: ((y + dy) * 1800).round(), radius: 110, color: color);
      }
    }
    expect(finder.find(covered)?.isSure ?? false, isFalse);
  });

  test('tells print that is blurred from print that is not, and from an empty page', () {
    const on = [(0.12, 0.08), (0.86, 0.09), (0.9, 0.93), (0.09, 0.9)];
    final photo = look(on), corners = finder.find(photo)!.corners;
    expect(looksBlurred(flatten(photo, corners, clean: false)), isFalse);
    expect(looksBlurred(flatten(img.gaussianBlur(photo, radius: 12), corners, clean: false)), isTrue);
    expect(looksBlurred(img.Image(width: 900, height: 1200)..clear(img.ColorRgb8(210, 205, 200))), isFalse);
  });

  test('finds nothing where there is no paper', () {
    final table = img.Image(width: 1200, height: 900);
    for (final p in table) {
      p.setRgb(110 + (p.x * 7 + p.y * 3) % 9, 80 + p.x % 5, 50);
    }
    expect(finder.find(table)?.isSure ?? false, isFalse);
    expect(finder.find(img.Image(width: 40, height: 30)), isNull);
    // It can still be made into a page.
    expect(flatten(table, wholePhoto).width, 1200);
  });

  test('does not take writing for a sheet where paper fills the photo', () {
    // The writing of a receipt, askew on paper that goes on to all sides.
    final photo = img.decodeImage(File('tool/try/paper/2-receipt.jpg').readAsBytesSync())!;
    expect(finder.find(photo), isNull);
  });

  test('knows which corners a sheet can have', () {
    expect(isSheet(wholePhoto), isTrue);
    expect(isSheet(const [Point(0, 0), Point(1, 0), Point(0.2, 0.2), Point(0, 1)]), isFalse);
    expect(isSheet(const [Point(1, 0), Point(0, 0), Point(0, 1), Point(1, 1)]), isFalse);
  });
}
