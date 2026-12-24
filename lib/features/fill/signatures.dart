import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:ui' as ui;
import 'dart:ui' show Offset, Rect, Size;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

import '../../core/folders.dart';
import '../../engine/engine.dart';
import '../../engine/pictures.dart';
import '../viewer/page_spot.dart';

/// What is being drawn with a finger, stroke by stroke, on a pad whose width may change along the way.
class SignaturePad {
  final strokes = <List<Offset>>[];

  /// Of the widest pad that was drawn on.
  double _width = 0;

  /// How much smaller everything has to be shown on a pad [width] wide, so that nothing drawn is cut off.
  double scaleFor(double width) => strokes.isEmpty || width >= _width ? 1 : width / _width;

  /// Puts the pen down at [at] on a pad [width] wide.
  void begin(Offset at, double width) {
    final scale = scaleFor(width);
    _width = width / scale;
    strokes.add([at / scale]);
  }

  void clear() => strokes.clear();
}

/// A signature kept on this device: pen strokes, or a picture with a see-through background.
class Signature {
  const Signature({
    required this.id,
    required this.aspect,
    this.strokes = const [],
    this.pen = 0,
    this.color = 0,
    this.image,
  });

  /// From strokes drawn on a pad, in pixels. Null if nothing was drawn.
  static Signature? drawn(List<List<Offset>> strokes, {required double pen, required int color}) {
    final points = strokes.expand((s) => s).toList();
    if (points.length < 2) return null;
    var box = Rect.fromPoints(points.first, points.first);
    for (final o in points) {
      box = box.expandToInclude(Rect.fromPoints(o, o));
    }
    box = box.inflate(pen / 2);
    if (box.longestSide < 12) return null;
    return Signature(
      id: _newId(),
      aspect: box.width / box.height,
      pen: pen / box.width,
      color: color,
      strokes: [
        for (final s in strokes)
          [for (final o in s) Offset((o.dx - box.left) / box.width, (o.dy - box.top) / box.height)],
      ],
    );
  }

  factory Signature.picture(Uint8List png, Size size) =>
      Signature(id: _newId(), aspect: size.width / size.height, image: png);

  static String _newId() => '${DateTime.now().millisecondsSinceEpoch}-${Random.secure().nextInt(1 << 20)}';

  final String id;

  /// Width over height.
  final double aspect;

  /// Points as fractions of the box, from its top left.
  final List<List<Offset>> strokes;

  /// Pen width as a fraction of the box's width.
  final double pen;
  final int color;
  final Uint8List? image;

  /// This signature as a mark filling [box] on the screen.
  Markup markIn(Rect box, PageSpot spot, {String author = ''}) => Markup(
    id: Markup.newId(),
    type: MarkupType.signature,
    page: spot.number,
    rect: spot.boxToPage(box),
    color: color,
    width: pen * box.width / spot.zoom,
    strokes: [
      for (final s in strokes)
        [for (final o in s) spot.toPage(box.topLeft + Offset(o.dx * box.width, o.dy * box.height))],
    ],
    image: image,
    author: author,
    modified: DateTime.now(),
    turns: spot.turns,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'aspect': aspect,
    'pen': pen,
    'color': color,
    'strokes': [
      for (final s in strokes)
        [
          for (final o in s) ...[o.dx, o.dy],
        ],
    ],
    if (image != null) 'image': base64Encode(image!),
  };

  static Signature fromJson(Map<String, dynamic> j) => Signature(
    id: j['id'] as String,
    aspect: (j['aspect'] as num).toDouble(),
    pen: (j['pen'] as num).toDouble(),
    color: j['color'] as int,
    strokes: [
      for (final s in (j['strokes'] as List).cast<List<dynamic>>())
        [for (var i = 0; i < s.length; i += 2) Offset((s[i] as num).toDouble(), (s[i + 1] as num).toDouble())],
    ],
    image: j['image'] == null ? null : base64Decode(j['image'] as String),
  );
}

