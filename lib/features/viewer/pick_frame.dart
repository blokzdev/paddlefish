import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart' show PdfViewerController;

import '../../ui/tokens.dart';

/// The line around whatever is picked on a page. Goes in a [Stack].
class PickBorder extends StatelessWidget {
  const PickBorder(this.box, {super.key});
  final Rect box;

  @override
  Widget build(BuildContext context) => Positioned.fromRect(
    rect: box,
    child: IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border.all(color: context.palette.roe, width: 1.5),
          borderRadius: BorderRadius.circular(3),
        ),
      ),
    ),
  );
}

/// A small round handle with a finger-sized area to grab. Goes in a [Stack].
class PickHandle extends StatelessWidget {
  const PickHandle({
    super.key,
    required this.at,
    required this.label,
    required this.onStart,
    required this.onDrag,
    required this.onEnd,
  });
  final Offset at;
  final String label;
  final VoidCallback onStart, onEnd;
  final void Function(DragUpdateDetails) onDrag;

  @override
  Widget build(BuildContext context) => Positioned.fromRect(
    rect: Rect.fromCenter(center: at, width: 44, height: 44),
    child: Semantics(
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        dragStartBehavior: DragStartBehavior.down,
        onPanStart: (_) => onStart(),
        onPanUpdate: onDrag,
        onPanEnd: (_) => onEnd(),
        child: Center(
          child: Container(
            width: 16,
            height: 16,
            decoration: BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
              border: Border.all(color: context.palette.roe, width: 3),
            ),
          ),
        ),
      ),
    ),
  );
}

/// For a field that types straight onto the page: lifts the page when the keyboard would cover it.
mixin AboveKeyboard<T extends StatefulWidget> on State<T>, WidgetsBindingObserver {
  /// Goes on the box that has to stay in sight.
  final typingBox = GlobalKey();
  PdfViewerController get pdf;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeMetrics() => WidgetsBinding.instance.addPostFrameCallback((_) => clearKeyboard());

  void clearKeyboard() {
    if (!mounted) return;
    final box = typingBox.currentContext?.findRenderObject() as RenderBox?;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    if (box == null || keyboard == 0) return;
    final bottom = box.localToGlobal(Offset(0, box.size.height)).dy;
    // Room for the dock with its options above the keyboard.
    final hidden = bottom - (MediaQuery.sizeOf(context).height - keyboard - 230);
    if (hidden > 0) {
      pdf.value = pdf.value.clone()..setTranslationRaw(pdf.value.storage[12], pdf.value.storage[13] - hidden, 0);
    }
  }
}
