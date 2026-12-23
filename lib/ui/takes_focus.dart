import 'package:material_ui/material_ui.dart';

/// Gives a text field the keys as soon as it appears. `autofocus` only does that while nothing else on the screen has
/// them, and here the page usually does.
class TakesFocus extends StatefulWidget {
  const TakesFocus({super.key, this.again, this.keeps = false, required this.builder});

  /// Takes them once more whenever this changes.
  final Object? again;

  /// Takes them back whenever they go to something that has no use for letters, such as a page that was scrolled.
  final bool keeps;
  final Widget Function(FocusNode focus) builder;

  @override
  State<TakesFocus> createState() => _TakesFocusState();
}

class _TakesFocusState extends State<TakesFocus> {
  late final _focus = FocusNode()
    ..addListener(_changed)
    ..requestFocus();

  void _changed() {
    if (!widget.keeps || _focus.hasFocus) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Not while a dialog is open or another window is in use. Both give them back.
      if (!mounted || _focus.hasFocus || ModalRoute.of(context)?.isCurrent == false) return;
      if (WidgetsBinding.instance.lifecycleState case final state? when state != AppLifecycleState.resumed) return;
      final now = FocusManager.instance.primaryFocus?.context;
      if (now?.findAncestorWidgetOfExactType<EditableText>() == null) _focus.requestFocus();
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  @override
  void didUpdateWidget(TakesFocus old) {
    super.didUpdateWidget(old);
    if (old.again != widget.again) _focus.requestFocus();
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(_focus);
}
