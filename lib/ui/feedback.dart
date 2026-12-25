import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/files.dart';
import '../engine/engine.dart';
import 'dock.dart';
import 'tokens.dart';

/// What to tell the user when [error] stops them.
String explain(Object error) => reasonFor(error) ?? 'Something went wrong. Nothing was changed.';

/// What [error] says to people, or null if it only means something to us.
String? reasonFor(Object error) => switch (error) {
  EngineException(:final message) || FileAccessException(:final message) => message,
  FileSystemException(isFull: true) => Files.noSpace,
  _ => null,
};

/// Shows [message] for as long as it takes to read, in place of any that is still there.
///
/// It goes away early when [on] says that something happened and it [isStale] now, when another page opens over the one
/// it was said on, and when that page is closed, unless it [outlives] that. News does, an [action] doesn't. [onGone] is
/// called once it is gone, for whatever reason.
void say(
  BuildContext context,
  String message, {
  String? action,
  VoidCallback? onAction,
  Listenable? on,
  bool Function()? isStale,
  bool? outlives,
  VoidCallback? onGone,
}) {
  final bar = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
  MessageRoom._dock.value = Dock.height;
  final shown = bar.showSnackBar(
    SnackBar(
      content: Text(message),
      // Long enough to read it twice, at the pace of someone who takes their time.
      duration: Duration(milliseconds: (action == null ? 3000 : 5000) + message.length * 50),
      persist: false,
      action: action == null ? null : SnackBarAction(label: action, onPressed: onAction ?? () {}),
    ),
  );
  var isGone = false;
  void check() {
    if (isStale?.call() ?? false) bar.hideCurrentSnackBar();
  }

  on?.addListener(check);
  unawaited(
    shown.closed.whenComplete(() {
      isGone = true;
      on?.removeListener(check);
      onGone?.call();
    }),
  );
  // A sheet or menu isn't a page: what was said on it is about what is below.
  if (ModalRoute.of(context) case final PageRoute<Object?> page) {
    void leave() => isGone ? null : bar.hideCurrentSnackBar();
    if (!(outlives ?? action == null)) unawaited(page.popped.then((_) => leave()));
    MessageSweeper._said = (page, leave);
  }
}

/// Takes messages away when another page opens over theirs, where they would lie on buttons they have nothing to do with.
class MessageSweeper extends NavigatorObserver {
  /// The page that the last message was said on, and how to make that go.
  static (PageRoute<Object?>, VoidCallback)? _said;

  @override
  void didPush(Route<Object?> route, Route<Object?>? previousRoute) {
    if (_said case (final page, final leave) when route is PageRoute && page == previousRoute) leave();
  }
}

/// Keeps messages clear of the dock and no wider than reads well, also when the window changes under them. Belongs below
/// every [Theme] that has pages in it.
class MessageRoom extends StatelessWidget {
  const MessageRoom({super.key, required this.child});
  final Widget child;

  /// How tall the dock was when the last message came.
  static final _dock = ValueNotifier(kDockHeight);

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: _dock,
    child: child,
    builder: (context, dock, child) {
      final theme = Theme.of(context), side = max(Gap.l, (MediaQuery.sizeOf(context).width - 440) / 2);
      final foot = MediaQuery.viewPaddingOf(context).bottom + dock + Gap.xl;
      final messages = theme.snackBarTheme.copyWith(insetPadding: EdgeInsets.fromLTRB(side, 0, side, foot));
      return Theme(
        data: theme.copyWith(snackBarTheme: messages),
        child: child!,
      );
    },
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

/// How far a long job is, in words. The job watches [isStopped] and gives up when it can.
class Progress extends ValueNotifier<String> {
  Progress() : super('');
  bool get isStopped => _stopped.isCompleted;
  final _stopped = Completer<void>();
  void stop() {
    _stopped.complete();
    value = 'Stopping';
  }

