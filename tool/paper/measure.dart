/// How well findPaper does on photos whose true corners are known.
///
///     dart run tool/paper/measure.dart folder    # with truth.json: [{file, corners: [[x, y] x 4]}]
///
/// Prints how much of the found and the true shape overlap (1 is perfect), for every group of files with the same start.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:image/image.dart' as img;
import 'package:paddlefish/engine/paper.dart';

Future<void> main(List<String> args) async {
  final folder = args.first, every = int.parse(args.elementAtOrNull(1) ?? '1');
  final all = (jsonDecode(File('$folder/truth.json').readAsStringSync()) as List).cast<Map>();
  final photos = [for (var i = 0; i < all.length; i += every) all[i]];
  const parts = 4;
  final done = (await Future.wait([
    for (var part = 0; part < parts; part++)
      Isolate.run(() => [for (var i = part; i < photos.length; i += parts) _one(folder, photos[i])]),
  ])).expand((r) => r).toList()..sort((a, b) => a.overlap.compareTo(b.overlap));
  final groups = <String, List<double>>{};
  for (final r in done) {
    (groups[r.file.split('-').first] ??= []).add(r.overlap);
  }
  String share(List<double> of, double from) => '${(100 * of.where((o) => o >= from).length / of.length).round()} %';
  for (final MapEntry(key: name, value: of) in {
    ...groups,
    'all': [for (final r in done) r.overlap],
  }.entries) {
    final mean = of.reduce((a, b) => a + b) / of.length;
    stdout.writeln(
      '$name: ${of.length} photos, mean ${mean.toStringAsFixed(3)}, over 0.9 ${share(of, 0.9)}, over 0.97 ${share(of, 0.97)}',
    );
  }
  stdout.writeln('${done.map((r) => r.time).reduce((a, b) => a + b) ~/ done.length} ms each');
  for (final r in done.where((r) => r.overlap < 0.9).take(40)) {
    stdout.writeln('${r.overlap.toStringAsFixed(2)} ${r.file} ${r.found}');
  }
}

({String file, double overlap, int time, String found}) _one(String folder, Map photo) {
  final image = img.decodeImage(File('$folder/${photo['file']}').readAsBytesSync())!, watch = Stopwatch()..start();
  final found = findPaper(image), w = image.width - 1, h = image.height - 1;
  final time = watch.elapsedMilliseconds;
  final truth = [for (final [num x, num y] in (photo['corners'] as List).cast<List>()) Point(x / w, y / h)];
  return (
    file: photo['file'] as String,
    overlap: found == null ? 0 : _overlap(found, truth),
    time: time,
    found: found == null ? 'nothing' : found.map((p) => '${(p.x * w).round()},${(p.y * h).round()}').join(' '),
  );
}

/// What two shapes have in common, as a share of what they cover together. Counted on a grid.
double _overlap(List<Point<double>> a, List<Point<double>> b) {
  bool holds(List<Point<double>> shape, double x, double y) {
    var inside = false;
    for (var i = 0, j = 3; i < 4; j = i++) {
      final p = shape[i], q = shape[j];
      if ((p.y > y) != (q.y > y) && x < (q.x - p.x) * (y - p.y) / (q.y - p.y) + p.x) inside = !inside;
    }
    return inside;
  }

  var both = 0, any = 0;
  for (var y = 0.0005; y < 1; y += 0.002) {
    for (var x = 0.0005; x < 1; x += 0.002) {
      final one = holds(a, x, y), other = holds(b, x, y);
      if (one && other) both++;
      if (one || other) any++;
    }
  }
  return any == 0 ? 0 : both / any;
}
