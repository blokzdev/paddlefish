import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'tokens.dart';

/// Lets the keys scroll something long that has nothing in it to press. Goes inside what scrolls.
class ScrollsByKey extends StatelessWidget {
  const ScrollsByKey({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    void by(double screens) {
      final at = Scrollable.of(context).position;
      at.moveTo(at.pixels + screens * at.viewportDimension, duration: Motion.quick, curve: Motion.curve);
    }

    return CallbackShortcuts(
      bindings: {
        for (final (key, screens) in const [
          (LogicalKeyboardKey.arrowDown, 0.2),
          (LogicalKeyboardKey.arrowUp, -0.2),
          (LogicalKeyboardKey.pageDown, 0.9),
          (LogicalKeyboardKey.pageUp, -0.9),
          (LogicalKeyboardKey.space, 0.9),
          (LogicalKeyboardKey.home, -1000.0),
          (LogicalKeyboardKey.end, 1000.0),
        ])
          SingleActivator(key): () => by(screens),
      },
      child: Focus(autofocus: true, child: child),
    );
  }
}