/// Signatures saved in the app's private storage. Never backed up, never sent.
class SignatureShelf extends ChangeNotifier {
  SignatureShelf(this._folders) {
    for (final f in Directory(_folders.signatures).listSync().whereType<File>()) {
      try {
        _all.add(Signature.fromJson(jsonDecode(f.readAsStringSync()) as Map<String, dynamic>));
      } catch (e) {
        debugPrint('Skipping a signature that can\'t be read: $e');
      }
    }
    _all.sort((a, b) => b.id.compareTo(a.id));
  }

  final Folders _folders;
  final _all = <Signature>[];
  List<Signature> get all => List.unmodifiable(_all);

  File _file(Signature s) => File(p.join(_folders.signatures, '${s.id}.json'));

  void add(Signature s) {
    _file(s).writeAsStringSync(jsonEncode(s.toJson()), flush: true);
    _all.insert(0, s);
    notifyListeners();
  }

  void remove(Signature s) {
    final f = _file(s);
    if (f.existsSync()) f.deleteSync();
    _all.remove(s);
    notifyListeners();
  }
}

/// Lifts ink off a photo of paper: the paper turns see-through, and the empty edges are trimmed away.
///
/// Null when there's no ink to find.
Future<({Uint8List png, Size size})?> liftInk(Uint8List photo) async {
  final picture = await readPicture(photo, longest: 1200);
  return picture == null ? null : Isolate.run(() => _inkIn(picture));
}

({Uint8List png, Size size})? _inkIn(img.Image picture) {
  final image = picture.convert(format: img.Format.uint8, numChannels: 4);
  final w = image.width, h = image.height;

  // Paper is rarely evenly lit. Compare each pixel with the brightest paper around it, not with one fixed level.
  const cell = 24;
  final cols = (w / cell).ceil(), rows = (h / cell).ceil();
  final paper = Float64List(cols * rows);
  final light = Float64List(w * h);
  for (final px in image) {
    // Where a picture is see-through already, there is paper too.
    final v = 255 - (255 - img.getLuminanceRgb(px.r, px.g, px.b)) * px.a / 255;
    light[px.y * w + px.x] = v;
    final c = px.y ~/ cell * cols + px.x ~/ cell;
    paper[c] = max(paper[c], v);
  }
  double around(int x, int y) {
    var best = 0.0;
    for (var j = max(0, y ~/ cell - 1); j <= min(rows - 1, y ~/ cell + 1); j++) {
      for (var i = max(0, x ~/ cell - 1); i <= min(cols - 1, x ~/ cell + 1); i++) {
        best = max(best, paper[j * cols + i]);
      }
    }
    return best;
  }

  var l = w, t = h, r = -1, b = -1;
  for (final px in image) {
    final ground = around(px.x, px.y);
    final dark = ground < 30 ? 0.0 : (1 - light[px.y * w + px.x] / ground);
    final ink = ((dark - 0.22) / 0.3).clamp(0.0, 1.0);
    px.a = (ink * 255).round();
    if (ink > 0.5) {
      l = min(l, px.x);
      r = max(r, px.x);
      t = min(t, px.y);
      b = max(b, px.y);
    }
  }
  if (r - l < 20 || b - t < 6) return null;
  l = max(0, l - 6);
  t = max(0, t - 6);
  final cut = img.copyCrop(image, x: l, y: t, width: min(w - l, r - l + 7), height: min(h - t, b - t + 7));
  return (png: img.encodePng(cut), size: Size(cut.width.toDouble(), cut.height.toDouble()));
}

/// Cuts away the empty space around what's drawn. Null if nothing is.
Future<({Uint8List png, Size size})?> trimToInk(ui.Image image) async {
  final data = await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
  final w = image.width, h = image.height, bytes = data!.buffer.asUint8List();
  return Isolate.run(() {
    var l = w, t = h, r = -1, b = -1;
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        if (bytes[(y * w + x) * 4 + 3] < 8) continue;
        l = min(l, x);
        r = max(r, x);
        t = min(t, y);
        b = max(b, y);
      }
    }
    if (r - l < 4 || b - t < 4) return null;
    final whole = img.Image.fromBytes(width: w, height: h, bytes: bytes.buffer, numChannels: 4);
    final cut = img.copyCrop(whole, x: l, y: t, width: r - l + 1, height: b - t + 1);
    return (png: img.encodePng(cut), size: Size(cut.width.toDouble(), cut.height.toDouble()));
  });
}
