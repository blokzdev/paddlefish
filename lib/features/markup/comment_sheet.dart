import 'package:material_ui/material_ui.dart';

import '../../ui/tokens.dart';

/// Asks for a few words to go with a mark. Null if the reader backs out.
Future<String?> askComment(
  BuildContext context, {
  required String title,
  required String action,
  String initial = '',
  String? by,
}) => showModalBottomSheet<String>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => _CommentSheet(title, action, initial, by),
);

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
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(
      Gap.xl,
      0,
      Gap.xl,
      Gap.xl + MediaQuery.viewInsetsOf(context).bottom + MediaQuery.paddingOf(context).bottom,
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(widget.title, style: context.text.titleLarge),
        if (widget.by != null) Text(widget.by!, style: context.text.bodySmall),
        const SizedBox(height: Gap.l),
        TextField(
          controller: _text,
          autofocus: true,
          minLines: 3,
          maxLines: 8,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(hintText: 'Write something'),
        ),
        const SizedBox(height: Gap.l),
        Align(
          alignment: Alignment.centerRight,
          child: FilledButton(onPressed: () => Navigator.pop(context, _text.text.trim()), child: Text(widget.action)),
        ),
      ],
    ),
  );
}
