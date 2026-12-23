import 'dart:async';
import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../ui/tokens.dart';
import 'viewer_model.dart';
import 'viewer_screen.dart';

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

/// How far the pages are pushed up to keep what is being worked on clear of the dock and the keyboard. Unlike scrolling,
/// this works on the last lines of the last page, and puts everything back where it was afterwards.
class Lift extends ValueNotifier<double> {
  Lift() : super(0);
  Object? _by;

  void hold(Object by, double height) {
    _by = by;
    value = max(0, height);
  }

  void letGo(Object by) {
    if (_by == by) value = 0;
  }
}

/// For something on the page that is being worked on: keeps it clear of the dock as that opens, grows and rides up on
/// the keyboard.
mixin AboveDock<T extends StatefulWidget> on State<T>, WidgetsBindingObserver {
  ViewerModel get viewer;

  /// The box that has to stay in sight, on [desk]. Null if it isn't there right now.
  Rect? boxOn(RenderBox desk);

  Timer? _settled;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    stayInSight();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _settled?.cancel();
    final lift = viewer.lift;
    WidgetsBinding.instance.addPostFrameCallback((_) => lift.letGo(this));
    super.dispose();
  }

  @override
  void didChangeMetrics() => stayInSight();

  /// Call whenever the box or the dock changes. Looks now, and again once the dock has finished moving.
  void stayInSight() {
    WidgetsBinding.instance.addPostFrameCallback((_) => _look());
    _settled?.cancel();
    _settled = Timer(Motion.morph + const Duration(milliseconds: 60), _look);
  }

  /// The end of the box that [key] is on, which is where someone typing is looking.
  static Rect? endOf(GlobalKey key, RenderBox desk) {
    final box = key.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    final end = box.localToGlobal(Offset(0, box.size.height), ancestor: desk), height = min(box.size.height, 64.0);
    return Rect.fromLTWH(end.dx, end.dy - height, box.size.width, height);
  }

  void _look() {
    if (!mounted) return;
    final dock = viewer.dock.currentContext?.findRenderObject() as RenderBox?;
    final desk = viewer.desk.currentContext?.findRenderObject() as RenderBox?;
    if (dock == null || !dock.hasSize || desk == null) return;
    final box = boxOn(desk);
    if (box == null) return;
    final ceiling = MediaQuery.paddingOf(context).top + ViewerScreen.barHeight + Gap.s;
    final hidden = box.bottom + Gap.m - dock.localToGlobal(Offset.zero).dy;
    viewer.lift.hold(this, min(hidden, box.top - ceiling));
  }
}
