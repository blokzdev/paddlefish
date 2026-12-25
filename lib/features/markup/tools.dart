import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../core/settings.dart';
import '../../engine/engine.dart';
import '../../l10n/l10n.dart';

/// Tools that leave marks on a page. Tools in the same [group] share a place in the dock.
enum MarkTool {
  highlight(Icons.border_color_rounded, ToolGroup.words, MarkupType.highlight),
  underline(Icons.format_underlined_rounded, ToolGroup.words, MarkupType.underline),
  strikeout(Icons.format_strikethrough_rounded, ToolGroup.words, MarkupType.strikeout),
  squiggly(Icons.waves_rounded, ToolGroup.words, MarkupType.squiggly),
  pen(Icons.draw_rounded, ToolGroup.draw, MarkupType.pen),
  marker(Icons.brush_rounded, ToolGroup.draw, MarkupType.marker),
  eraser(Icons.auto_fix_normal_rounded, ToolGroup.draw, null),
  rectangle(Icons.crop_square_rounded, ToolGroup.shapes, MarkupType.rectangle),
  ellipse(Icons.circle_outlined, ToolGroup.shapes, MarkupType.ellipse),
  line(Icons.horizontal_rule_rounded, ToolGroup.shapes, MarkupType.line),
  arrow(Icons.north_east_rounded, ToolGroup.shapes, MarkupType.arrow),
  text(Icons.text_fields_rounded, ToolGroup.text, MarkupType.text),
  note(Icons.add_comment_outlined, ToolGroup.note, MarkupType.note),
  tick(Icons.check_rounded, ToolGroup.ticks, MarkupType.pen),
  cross(Icons.close_rounded, ToolGroup.ticks, MarkupType.pen),
  dot(Icons.circle, ToolGroup.ticks, MarkupType.pen),
  date(Icons.today_rounded, ToolGroup.date, MarkupType.text),
  sign(Icons.gesture_rounded, ToolGroup.sign, MarkupType.signature);

  const MarkTool(this.icon, this.group, this.type);
  final IconData icon;
  String get label => switch (this) {
    highlight => l10n.highlight,
    underline => l10n.underline,
    strikeout => l10n.strike,
    squiggly => l10n.squiggle,
    pen => l10n.pen,
    marker => l10n.marker,
    eraser => l10n.eraser,
    rectangle => l10n.box,
    ellipse => l10n.oval,
    line => l10n.line,
    arrow => l10n.arrow,
    text => l10n.text,
    note => l10n.comment,
    tick => l10n.checkMark,
    cross => l10n.cross,
    dot => l10n.dot,
    date => l10n.date,
    sign => l10n.sign,
  };
  final ToolGroup group;

  /// What it draws. Null for the eraser.
  final MarkupType? type;

  /// The remembered tool a mark of [type] takes its options from.
  static MarkTool? forType(MarkupType type) => values.where((t) => t.type == type).firstOrNull;
}

enum ToolGroup {
  words,
  draw,
  shapes,
  text,
  note,
  ticks,
  date,
  sign;

  String get label => switch (this) {
    words => l10n.highlight,
    draw => l10n.draw,
    shapes => l10n.shapes,
    text => l10n.text,
    note => l10n.comment,
    ticks => l10n.checkMark,
    date => l10n.date,
    sign => l10n.sign,
  };

  /// The groups offered while marking up. The rest belong to filling in a form.
  static const markup = [words, draw, shapes, text, note];

  List<MarkTool> get tools => MarkTool.values.where((t) => t.group == this).toList();
}

/// How a tool draws. Remembered per tool.
class ToolStyle {
  const ToolStyle({
    required this.color,
    this.width = 2,
    this.opacity = 1,
    this.filled = false,
    this.font = MarkupFont.sans,
    this.fontSize = 14,
    this.align = MarkupAlign.left,
  });

  final int color;
  final double width, opacity, fontSize;
  final bool filled;
  final MarkupFont font;
  final MarkupAlign align;

