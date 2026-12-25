import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../ui/sheet.dart';

/// Asks for a few words to go with a mark. However the sheet is closed, what was written is kept: losing it would be
/// worse than an undo too many.
Future<String> askComment(BuildContext context, {String? title, String initial = '', String? note}) async {
  var text = initial;
  await showSheet<void>(
    context,
    builder: (_) => _CommentSheet(title ?? l10n.comment, initial, note, (words) => text = words),
  );
  return text.trim();
}

class _CommentSheet extends StatefulWidget {
  const _CommentSheet(this.title, this.initial, this.note, this.onChanged);
  final String title, initial;
  final String? note;
  final ValueChanged<String> onChanged;

  @override
  State<_CommentSheet> createState() => _CommentSheetState();
}

class _CommentSheetState extends State<_CommentSheet> {
  late final _text = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SheetBody(
    title: widget.title,
    note: widget.note,
    footer: FilledButton(onPressed: () => Navigator.pop(context), child: Text(l10n.done)),
    children: [
      CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.enter, control: true): () => Navigator.pop(context)},
        child: TextField(
          controller: _text,
          autofocus: true,
          minLines: 3,
          maxLines: 8,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(hintText: l10n.writeAComment),
          onChanged: widget.onChanged,
        ),
      ),
    ],
  );
}
