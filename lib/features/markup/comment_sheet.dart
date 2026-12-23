import 'package:material_ui/material_ui.dart';

import '../../ui/sheet.dart';
import '../../ui/tokens.dart';

/// Asks for a few words to go with a mark. Null if the reader backs out.
Future<String?> askComment(
  BuildContext context, {
  required String title,
  required String action,
  String initial = '',
  String? by,
}) => showSheet<String>(context, builder: (_) => _CommentSheet(title, action, initial, by));

class _CommentSheet extends StatefulWidget {
  const _CommentSheet(this.title, this.action, this.initial, this.by);
  final String title, action, initial;
  final String? by;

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
    note: widget.by,
    children: [
      TextField(
        controller: _text,
        autofocus: true,
        minLines: 3,
        maxLines: 8,
        textCapitalization: TextCapitalization.sentences,
        decoration: const InputDecoration(hintText: 'Write something'),
      ),
      const SizedBox(height: Gap.l),
      SizedBox(
        width: double.infinity,
        child: FilledButton(onPressed: () => Navigator.pop(context, _text.text.trim()), child: Text(widget.action)),
      ),
    ],
  );
}