  static ToolStyle initial(MarkTool tool) => switch (tool) {
    MarkTool.highlight => const ToolStyle(color: 0xFFD84D),
    MarkTool.underline => const ToolStyle(color: 0x1F7A4D),
    MarkTool.strikeout || MarkTool.squiggly => const ToolStyle(color: 0xD33A2C),
    MarkTool.marker => const ToolStyle(color: 0xFFD84D, width: 14, opacity: 0.5),
    MarkTool.text || MarkTool.date => const ToolStyle(color: 0x1B2A30, fontSize: 12),
    MarkTool.tick || MarkTool.cross => const ToolStyle(color: 0x1B2A30, width: 1.8),
    MarkTool.dot => const ToolStyle(color: 0x1B2A30, width: 8),
    MarkTool.note => const ToolStyle(color: 0xFFD84D),
    MarkTool.pen => const ToolStyle(color: 0x1D5FBF, width: 2.5),
    _ => const ToolStyle(color: 0xD33A2C, width: 2.5),
  };

  static ToolStyle load(Settings settings, MarkTool tool) {
    final first = initial(tool), saved = settings.style(tool.name);
    if (saved == null) return first;
    final j = jsonDecode(saved) as Map<String, dynamic>;
    return ToolStyle(
      color: j['c'] as int? ?? first.color,
      width: (j['w'] as num?)?.toDouble() ?? first.width,
      opacity: (j['o'] as num?)?.toDouble() ?? first.opacity,
      filled: j['f'] == true,
      font: MarkupFont.values.asNameMap()[j['n']] ?? first.font,
      fontSize: (j['s'] as num?)?.toDouble() ?? first.fontSize,
      align: MarkupAlign.values.asNameMap()[j['a']] ?? first.align,
    );
  }

  /// The style a mark already has.
  static ToolStyle of(Markup m) => ToolStyle(
    color: m.color,
    width: m.width,
    opacity: m.opacity,
    filled: m.fill != null,
    font: m.font,
    fontSize: m.fontSize,
    align: m.align,
  );

  String toJson() =>
      jsonEncode({'c': color, 'w': width, 'o': opacity, 'f': filled, 'n': font.name, 's': fontSize, 'a': align.name});

  ToolStyle copyWith({
    int? color,
    double? width,
    double? opacity,
    bool? filled,
    MarkupFont? font,
    double? fontSize,
    MarkupAlign? align,
  }) => ToolStyle(
    color: color ?? this.color,
    width: width ?? this.width,
    opacity: opacity ?? this.opacity,
    filled: filled ?? this.filled,
    font: font ?? this.font,
    fontSize: fontSize ?? this.fontSize,
    align: align ?? this.align,
  );

  Markup applyTo(Markup m) => m.copyWith(
    color: color,
    width: width,
    opacity: opacity,
    // A filled shape gets a pale version of its outline's color. It hides what is below, but only from view.
    fill: () => filled && m.type.isShape ? _pale(color) : null,
    font: font,
    fontSize: fontSize,
    align: align,
  );

  static int _pale(int c) {
    int mix(int v) => (255 - (255 - v) * 0.22).round();
    return mix(c >> 16 & 0xFF) << 16 | mix(c >> 8 & 0xFF) << 8 | mix(c & 0xFF);
  }
}

const highlighterColors = [0xFFD84D, 0x8FE388, 0x7CD5F5, 0xFF9EC4, 0xFFB35C, 0xC7A6FF];
const inkColors = [0x1B2A30, 0xD33A2C, 0x1D5FBF, 0x1F7A4D, 0xE07B1A, 0x7A3FB8, 0x7B8A90, 0xFFFFFF];

const signatureInks = [0x14213D, 0x1D3FA8];

String colorName(int color) => switch (color) {
  0x14213D => l10n.black,
  0x1D3FA8 => l10n.blue,
  0xFFD84D => l10n.yellow,
  0x8FE388 => l10n.lightGreen,
  0x7CD5F5 => l10n.lightBlue,
  0xFF9EC4 => l10n.pink,
  0xFFB35C => l10n.lightOrange,
  0xC7A6FF => l10n.lilac,
  0x1B2A30 => l10n.black,
  0xD33A2C => l10n.red,
  0x1D5FBF => l10n.blue,
  0x1F7A4D => l10n.green,
  0xE07B1A => l10n.orange,
  0x7A3FB8 => l10n.purple,
  0x7B8A90 => l10n.gray,
  0xFFFFFF => l10n.white,
  _ => l10n.color,
};
