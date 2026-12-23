import 'package:material_ui/material_ui.dart';

/// Gives a text field the keys as soon as it appears. `autofocus` only does that while nothing else on the screen has
/// them, and here the page usually does.
class TakesFocus extends StatefulWidget {
  const TakesFocus({super.key, this.again, required this.builder});

  /// Takes them once more whenever this changes.
  final Object? again;
  final Widget Function(FocusNode focus) builder;

  @override
  State<TakesFocus> createState() => _TakesFocusState();
}

class _TakesFocusState extends State<TakesFocus> {
  final _focus = FocusNode()..requestFocus();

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
