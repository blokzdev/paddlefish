/// Paper the way people photograph it, drawn, so that every word on it is known.
library;

import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

import '../test/engine/support.dart' show seenAs;

const papers = [
  Paper('a creased letter', _letter, font: 'Tinos', size: 40, isCreased: true),
  Paper('a letter in bad light', _letter, font: 'Arimo', size: 36, light: 0.35),
  Paper('small print in two columns', _print, font: 'Tinos', size: 28, columns: 2, tilt: 0.25),
  Paper('a receipt', _receipt, font: 'Cousine', size: 40, sheet: Size(1000, 1900), isCreased: true),
  Paper('a page seen from the side', _letter, font: 'Tinos', size: 40, tilt: 0.7),
];

/// A sheet with [text] on it, on a dark table.
class Paper {
  const Paper(
    this.name,
    this.text, {
    required this.font,
    required this.size,
    this.sheet = const Size(1700, 2200),
    this.columns = 1,
    this.isCreased = false,
    this.light = 1,
    this.tilt = 0.4,
  });
  final String name, text, font;
  final double size;
  final Size sheet;
  final int columns;
  final bool isCreased;

  /// How bright it is at the bright end. At the other it is half that.
  final double light;

  /// How far the camera leans back, in radians.
  final double tilt;

  Iterable<String> get words => RegExp(r'\S+').allMatches(text).map((m) => m[0]!);

  Future<img.Image> photograph() async {
    const photo = Size(2448, 3264);
    final all = Offset.zero & photo;
    final recorder = ui.PictureRecorder(), canvas = Canvas(recorder)..drawColor(const Color(0xff4a3a2e), BlendMode.src);
    // The sheet is turned a little, then leans away from a camera above its middle.
    final corners = [
      for (final (x, y) in const [(-1, -1), (1, -1), (1, 1), (-1, 1)])
        () {
          final w = x * sheet.width / 2, h = y * sheet.height / 2;
          final u = w * cos(0.08) - h * sin(0.08), v = w * sin(0.08) + h * cos(0.08);
          final far = 1 - v * sin(tilt) / 3600;
          return (photo.width / 2 + u / far, photo.height / 2 + v * cos(tilt) / far);
        }(),
    ];
    final [a, b, c, d, e, f, g, h] = seenAs(corners);
    final Size(:width, :height) = sheet;
    canvas
      ..save()
      ..transform(
        Float64List.fromList([
          a / width,
          d / width,
          0,
          g / width,
          b / height,
          e / height,
          0,
          h / height,
          0,
          0,
          1,
          0,
          c,
          f,
          0,
          1,
        ]),
      )
      ..drawRect(Offset.zero & sheet, Paint()..color = const Color(0xfff4f1ea));
    const edge = 130.0, between = 70.0;
    final wide = (width - edge * 2 - between * (columns - 1)) / columns, parts = text.trim().split('\n\n');
    final each = (parts.length / columns).ceil();
    for (var i = 0; i < columns; i++) {
      TextPainter(
          text: TextSpan(
            text: parts.skip(i * each).take(each).join('\n\n'),
            style: TextStyle(fontFamily: font, fontSize: size, height: 1.35, color: const Color(0xff26262a)),
          ),
          textDirection: TextDirection.ltr,
        )
        ..layout(maxWidth: wide)
        ..paint(canvas, Offset(edge + i * (wide + between), edge));
    }
    if (isCreased) {
      // A fold is dark on one side and bright on the other.
      void fold(Rect dark, Rect bright, Alignment from, Alignment to) {
        for (final (rect, color, begin, end) in [
          (dark, const Color(0xff000000), from, to),
          (bright, const Color(0xffffffff), to, from),
        ]) {
          final shades = LinearGradient(begin: begin, end: end, colors: [color.withAlpha(0), color.withAlpha(75)]);
          canvas.drawRect(rect, Paint()..shader = shades.createShader(rect));
        }
      }

      for (final at in [height / 3, height * 2 / 3]) {
        fold(
          Rect.fromLTRB(0, at - 70, width, at),
          Rect.fromLTRB(0, at, width, at + 40),
          Alignment.topCenter,
          Alignment.bottomCenter,
        );
      }
      fold(
        Rect.fromLTRB(width / 2 - 60, 0, width / 2, height),
        Rect.fromLTRB(width / 2, 0, width / 2 + 40, height),
        Alignment.centerLeft,
        Alignment.centerRight,
      );
    }
    canvas.restore();
    Color gray(double light) => Color.from(alpha: 1, red: light, green: light, blue: light * 0.94);
    canvas.drawRect(
      all,
      Paint()
        ..blendMode = BlendMode.multiply
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [gray(light), gray(light / 2)],
        ).createShader(all),
    );
    // The less light, the more grain.
    final chance = Random(7),
        grain = Float32List.fromList([
          for (var i = 0; i < 120000; i++) ...[chance.nextDouble() * photo.width, chance.nextDouble() * photo.height],
        ]);
    canvas.drawRawPoints(
      ui.PointMode.points,
      grain,
      Paint()
        ..strokeWidth = 2
        ..color = const Color(0xff808080).withAlpha((40 * (1.2 - light)).round()),
    );
    final image = await recorder.endRecording().toImage(photo.width.round(), photo.height.round());
    final pixels = await image.toByteData();
    return img.Image.fromBytes(
      width: image.width,
      height: image.height,
      bytes: pixels!.buffer,
      numChannels: 4,
    ).convert(numChannels: 3);
  }
}

const _letter = '''
Harbor Street Library
12 Quay Road, Fairview

Dear members,

The reading room opens again on Monday, the third of March, after three weeks of repairs. New shelves have arrived, and the lighting above every table was replaced.

Please bring your membership card. Questions can be sent to library@example.com or asked at the desk before the weekend. The telephone number is (555) 014-2277.

On the evening before, we show the old photographs of the harbor that were found behind the panels, among them the ferry of 1912 and the fish market. Coffee and cake cost nothing, but a small gift for the roof is welcome.

With thanks for your patience,
Rosalind Achterberg''';

const _print = '''
1. The boat is handed over clean, with a full tank and all lines, fenders, vests and papers named in the list. Whoever rents it checks this list before leaving the harbor and signs it.

2. The rent covers the hours between nine in the morning and six in the evening. Each further hour costs a tenth of the daily rent. Weather that keeps the boat in the harbor for more than half of the day is a reason to pay half.

3. Nobody may steer the boat who has drunk alcohol or is younger than eighteen. Children under twelve wear a vest at all times, also while the boat lies at the pier.

4. Damage is reported at once by telephone, however small it seems. The deposit of 250.00 is returned within seven days, less the cost of repairs that are shown to be needed.

5. The boat stays between the two lighthouses. Towing other boats, fishing with nets and landing on the bird island are not allowed at any time of the year.

6. If one of these rules turns out to be void, the others stay as they are. Changes are made in writing. The court of the town in which the harbor lies decides in case of a dispute.''';

const _receipt = '''
HARBOR STREET BAKERY
12 Quay Road, Fairview

Sourdough bread      4.50
Seeded rolls x6      5.40
Apple cake           3.80
Filter coffee x2     5.00

Subtotal            18.70
Sales tax            1.31
TOTAL               20.01

Paid by card ending 4417
March 3, 08:42, till 2

Thank you for your visit''';
