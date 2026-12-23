import 'dart:math';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';

import '../../engine/engine.dart';
import 'edit_part.dart';

typedef _Fit = ({double scale, double spacing});
const _Fit _asIs = (scale: 1, spacing: 0);

/// Lays out the words of a block the way the page does, with the app's own fonts. Those are close to the document's but
/// not the same, so their size and the space between letters make up for the difference, and lines break where they do on
/// paper.
class BlockLayout {
  BlockLayout(this.typing) : _fits = _fitOf(typing);
  final TypedText typing;
  final _Fit _fits;

  TextBlock? get block => typing.block;
  TextLook get look => typing.look;

  /// How much larger the text is now than on the page.
  double get _grown => block == null ? 1 : look.size / block!.look.size;

  /// Lines that all end at the same place are stretched while typing too.
  TextAlign get align => block?.isJustified ?? false ? TextAlign.justify : TextAlign.values.byName(_side.name);
  MarkupAlign get _side => block?.align ?? MarkupAlign.left;

  /// The style at [zoom] pixels to a point.
  TextStyle style(double zoom) => _plain(look).copyWith(
    fontSize: look.size * _fits.scale * zoom,
    height: (block == null ? look.size * 1.2 : block!.pitch * _grown) / (look.size * _fits.scale),
    letterSpacing: _fits.spacing * _grown * zoom,
    color: Color(0xFF000000 | look.color),
  );

  static TextStyle _plain(TextLook look) => TextStyle(
    fontFamily: look.type.family,
    fontWeight: look.bold ? FontWeight.bold : FontWeight.normal,
    fontStyle: look.italic ? FontStyle.italic : FontStyle.normal,
    leadingDistribution: TextLeadingDistribution.even,
    letterSpacing: 0,
  );

  /// Fitting takes a few tries, and typing asks for it with every letter.
  static final _known = Expando<_Fit>();

  static _Fit _fitOf(TypedText typing) {
    final block = typing.block;
    // Another font has a width of its own.
    if (block == null || typing.look.type != block.look.type || typing.look.bold != block.look.bold) return _asIs;
    return _known[block] ??= _fit(block);
  }

  /// How much larger the letters have to be to come as far as the document's do, and how much further apart after that.
  static _Fit _fit(TextBlock block) {
    if (block.text.length < 2) return _asIs;
    final style = _plain(block.look).copyWith(fontSize: block.look.size), text = block.text;
    final painter = TextPainter(textDirection: TextDirection.ltr);
    try {
      painter
        ..text = TextSpan(text: text, style: style)
        ..layout();
      final length = painter.computeLineMetrics().fold(0.0, (sum, line) => sum + line.width);
      if (length <= 0) return _asIs;

      // Letters pressed together or pulled apart much further than this would be harder to read than a wrong line break.
      final most = block.look.size * 0.08;
      _Fit reaching(double goal) {
        final scale = (goal / length).clamp(0.92, 1.12).toDouble();
        return (scale: scale, spacing: ((goal - length * scale) / text.length).clamp(-most, most).toDouble());
      }

      final best = reaching(block.length);
      if (block.lines.length < 2) return best;
      // As long as on the page overall, but some words are a little wider in one font and some in the other.
      for (final by in const [0, 0.005, -0.005, 0.01, -0.01, 0.015, -0.015, 0.02, -0.02, 0.03, -0.03, 0.04, -0.04]) {
        final fit = reaching(block.length * (1 + by));
        painter
          ..text = TextSpan(
            text: text,
            style: style.copyWith(fontSize: block.look.size * fit.scale, letterSpacing: fit.spacing),
          )
          ..layout(maxWidth: _widthOf(block));
        if (listEquals(_startsIn(painter, text), block.starts)) return fit;
      }
      return best;
    } finally {
      painter.dispose();
    }
  }

  /// Where the lines of [text] start.
  static List<int> _startsIn(TextPainter painter, String text) {
    final starts = <int>[];
    for (var at = 0; at < text.length;) {
      final line = painter.getLineBoundary(TextPosition(offset: at));
      starts.add(line.start);
      at = max(at + 1, line.end);
      if (text.startsWith('\n', line.end)) at++;
    }
    return starts;
  }

  /// How long its lines may get, with a hair to spare for rounding.
  static double _widthOf(TextBlock block) => max(block.rect.width, block.rect.height) * give;
  static const give = 1.002;

  /// How far below the top of its line the letters stand, at [zoom].
  double baseline(double zoom) {
    final painter = TextPainter(
      text: TextSpan(text: 'x', style: style(zoom)),
      textDirection: TextDirection.ltr,
    )..layout();
    final down = painter.computeDistanceToActualBaseline(TextBaseline.alphabetic);
    painter.dispose();
    return down;
  }

  /// Which letter of the block is at [at] on the page.
  int letterAt(PdfPoint at) {
    final block = this.block!, long = _widthOf(block);
    final painter = TextPainter(
      text: TextSpan(text: block.text, style: style(1)),
      textAlign: align,
      textDirection: TextDirection.ltr,
    )..layout(minWidth: long, maxWidth: long);
    // Along the line and down from it, from where the first line starts.
    final dx = at.x - typing.at.x, dy = at.y - typing.at.y, c = cos(typing.angle), s = sin(typing.angle);
    final first = painter.computeLineMetrics().firstOrNull;
    final point = Offset((first?.left ?? 0) + dx * c + dy * s, (first?.baseline ?? 0) + dx * s - dy * c);
    final letter = painter.getPositionForOffset(point).offset;
    painter.dispose();
    return letter;
  }
}