  /// What comes of [work], or null as soon as the user stops it. Then [work] still has to end by itself.
  Future<T?> unlessStopped<T>(Future<T> work) => Future.any([work, _stopped.future.then((_) => null)]);
}

/// Like [attempt], but holds the screen with a short explanation while slow work runs.
Future<T?> attemptSlowly<T>(BuildContext context, String doing, Future<T> Function() work) =>
    _hold(context, doing, null, null, () => attempt(context, work));

/// Like [attemptSlowly], for jobs long enough to say how far they are, with a button to [stop] them.
Future<T?> attemptInSteps<T>(
  BuildContext context,
  String doing,
  Future<T> Function(Progress progress) work, {
  String stop = 'Stop',
}) {
  final progress = Progress();
  return _hold(context, doing, progress, stop, () => attempt(context, () => work(progress)));
}

Future<T?> _hold<T>(
  BuildContext context,
  String doing,
  Progress? progress,
  String? stop,
  Future<T?> Function() work,
) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  final route = DialogRoute<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => PopScope(
      canPop: false,
      child: Dialog(
        child: Padding(
          padding: const EdgeInsets.all(Gap.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox.square(dimension: 24, child: CircularProgressIndicator(strokeWidth: 3)),
                  const SizedBox(width: Gap.l),
                  Flexible(
                    child: progress == null
                        ? Text(doing, style: context.text.titleMedium)
                        : ConstrainedBox(
                            constraints: const BoxConstraints(minWidth: 180),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(doing, style: context.text.titleMedium),
                                ValueListenableBuilder(
                                  valueListenable: progress,
                                  builder: (context, step, _) => Text(
                                    step,
                                    style: context.text.bodyMedium!.copyWith(color: context.palette.quiet),
                                  ),
                                ),
                              ],
                            ),
                          ),
                  ),
                ],
              ),
              // Under the words, which need the whole width where the screen is small or the letters are large.
              if (progress != null && stop != null) ...[
                const SizedBox(height: Gap.s),
                ListenableBuilder(
                  listenable: progress,
                  builder: (_, _) =>
                      TextButton(onPressed: progress.isStopped ? null : progress.stop, child: Text(stop)),
                ),
              ],
            ],
          ),
        ),
      ),
    ),
  );
  navigator.push(route);
  try {
    return await work();
  } finally {
    if (route.isActive) navigator.removeRoute(route);
  }
}

