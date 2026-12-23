import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../engine/engine.dart';
import 'edit_part.dart';

/// Lays out the words of a block the way the page does, with the app's own fonts. Those are close to the document's but
/// not the same, so their size and the space between letters make up for the difference, and lines break where they do on
/// paper.
class BlockLayout {
  BlockLayout(this.typing) : _fits = _fit(typing);
  final TypedText typing;
  final ({double scale, double spacing}) _fits;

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

  /// How much larger the letters have to be to come as far as the document's do, and how much further apart after that.
  static ({double scale, double spacing}) _fit(TypedText typing) {
    const asIs = (scale: 1.0, spacing: 0.0);
    final block = typing.block;
    // Another font has a width of its own.
    if (block == null || typing.look.type != block.look.type || typing.look.bold != block.look.bold) return asIs;
    if (block.text.length < 2) return asIs;
    final painter = TextPainter(
      text: TextSpan(
        text: block.text,
        style: _plain(block.look).copyWith(fontSize: block.look.size),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final length = painter.computeLineMetrics().fold(0.0, (sum, line) => sum + line.width);
    painter.dispose();
    if (length <= 0) return asIs;
    final scale = (block.length / length).clamp(0.92, 1.12).toDouble();
    // Letters pressed together or pulled apart much further than this would be harder to read than a wrong line break.
    final most = block.look.size * 0.08;
    final spacing = ((block.length - length * scale) / block.text.length).clamp(-most, most).toDouble();
    return (scale: scale, spacing: spacing);
  }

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
    final block = this.block!, long = max(block.rect.width, block.rect.height);
    final painter = TextPainter(
      text: TextSpan(text: block.text, style: style(1)),
      textAlign: align,
      textDirection: TextDirection.ltr,
    )..layout(minWidth: long * 1.01, maxWidth: long * 1.01);
    // Along the line and down from it, from where the first line starts.
    final dx = at.x - typing.at.x, dy = at.y - typing.at.y, c = cos(typing.angle), s = sin(typing.angle);
    final first = painter.computeLineMetrics().firstOrNull;
    final point = Offset((first?.left ?? 0) + dx * c + dy * s, (first?.baseline ?? 0) + dx * s - dy * c);
    final letter = painter.getPositionForOffset(point).offset;
    painter.dispose();
    return letter;
  }
}
