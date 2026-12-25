/// How well PaperFinder does on photos whose true corners are known.
///
///     dart run tool/paper/measure.dart folder    # with truth.json: [{file, corners: [[x, y] x 4]}]
///
/// Prints how often it was sure and right, sure and wrong, and unsure with a good guess, for every group of files with the
/// same start. Right is where the found and the true shape overlap by nine tenths.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:image/image.dart' as img;
import 'package:paddlefish/engine/paper_finder.dart';

Future<void> main(List<String> args) async {
  final folder = args.first, every = int.parse(args.elementAtOrNull(1) ?? '1');
  final all = (jsonDecode(File('$folder/truth.json').readAsStringSync()) as List).cast<Map>();
  final photos = [for (var i = 0; i < all.length; i += every) all[i]];
  const parts = 4;
  final done = (await Future.wait([
    for (var part = 0; part < parts; part++)
      Isolate.run(() {
        final finder = PaperFinder(File('assets/paper/corners.net').readAsBytesSync());
        return [for (var i = part; i < photos.length; i += parts) _one(finder, folder, photos[i])];
      }),
  ])).expand((r) => r).toList()..sort((a, b) => a.overlap.compareTo(b.overlap));
  final groups = <String, List<_Result>>{'all': done};
  for (final r in done) {
    (groups[r.file.split('-').first] ??= []).add(r);
  }
  for (final MapEntry(key: name, value: of) in groups.entries) {
    String share(bool Function(_Result) isIt) => '${(100 * of.where(isIt).length / of.length).round()} %';
    stdout.writeln(
      '$name: ${of.length} photos, sure and right ${share((r) => r.isSure && r.overlap >= 0.9)}, '
      'sure and wrong ${share((r) => r.isSure && r.overlap < 0.9)}, '
      'good guess ${share((r) => !r.isSure && r.overlap >= 0.9)}',
    );
  }
  stdout.writeln('${done.map((r) => r.time).reduce((a, b) => a + b) ~/ done.length} ms each');
  for (final r in done.where((r) => r.isSure && r.overlap < 0.9)) {
    stdout.writeln('wrong: ${r.overlap.toStringAsFixed(2)} ${r.file} ${r.found}');
  }
}

typedef _Result = ({String file, bool isSure, double overlap, int time, String found});

_Result _one(PaperFinder finder, String folder, Map photo) {
  final image = img.decodeImage(File('$folder/${photo['file']}').readAsBytesSync())!, watch = Stopwatch()..start();
  final seen = finder.find(image), found = seen?.corners, w = image.width - 1, h = image.height - 1;
  final time = watch.elapsedMilliseconds;
  final truth = [for (final [num x, num y] in (photo['corners'] as List).cast<List>()) Point(x / w, y / h)];
  return (
    file: photo['file'] as String,
    isSure: seen?.isSure ?? false,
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
