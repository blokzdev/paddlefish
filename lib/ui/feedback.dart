import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../core/files.dart';
import '../engine/engine.dart';
import 'tokens.dart';

/// What to tell the user when [error] stops them.
String explain(Object error) => switch (error) {
  EngineException(:final message) || FileAccessException(:final message) => message,
  _ => 'Something went wrong. Nothing was changed.',
};

void say(BuildContext context, String message, {String? action, VoidCallback? onAction}) {
  // Clear of the dock, and no wider than reads well.
  final side = max(Gap.l, (MediaQuery.sizeOf(context).width - 440) / 2);
  final bar = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
  bar.showSnackBar(
    SnackBar(
      content: Text(message),
      margin: EdgeInsets.fromLTRB(side, 0, side, MediaQuery.paddingOf(context).bottom + kDockHeight + Gap.xl),
      duration: Duration(seconds: action == null ? 4 : 6),
      persist: false,
      action: action == null ? null : SnackBarAction(label: action, onPressed: onAction ?? () {}),
    ),
  );
}

/// Runs [work] and tells the user if it fails. Returns null in that case.
Future<T?> attempt<T>(BuildContext context, Future<T> Function() work) async {
  try {
    return await work();
  } catch (e, stack) {
    debugPrint('$e\n$stack');
    if (context.mounted) say(context, explain(e));
    return null;
  }
}

/// Like [attempt], but holds the screen with a short explanation while slow work runs.
Future<T?> attemptSlowly<T>(BuildContext context, String doing, Future<T> Function() work) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  final route = DialogRoute<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => PopScope(
      canPop: false,
      child: Dialog(
        child: Padding(
          padding: const EdgeInsets.all(Gap.xl),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox.square(dimension: 24, child: CircularProgressIndicator(strokeWidth: 3)),
              const SizedBox(width: Gap.l),
              Flexible(child: Text(doing, style: context.text.titleMedium)),
            ],
          ),
        ),
      ),
    ),
  );
  navigator.push(route);
  try {
    return await attempt(context, work);
  } finally {
    if (route.isActive) navigator.removeRoute(route);
  }
}

/// Asks before something that can't be undone.
Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String body,
  required String action,
  bool danger = true,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 400), child: Text(body)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(
            style: danger
                ? FilledButton.styleFrom(backgroundColor: context.colors.error, foregroundColor: context.colors.onError)
                : null,
            onPressed: () => Navigator.pop(context, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

/// Asks for one line of text. Null if the user backs out.
Future<String?> askText(
  BuildContext context, {
  required String title,
  required String action,
  String initial = '',
  String? hint,
  String? body,
  String? error,
  bool secret = false,
  bool allowEmpty = false,
  TextInputType? keyboard,
}) => showDialog<String>(
  context: context,
  builder: (_) => _AskText(title, action, initial, hint, body, error, secret, allowEmpty, keyboard),
);

class _AskText extends StatefulWidget {
  const _AskText(
    this.title,
    this.action,
    this.initial,
    this.hint,
    this.body,
    this.error,
    this.secret,
    this.allowEmpty,
    this.keyboard,
  );
  final String title, action, initial;
  final String? hint, body, error;
  final bool secret, allowEmpty;
  final TextInputType? keyboard;

  @override
  State<_AskText> createState() => _AskTextState();
}

class _AskTextState extends State<_AskText> {
  late final _text = TextEditingController(text: widget.initial)
    ..selection = TextSelection(baseOffset: 0, extentOffset: widget.initial.length);
  late bool _hidden = widget.secret;
  late String? _error = widget.error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _done() {
    if (_text.text.isNotEmpty || widget.allowEmpty) Navigator.pop(context, _text.text);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: SizedBox(
      width: 380,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.body != null) ...[Text(widget.body!), const SizedBox(height: Gap.l)],
          TextField(
            controller: _text,
            autofocus: true,
            obscureText: _hidden,
            enableSuggestions: !widget.secret,
            autocorrect: !widget.secret,
            keyboardType: widget.keyboard,
            onChanged: (_) => setState(() => _error = null),
            onSubmitted: (_) => _done(),
            decoration: InputDecoration(
              hintText: widget.hint,
              errorText: _error,
              suffixIcon: widget.secret
                  ? IconButton(
                      tooltip: _hidden ? 'Show password' : 'Hide password',
                      icon: Icon(_hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                      onPressed: () => setState(() => _hidden = !_hidden),
                    )
                  : null,
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      ListenableBuilder(
        listenable: _text,
        builder: (_, _) => FilledButton(
          onPressed: _text.text.isEmpty && !widget.allowEmpty ? null : _done,
          child: Text(widget.action),
        ),
      ),
    ],
  );
}

/// A calm full-area message for empty and error states.
class Notice extends StatelessWidget {
  const Notice({super.key, required this.title, this.body, this.icon, this.leading, this.actions = const []});
  final String title;
  final String? body;
  final IconData? icon;
  final Widget? leading;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(Gap.xl),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ?leading,
            if (icon != null) Icon(icon, size: 40, color: context.palette.quiet),
            const SizedBox(height: Gap.l),
            Text(title, style: context.text.headlineSmall, textAlign: TextAlign.center),
            if (body != null) ...[
              const SizedBox(height: Gap.s),
              Text(
                body!,
                style: context.text.bodyMedium!.copyWith(color: context.palette.quiet),
                textAlign: TextAlign.center,
              ),
            ],
            if (actions.isNotEmpty) ...[
              const SizedBox(height: Gap.xl),
              Wrap(spacing: Gap.s, runSpacing: Gap.s, alignment: WrapAlignment.center, children: actions),
            ],
          ],
        ),
      ),
    ),
  );
}
