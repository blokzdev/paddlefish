import 'dart:ui' show Color;

import '../../engine/engine.dart';

/// Something on a page that can be changed: a block of text or a picture.
class EditPart {
  const EditPart(this.page, {this.text, this.picture});
  final int page;
  final TextBlock? text;
  final PagePicture? picture;

  PdfRect get rect => text?.rect ?? picture!.rect;

  /// What tells it from every other part. Reading the page again gives new ones.
  Object get key => text ?? picture!;

  @override
  bool operator ==(Object other) => other is EditPart && identical(key, other.key);

  @override
  int get hashCode => identityHashCode(key);
}

/// Words being typed onto the page, over [block] or somewhere new.
class TypedText {
  TypedText({
    required this.page,
    required this.look,
    required this.at,
    required this.angle,
    required this.width,
    required this.area,
    this.block,
    this.turns = 0,
    this.caret,
    this.takesAll = false,
    this.selected,
  }) : text = block?.text ?? '';
  final int page;
  final TextBlock? block;
  String text;
  TextLook look;

  /// Where the first baseline starts, and the direction it runs.
  final PdfPoint at;
  final double angle;

  /// What to bring into view for typing.
  final PdfRect area;

  /// How far a line may run.
  final double width;

  /// Quarter turns new text needs to read upright.
  final int turns;

  /// Where on the page the reader pointed to start typing. Null puts the cursor at the end.
  final PdfPoint? caret;

  /// Whether typing replaces what is there, as when going from cell to cell in a table.
  final bool takesAll;

  /// The words by [caret] that typing replaces, if someone came here with those selected. That is all they came for, so
  /// editing is over once this is done.
  final String? selected;

  /// What it is printed on, once that is known.
  Color? paper;

  /// Whether there is anything to put into the document.
  bool get isChanged {
    final was = block;
    return was == null ? text.trim().isNotEmpty : text.trimRight() != was.text || look != was.look;
  }
}
