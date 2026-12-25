import 'dart:math';

import 'package:collection/collection.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/letters.dart';
import '../../l10n/l10n.dart';
import '../../ui/keys.dart';
import '../../ui/sheet.dart';
import '../../ui/tokens.dart';

/// Lists what a field offers, for one to be picked. Long lists can be searched. Resolves to its place among [options].
Future<int?> pickOption(
  BuildContext context, {
  Rect? from,
  required String title,
  required List<String> options,
  required Set<int> selected,
}) => showSheet<int>(context, from: from, width: 340, builder: (_) => _OptionSheet(title, options, selected));

class _OptionSheet extends StatefulWidget {
  const _OptionSheet(this.title, this.options, this.selected);
  final String title;
  final List<String> options;
  final Set<int> selected;

  @override
  State<_OptionSheet> createState() => _OptionSheetState();
}

class _OptionSheetState extends State<_OptionSheet> {
  static const _many = 10;
  late List<int> _shown = List.generate(widget.options.length, (i) => i);

  /// Which of the shown ones the keyboard is on.
  late int _at = max(0, widget.selected.isEmpty ? 0 : widget.selected.reduce(min));
  ScrollController? _scroll;
  double _row = 48;

  @override
  void dispose() {
    _scroll?.dispose();
    super.dispose();
  }

  void _look(String words) {
    final wanted = plainLetters(words.trim());
    bool starts(int i) => plainLetters(widget.options[i].trim()).startsWith(wanted);
    final found = [
      for (final (i, o) in widget.options.indexed)
        if (plainLetters(o).contains(wanted)) i,
    ];
    setState(() {
      _shown = [...found.where(starts), ...found.whereNot(starts)];
      _at = 0;
    });
    if (_scroll!.hasClients) _scroll!.jumpTo(0);
  }

  void _move(int to) {
    if (_shown.isEmpty) return;
    setState(() => _at = to.clamp(0, _shown.length - 1));
    final position = _scroll!.position, top = _at * _row;
    if (top < position.pixels) _scroll!.jumpTo(top);
    if (top + _row > position.pixels + position.viewportDimension) {
      _scroll!.jumpTo(min(position.maxScrollExtent, top + _row - position.viewportDimension));
    }
  }

  void _pick() => _shown.isEmpty ? null : Navigator.pop(context, _shown[_at]);

  KeyEventResult _key(FocusNode node, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final step = {
      LogicalKeyboardKey.arrowDown: 1,
      LogicalKeyboardKey.arrowUp: -1,
      LogicalKeyboardKey.pageDown: 8,
      LogicalKeyboardKey.pageUp: -8,
    }[e.logicalKey];
    if (step != null) {
      _move(_at + step);
    } else if (e.logicalKey == LogicalKeyboardKey.enter || e.logicalKey == LogicalKeyboardKey.numpadEnter) {
      _pick();
    } else if (_isLong) {
      return KeyEventResult.ignored; // The rest is for the search box.
    } else if (e.logicalKey == LogicalKeyboardKey.space) {
      _pick();
    } else if (e.character case final typed? when typed.trim().isNotEmpty) {
      // A letter goes to the next one that starts with it.
      for (var i = 1; i <= _shown.length; i++) {
        final next = (_at + i) % _shown.length;
        if (!plainLetters(widget.options[_shown[next]]).startsWith(plainLetters(typed))) continue;
        _move(next);
        break;
      }
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  bool get _isLong => widget.options.length > _many;

  @override
  Widget build(BuildContext context) {
    _row = max(48, MediaQuery.textScalerOf(context).scale(16) * 1.5 * 2 + Gap.xs);
    if (widget.options.every((o) => o.length < 28)) _row = max(48, _row / 2 + Gap.m);
    // The one chosen before is in sight, a little below the top.
    _scroll ??= ScrollController(initialScrollOffset: max(0, (_at - 2) * _row));
    return Focus(
      onKeyEvent: _key,
      autofocus: !_isLong,
      child: SheetBody.list(
        title: widget.title,
        above: _isLong
            ? Padding(
                padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.s),
                child: TextField(
                  // On a phone the keyboard would cover half the list.
                  autofocus: hasKeyboard,
                  onChanged: _look,
                  decoration: InputDecoration(hintText: l10n.search, prefixIcon: const Icon(Icons.search_rounded)),
                ),
              )
            : null,
        scroll: _scroll,
        extent: _row,
        count: _shown.length,
        item: (context, n) {
          final i = _shown[n], option = widget.options[i].trim(), on = widget.selected.contains(i);
          return Material(
            color: n == _at && hasKeyboard ? context.colors.surfaceContainerHigh : Colors.transparent,
            child: Semantics(
              inMutuallyExclusiveGroup: true,
              checked: on,
              child: InkWell(
                canRequestFocus: false,
                onTap: () => Navigator.pop(context, i),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Gap.xl),
                  child: Row(
                    children: [
                      Icon(
                        on ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                        color: on ? context.colors.primary : context.palette.quiet,
                      ),
                      const SizedBox(width: Gap.l),
                      Expanded(
                        child: Text(
                          option.isEmpty ? '(blank)' : option,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: context.text.bodyLarge!.copyWith(color: option.isEmpty ? context.palette.quiet : null),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
