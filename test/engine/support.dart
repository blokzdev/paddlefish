import 'dart:io';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:paddlefish/engine/fonts.dart';
import 'package:pdfrx_engine/pdfrx_engine.dart';

const testFonts = FontPaths(
  sans: 'assets/fonts/NotoSans-Regular.ttf',
  serif: 'assets/fonts/NotoSerif-Regular.ttf',
  hand: 'assets/fonts/Caveat-Medium.ttf',
);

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
