import 'dart:math';

import 'package:collection/collection.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../engine/engine.dart';
import '../../l10n/l10n.dart';
import '../../ui/feedback.dart';
import '../../ui/follows_caret.dart';
import '../../ui/keys.dart';
import '../../ui/takes_focus.dart';
import '../../ui/tokens.dart';
import '../viewer/page_spot.dart';
import '../viewer/pick_frame.dart';
import '../viewer/viewer_model.dart';
import 'block_layout.dart';
import 'edit_model.dart';

/// What to type on: the paper of the page, unless the letters would be hard to read there, as with a color just chosen.
Color _paperFor(TypedText typing) {
  final ink = Color(0xFF000000 | typing.look.color).computeLuminance();
  if (typing.paper case final paper?) {
    final light = paper.computeLuminance();
    if ((max(ink, light) + 0.05) / (min(ink, light) + 0.05) > 1.8) return paper;
  }
  return ink > 0.6 ? const Color(0xFF45555B) : Colors.white;
}

/// Covers the text that is being typed over.
class CoveredText extends StatelessWidget {
  const CoveredText({super.key, required this.typing, required this.spot});
  final TypedText typing;
  final PageSpot spot;

  @override
  Widget build(BuildContext context) => Positioned.fromRect(
    rect: spot.box(typing.block!.rect).inflate(2),
    child: IgnorePointer(child: ColoredBox(color: _paperFor(typing))),
  );
}

/// Types over text where it stands, in a font of the same kind and size.
class TypeOver extends StatefulWidget {
  const TypeOver({super.key, required this.viewer, required this.typing, required this.spot});
  final ViewerModel viewer;
  final TypedText typing;
  final PageSpot spot;

  @override
  State<TypeOver> createState() => _TypeOverState();
}

class _TypeOverState extends State<TypeOver> with WidgetsBindingObserver, AboveDock {
  late final TextEditingController _text;

  FocusNode? _focus;
  Object? _shown;

  @override
  ViewerModel get viewer => widget.viewer;
  EditModel get model => viewer.edit;
  TypedText get typing => widget.typing;

  @override
  void initState() {
    super.initState();
    final t = typing, end = t.text.length;
    _text = TextEditingController.fromValue(
      TextEditingValue(
        text: t.text,
        selection: t.takesAll ? TextSelection(baseOffset: 0, extentOffset: end) : _selected(t),
      ),
    );
  }

