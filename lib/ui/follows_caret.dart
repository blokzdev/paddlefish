import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Says where the cursor is, on screen, each time a text field inside wants it in view. Fields that lie on a page have no
/// scroll view around them to see to that.
class FollowsCaret extends SingleChildRenderObjectWidget {
  const FollowsCaret({super.key, required this.onMove, required super.child});
  final void Function(Rect caret) onMove;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderFollowsCaret(onMove);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) =>
      (renderObject as _RenderFollowsCaret).onMove = onMove;
}

class _RenderFollowsCaret extends RenderProxyBox {
  _RenderFollowsCaret(this.onMove);
  void Function(Rect caret) onMove;

  @override
  void showOnScreen({
    RenderObject? descendant,
    Rect? rect,
    Duration duration = Duration.zero,
    Curve curve = Curves.ease,
  }) {
    if (descendant == null || rect == null) return super.showOnScreen(descendant: descendant, rect: rect);
    onMove(MatrixUtils.transformRect(descendant.getTransformTo(null), rect));
  }
}
