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

/// The area to take hold of something by. Goes in a [Stack]. What moves the pages without a finger or a button still
/// does: the wheel, and two fingers on a trackpad.
class PickGrab extends StatelessWidget {
  const PickGrab({
    super.key,
    required this.viewer,
    required this.box,
    required this.onStart,
    required this.onDrag,
    required this.onEnd,
    required this.onTap,
    this.onHold,
    this.onMenu,
    this.cursor = SystemMouseCursors.move,
  });
  final ViewerModel viewer;

  /// What to take hold of. However small it is, there is enough around it for a finger.
  final Rect box;
  final void Function(DragStartDetails) onStart;
  final void Function(DragUpdateDetails) onDrag;
  final VoidCallback onEnd;
  final void Function(TapUpDetails) onTap;
  final void Function(LongPressStartDetails)? onHold;

  /// Told where on the screen a right-click was.
  final ValueChanged<Offset>? onMenu;
  final MouseCursor cursor;

  static const _hands = {
    PointerDeviceKind.touch,
    PointerDeviceKind.mouse,
    PointerDeviceKind.stylus,
    PointerDeviceKind.invertedStylus,
  };

  @override
  Widget build(BuildContext context) => Positioned.fromRect(
    rect: Rect.fromCenter(center: box.center, width: max(44, box.width), height: max(44, box.height)),
    child: Listener(
      onPointerSignal: viewer.passOn,
      onPointerPanZoomStart: viewer.passOn,
      child: MouseRegion(
        cursor: cursor,
        child: _Nimble(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            dragStartBehavior: DragStartBehavior.down,
            supportedDevices: _hands,
            onPanStart: onStart,
            onPanUpdate: onDrag,
            onPanEnd: (_) => onEnd(),
            onTapUp: onTap,
            onLongPressStart: onHold,
            onSecondaryTapUp: onMenu == null ? null : (at) => onMenu!(at.globalPosition),
          ),
        ),
      ),
    ),
  );
}

/// Lets drags begin sooner than usual. Whoever has already picked something means to move it, even if only by a little.
class _Nimble extends StatelessWidget {
  const _Nimble({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => MediaQuery(
    data: MediaQuery.of(context).copyWith(gestureSettings: const DeviceGestureSettings(touchSlop: 6)),
    child: child,
  );
}

/// A small handle with a finger-sized area to grab: round, or a bar for one that only goes sideways. Goes in a [Stack].
class PickHandle extends StatelessWidget {
  const PickHandle({
    super.key,
    required this.at,
    required this.label,
    required this.onStart,
    required this.onDrag,
    required this.onEnd,
    this.isBar = false,
  });
  final Offset at;
  final String label;
  final bool isBar;
  final VoidCallback onStart, onEnd;
  final void Function(DragUpdateDetails) onDrag;

  @override
  Widget build(BuildContext context) => Positioned.fromRect(
    rect: Rect.fromCenter(center: at, width: 44, height: 44),
    child: Semantics(
      label: label,
      child: MouseRegion(
        cursor: isBar ? SystemMouseCursors.resizeLeftRight : SystemMouseCursors.grab,
        child: _Nimble(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            dragStartBehavior: DragStartBehavior.down,
            supportedDevices: PickGrab._hands,
            onPanStart: (_) => onStart(),
            onPanUpdate: onDrag,
            onPanEnd: (_) => onEnd(),
            child: Center(
              child: Container(
                width: isBar ? 9 : 16,
                height: isBar ? 28 : 16,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: context.palette.roe, width: isBar ? 2.5 : 3),
                ),
              ),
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

  /// Whether the pages glide there.
  bool glides = true;

  void hold(Object by, double height) {
    _by = by;
    glides = true;
    value = max(0, height);
  }

  /// The pages have just scrolled by [height] instead, so nothing is to move.
  void handOver(double height) {
    glides = false;
    value = max(0, value - height);
  }

  void letGo(Object by) {
    if (_by != by) return;
    glides = true;
    value = 0;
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
    _settled = Timer(Motion.morph + const Duration(milliseconds: 60), () => _look(settled: true));
  }

  /// The end of the box that [key] is on, which is where someone typing is looking.
  static Rect? endOf(GlobalKey key, RenderBox desk) {
    final box = key.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    final end = box.localToGlobal(Offset(0, box.size.height), ancestor: desk), height = min(box.size.height, 64.0);
    return Rect.fromLTWH(end.dx, end.dy - height, box.size.width, height);
  }

  void _look({bool settled = false}) {
    if (!mounted) return;
    final dock = viewer.dock.currentContext?.findRenderObject() as RenderBox?;
    final desk = viewer.desk.currentContext?.findRenderObject() as RenderBox?;
    if (dock == null || !dock.hasSize || desk == null) return;
    final box = boxOn(desk);
    if (box == null) return;
    final bar = context.isCramped && viewer.isTyping ? 0 : ViewerScreen.barHeight;
    final ceiling = MediaQuery.paddingOf(context).top + bar + Gap.s;
    final floor = dock.localToGlobal(Offset.zero).dy - Gap.m;
    // What is too large to be seen as a whole is best left where it is, unless hardly any of it shows.
    final bottom = box.height > floor - ceiling ? box.top + 96 : box.bottom;
    final up = min(bottom - floor, box.top - ceiling);
    final rests = (viewer.lift.value - up).abs() < 1, more = up - MediaQuery.viewInsetsOf(context).bottom;
    viewer.lift.hold(this, up);
    // Lifting the pages leaves nothing below them. That is all right behind a keyboard. What goes beyond it becomes
    // scrolling, but not before everything rests: until then the dock may still give way.
    if (!settled || more <= 1) return;
    if (rests) return viewer.lift.handOver(viewer.moves.rise(more));
    _settled = Timer(Motion.quick + const Duration(milliseconds: 60), () => _look(settled: true));
  }
}