  /// The words that were selected on the page, or else the place that was tapped.
  static TextSelection _selected(TypedText t) {
    final at = t.caret == null ? t.text.length : BlockLayout(t).letterAt(t.caret!), words = t.selected ?? '';
    final found = words.isEmpty ? const <Match>[] : words.allMatches(t.text);
    if (found.isEmpty) return TextSelection.collapsed(offset: at);
    final nearest = minBy(found, (m) => (m.start - at).abs())!;
    return TextSelection(baseOffset: nearest.start, extentOffset: nearest.end);
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  /// The line with the cursor is what someone typing looks at. The rest of a long text may well be out of sight.
  @override
  Rect? boxOn(RenderBox desk) {
    final field = _focus?.context?.findAncestorStateOfType<EditableTextState>()?.renderEditable;
    if (field == null || !field.hasSize) return null;
    final caret = field.getLocalRectForCaret(
      _text.selection.isValid ? _text.selection.extent : const TextPosition(offset: 0),
    );
    return MatrixUtils.transformRect(field.getTransformTo(desk), caret).inflate(Gap.s);
  }

  void _follow(Rect caret) {
    final corner = viewer.pdf.localToGlobal(Offset.zero);
    if (corner != null) viewer.moves.keepUp(caret.shift(-corner));
    stayInSight();
  }

  /// Someone who picked one word may expect only that to change.
  void _noteReach() {
    final picked = _text.selection;
    if (picked.isCollapsed || picked.end - picked.start >= _text.text.length) return;
    if (!viewer.settings.isNews('whole paragraph')) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) say(context, l10n.styleAppliesWholeParagraph);
    });
  }

  void _restyle(TextLook Function(TextLook) change) => model.restyle(change(typing.look));

  @override
  Widget build(BuildContext context) {
    final t = typing, spot = widget.spot, zoom = spot.zoom, block = t.block;
    final shown = (t.look, model.options);
    if (_shown != null && _shown != shown) {
      stayInSight();
      if (_shown case (final TextLook before, _) when before != t.look) _noteReach();
    }
    _shown = shown;
    final layout = BlockLayout(t), baseline = layout.baseline(zoom);

    // Everything below is measured along the text, from where its first line starts.
    final angle = spot.turns * pi / 2 - t.angle, start = spot.point(t.at);
    final isLong = block != null && block.lines.length > 1;
    final level = angle.abs() < 0.01, box = block == null ? null : spot.box(block.rect);
    final align = block?.align ?? MarkupAlign.left;
    // The field keeps this much free for a cursor after the last letter.
    const pad = 6.0, caretRoom = 3.0;
    double left, room;
    if (level && box != null) {
      final low = box.left - block!.roomBefore * zoom, high = box.right + block.roomAfter * zoom;
      final reach = min(box.center.dx - low, high - box.center.dx);
      (left, room) = switch (align) {
        MarkupAlign.left => (box.left, high - box.left),
        MarkupAlign.center => (box.center.dx - reach, 2 * reach),
        MarkupAlign.right => (low, box.right - low),
      };
      if (isLong) room *= BlockLayout.give;
    } else {
      (left, room) = (start.dx, (t.width + (block?.roomAfter ?? 0)) * zoom);
    }
    // On a phone the whole width may not fit at a size that's easy to read. Lines then break sooner while typing.
    final most = viewer.pdf.viewSize.width - 2 * (Gap.l + pad);
    if (level && room > most && !hasKeyboard) {
      left += switch (align) {
        MarkupAlign.left => 0,
        MarkupAlign.center => (room - most) / 2,
        MarkupAlign.right => room - most,
      };
      room = most;
    }
    final width = room + 2 * pad + caretRoom, least = isLong ? box!.width : max(box?.width ?? 0, 48.0);
    final paper = BoxDecoration(
      // New text covers nothing, and shows that while it's typed.
      color: block == null ? null : _paperFor(t),
      border: Border.all(color: context.palette.roe, width: 1.5, strokeAlign: BorderSide.strokeAlignOutside),
      borderRadius: BorderRadius.circular(3),
    );
    // A line is higher than its letters, and may reach over the tails of the line above. The paper starts below those.
    final above = level && box != null ? max(0.0, box.top - 3 - (start.dy - baseline - pad)) : 0.0;
    return Positioned(
      left: left - pad,
      top: start.dy - baseline - pad,
      width: width,
      child: Transform.rotate(
        angle: angle,
        alignment: Alignment.topLeft,
        origin: Offset(start.dx - left + pad, baseline + pad),
        child: Align(
          alignment: switch (align) {
            _ when !level => Alignment.topLeft,
            MarkupAlign.left => Alignment.topLeft,
            MarkupAlign.center => Alignment.topCenter,
            MarkupAlign.right => Alignment.topRight,
          },
          heightFactor: 1,
          child: IntrinsicWidth(
            child: Stack(
              children: [
                Positioned.fill(
                  top: above,
                  child: DecoratedBox(decoration: paper),
                ),
                Container(
                  constraints: BoxConstraints(minWidth: min(width, least + 2 * pad + caretRoom)),
                  padding: const EdgeInsets.all(pad),
                  child: _field(context, layout, level ? layout.align : TextAlign.left),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _field(BuildContext context, BlockLayout layout, TextAlign align) => FollowsCaret(
    onMove: _follow,
    child: CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.tab): () => model.tab(1),
        const SingleActivator(LogicalKeyboardKey.tab, shift: true): () => model.tab(-1),
        const SingleActivator(LogicalKeyboardKey.enter, control: true): viewer.finishWords,
        const SingleActivator(LogicalKeyboardKey.keyB, control: true): () => _restyle((l) => l.copyWith(bold: !l.bold)),
        const SingleActivator(LogicalKeyboardKey.keyI, control: true): () =>
            _restyle((l) => l.copyWith(italic: !l.italic)),
      },
      child: TakesFocus(
        keeps: true,
        builder: (focus) => TextField(
          controller: _text,
          focusNode: _focus = focus,
          readOnly: model.isBusy,
          maxLines: null,
          textCapitalization: TextCapitalization.sentences,
          keyboardType: TextInputType.multiline,
          textAlign: align,
          cursorColor: context.palette.roe,
          style: layout.style(widget.spot.zoom),
          strutStyle: StrutStyle.disabled,
          decoration: const InputDecoration(
            isCollapsed: true,
            filled: false,
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            contentPadding: EdgeInsets.zero,
          ),
          onTapOutside: (_) {},
          onChanged: model.typed,
        ),
      ),
    ),
  );
}