/// A question that needs an answer before anything else. The safest answers come first in [actions] and the main one
/// last; when they don't fit beside each other, the main one ends up on top.
class Question extends StatelessWidget {
  const Question({super.key, required this.title, required this.body, required this.actions});
  final String title;
  final Widget body;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    // Above the keyboard of a phone on its side there is room for the question and the field, with the buttons beside it.
    final isLow = context.isCramped, isBeside = isLow && context.isRoomy;
    return AlertDialog(
      // With large text and a keyboard there may be little room left.
      scrollable: true,
      insetPadding: isLow ? const EdgeInsets.symmetric(horizontal: Gap.xl, vertical: Gap.xs) : null,
      titlePadding: isLow ? const EdgeInsets.fromLTRB(Gap.xl, Gap.m, Gap.xl, 0) : null,
      contentPadding: isLow ? const EdgeInsets.fromLTRB(Gap.xl, Gap.s, Gap.xl, Gap.xs) : null,
      actionsPadding: isLow ? const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.xs) : null,
      title: isBeside
          ? Row(
              spacing: Gap.s,
              children: [
                Expanded(child: Text(title)),
                ...actions,
              ],
            )
          : Text(title),
      content: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 400), child: body),
      actionsOverflowDirection: VerticalDirection.up,
      actionsOverflowButtonSpacing: Gap.s,
      actions: isBeside ? null : actions,
    );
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
      builder: (context) => Question(
        title: title,
        body: Text(body),
        actions: [
          // Enter does what was asked for, but nothing that is lost for good.
          TextButton(autofocus: danger, onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(
            autofocus: !danger,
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

/// Asks for one line of text. Null if the user backs out. [check] says what is wrong with an answer, if anything.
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
  String? Function(String typed)? check,
}) => showDialog<String>(
  context: context,
  // A slip of the finger shouldn't lose what was typed.
  barrierDismissible: false,
  builder: (_) => _AskText(title, action, initial, hint, body, error, secret, allowEmpty, keyboard, check),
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
    this.check,
  );
  final String title, action, initial;
  final String? hint, body, error;
  final bool secret, allowEmpty;
  final TextInputType? keyboard;
  final String? Function(String typed)? check;

  @override
  State<_AskText> createState() => _AskTextState();
}

class _AskTextState extends State<_AskText> {
  late final _text = TextEditingController(text: widget.initial)
    ..selection = TextSelection(baseOffset: 0, extentOffset: widget.initial.length);
  final _focus = FocusNode();
  late bool _hidden = widget.secret;
  late String? _error = widget.error;

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _done() {
    if (_text.text.isEmpty && !widget.allowEmpty) return;
    final wrong = widget.check?.call(_text.text);
    if (wrong == null) return Navigator.pop(context, _text.text);
    setState(() => _error = wrong);
    _focus.requestFocus();
    _text.selection = TextSelection(baseOffset: 0, extentOffset: _text.text.length);
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.pop(context)},
    child: Question(
      title: widget.title,
      body: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.body != null) ...[Text(widget.body!), const SizedBox(height: Gap.l)],
            TextField(
              controller: _text,
              focusNode: _focus,
              autofocus: true,
              obscureText: _hidden,
              enableSuggestions: !widget.secret,
              autocorrect: !widget.secret,
              keyboardType: widget.keyboard,
              onChanged: (_) => setState(() => _error = null),
              onSubmitted: (_) => _done(),
              // With what is wrong below it, where the room is so low that this scrolls.
              scrollPadding: EdgeInsets.fromLTRB(20, 20, 20, _error == null ? 20 : 48),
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
    ),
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
  Widget build(BuildContext context) {
    // On a phone on its side the picture goes beside the words, so that the button below them stays in sight.
    final isLow = context.isLow;
    final words = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 360),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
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
            SizedBox(height: isLow ? Gap.l : Gap.xl),
            Wrap(spacing: Gap.s, runSpacing: Gap.s, alignment: WrapAlignment.center, children: actions),
          ],
        ],
      ),
    );
    return Center(
      child: SingleChildScrollView(
        padding: EdgeInsets.symmetric(horizontal: Gap.xl, vertical: isLow ? Gap.s : Gap.xl),
        child: Flex(
          direction: isLow ? Axis.horizontal : Axis.vertical,
          mainAxisSize: MainAxisSize.min,
          spacing: isLow ? Gap.xl : Gap.l,
          children: [
            ?leading,
            if (icon != null) Icon(icon, size: 40, color: context.palette.quiet),
            isLow ? Flexible(child: words) : words,
          ],
        ),
      ),
    );
  }
}

/// Takes the place of anything that fails to draw, which would otherwise be a blank gray area. It may land outside the
/// app's own theme, so it leans on nothing.
class Broken extends StatelessWidget {
  const Broken({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), navigator = Navigator.maybeOf(context);
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Material(
        color: theme.colorScheme.surface,
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(Gap.xl),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text("This couldn't be shown", style: theme.textTheme.titleLarge, textAlign: TextAlign.center),
                const SizedBox(height: Gap.s),
                Text('Go back and try again.', style: theme.textTheme.bodyMedium, textAlign: TextAlign.center),
                if (navigator != null && navigator.canPop()) ...[
                  const SizedBox(height: Gap.l),
                  FilledButton(onPressed: navigator.maybePop, child: const Text('Go back')),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
