import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import 'keys.dart';
import 'sheet.dart';
import 'tokens.dart';

/// The one floating bar at the bottom of a document. Whatever the reader is doing, its tools are here.
class Dock extends StatelessWidget {
  const Dock({super.key, required this.children, this.onDone, this.onClose, this.above, required this.id});

  final List<Widget> children;

  /// The way out of what the dock is for. Always first and always in sight, however many tools follow.
  final VoidCallback? onDone;

  /// The way back from one thing that was picked, which stays in what the reader is doing.
  final VoidCallback? onClose;

  /// Options for the active tool, shown over the bar.
  final Widget? above;

  /// Changes when the dock takes on another role, so it morphs instead of jumping.
  final Object id;

  /// Not a plain tick, which is one of the things to put on a page.
  static const doneIcon = Icons.check_circle_outline_rounded;

  /// How tall the dock on the screen is now, with its options. Notes appear above it.
  static double get height {
    final box = _Shown._all.lastOrNull?.context.findRenderObject() as RenderBox?;
    return box != null && box.hasSize ? box.size.height : kDockHeight;
  }

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    // Like the system's own bars, it doesn't grow without end: past this, tools would slide out of sight.
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: _Shown(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedSwitcher(
              duration: still ? Duration.zero : Motion.quick,
              // Not a SizeTransition, which would cut off the shadow.
              transitionBuilder: (child, a) => FadeTransition(
                opacity: a,
                child: AnimatedBuilder(
                  animation: a,
                  builder: (context, child) =>
                      Align(alignment: Alignment.bottomCenter, widthFactor: 1, heightFactor: a.value, child: child),
                  child: child,
                ),
              ),
              child: above == null
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: const EdgeInsets.only(bottom: Gap.s),
                      // Words only: what they cover can be tapped all the same.
                      child: IgnorePointer(
                        ignoring: above is DockHint,
                        child: FloatingSurface(child: above!),
                      ),
                    ),
            ),
            FloatingSurface(
              child: AnimatedSize(
                duration: still ? Duration.zero : Motion.morph,
                curve: Motion.curve,
                child: ConstrainedBox(
                  key: ValueKey(id),
                  constraints: const BoxConstraints(minHeight: kDockHeight),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (onDone != null) ...[
                        const SizedBox(width: 6),
                        DockButton(icon: doneIcon, label: 'Done', onPressed: onDone),
                        const DockDivider(),
                      ],
                      if (onClose != null) ...[
                        const SizedBox(width: 6),
                        DockButton(icon: Icons.close_rounded, label: 'Deselect', onPressed: onClose),
                        const DockDivider(),
                      ],
                      Flexible(
                        child: FadingEdges(
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            padding: EdgeInsets.only(left: onDone == null && onClose == null ? 6 : 0, right: 6),
                            child: Row(mainAxisSize: MainAxisSize.min, children: children),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// What to do next, in a few words above the dock.
class DockHint extends StatelessWidget {
  const DockHint(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: Gap.l, vertical: Gap.m),
    child: Semantics(
      liveRegion: true,
      child: Text(text, style: context.text.bodyMedium, textAlign: TextAlign.center),
    ),
  );
}

/// Remembers which docks there are, the one on top last.
class _Shown extends StatefulWidget {
  const _Shown({required this.child});
  final Widget child;
  static final _all = <State<_Shown>>[];

  @override
  State<_Shown> createState() => _ShownState();
}

class _ShownState extends State<_Shown> {
  double _height = 0;

  /// A note already on the screen would lie over the options that open where it is.
  bool _grown(SizeChangedLayoutNotification _) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final height = Dock.height, hasGrown = height > _height + Gap.l;
      _height = height;
      if (hasGrown) ScaffoldMessenger.maybeOf(context)?.removeCurrentSnackBar();
    });
    return true;
  }

  @override
  void initState() {
    super.initState();
    _Shown._all.add(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _height = mounted ? Dock.height : 0);
  }

  @override
  void dispose() {
    _Shown._all.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => NotificationListener<SizeChangedLayoutNotification>(
    onNotification: _grown,
    child: SizeChangedLayoutNotifier(child: widget.child),
  );
}

/// Fades out the side where there is more to scroll to.
class FadingEdges extends StatefulWidget {
  const FadingEdges({super.key, required this.child});
  final Widget child;

  @override
  State<FadingEdges> createState() => _FadingEdgesState();
}

class _FadingEdgesState extends State<FadingEdges> {
  bool _before = false, _after = false;
  ScrollPosition? _at;

  bool _look(ScrollMetrics m, BuildContext? from) {
    if (from != null) _at = Scrollable.maybeOf(from)?.position;
    final before = m.extentBefore > 1, after = m.extentAfter > 1;
    if (before != _before || after != _after) {
      setState(() {
        _before = before;
        _after = after;
      });
    }
    return false;
  }

  @override
  Widget build(BuildContext context) => NotificationListener<ScrollMetricsNotification>(
    onNotification: (n) => _look(n.metrics, n.context),
    child: NotificationListener<ScrollUpdateNotification>(
      onNotification: (n) => _look(n.metrics, n.context),
      child: ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (box) {
          final edge = 28 / box.width;
          return LinearGradient(
            colors: [Color(_before ? 0 : 0xFF000000), Colors.black, Colors.black, Color(_after ? 0 : 0xFF000000)],
            stops: [0, edge, 1 - edge, 1],
          ).createShader(box);
        },
        // A mouse has no finger to swipe with, and its wheel only turns up and down.
        child: Listener(
          onPointerSignal: (e) {
            final at = _at;
            if (e is! PointerScrollEvent || at == null || !(_before || _after)) return;
            GestureBinding.instance.pointerSignalResolver.register(e, (_) {
              final by = e.scrollDelta.dx + e.scrollDelta.dy;
              at.jumpTo((at.pixels + by).clamp(at.minScrollExtent, at.maxScrollExtent));
            });
          },
          child: ScrollConfiguration(
            behavior: ScrollConfiguration.of(context)
                .copyWith(dragDevices: PointerDeviceKind.values.toSet(), scrollbars: false),
            child: widget.child,
          ),
        ),
      ),
    ),
  );
}

/// A raised card that floats over the page. What is on it stays apart for screen readers, which would otherwise read it out
/// as one thing with one button, as large as the screen.
class FloatingSurface extends StatelessWidget {
  const FloatingSurface({super.key, required this.child, this.radius = Corner.l});
  final Widget child;
  final double radius;

  @override
  Widget build(BuildContext context) => Material(
    color: context.palette.raised,
    elevation: 8,
    shadowColor: Colors.black.withValues(alpha: 0.45),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(radius),
      side: BorderSide(color: context.palette.hairline),
    ),
    clipBehavior: Clip.antiAlias,
    child: Semantics(container: true, explicitChildNodes: true, child: child),
  );
}

/// Shows that what is in it has the keys, as the theme does for plain buttons. After a tap there is nothing to show.
class FocusRing extends StatefulWidget {
  const FocusRing({super.key, required this.child, this.radius = Corner.m});
  final Widget child;
  final double radius;

  @override
  State<FocusRing> createState() => _FocusRingState();
}

class _FocusRingState extends State<FocusRing> {
  bool _isShown = false;

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onFocusChange: (has) =>
        setState(() => _isShown = has && FocusManager.instance.highlightMode == FocusHighlightMode.traditional),
    child: DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(widget.radius),
        border: _isShown ? Border.all(color: context.palette.roe, width: 2.5) : null,
      ),
      child: widget.child,
    ),
  );
}

/// One item in the dock. Shows its label under the icon unless [compact].
class DockButton extends StatelessWidget {
  const DockButton({
    super.key,
    required this.icon,
    required this.label,
    this.onPressed,
    this.onOpen,
    this.selected = false,
    this.compact = false,
    this.tint,
    this.keys,
    String? name,
  }) : name = name ?? label;

  final IconData icon;
  final String label;

  /// What it is called where there is more room, and for screen readers.
  final String name;
  final VoidCallback? onPressed;

  /// Instead of [onPressed], for what opens beside the button. It is told where the button is.
  final ValueChanged<Rect>? onOpen;
  final bool selected, compact;

  /// Colour the tool will draw with, shown as a small bar under its icon.
  final Color? tint;

  /// The keyboard shortcut, if there is one.
  final String? keys;

  @override
  Widget build(BuildContext context) {
    final open = onOpen, press = open == null ? onPressed : () => open(context.place);
    final color = press == null
        ? context.palette.quiet.withValues(alpha: 0.45)
        : selected
        ? context.colors.onPrimaryContainer
        : context.colors.onSurface;
    // A tip that only repeats the label would be in the way.
    return TooltipVisibility(
      visible: compact || name != label || keys != null && hasKeyboard,
      child: Tooltip(
        message: keys == null ? name : withKeys(name, keys!),
        excludeFromSemantics: true,
        child: Semantics(
          button: true,
          selected: selected,
          enabled: press != null,
          label: name,
          excludeSemantics: true,
          onTap: press,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: FocusRing(
              child: InkWell(
                onTap: press,
                borderRadius: BorderRadius.circular(Corner.m),
                child: AnimatedContainer(
                  duration: Motion.quick,
                  constraints: BoxConstraints(minWidth: compact ? 44 : 52, minHeight: 48),
                  // Labels grow with the text size, and so must the space between them.
                  padding: EdgeInsets.symmetric(horizontal: MediaQuery.textScalerOf(context).scale(10) - 7),
                  decoration: BoxDecoration(
                    color: selected
                        ? context.colors.primaryContainer
                        : context.colors.primaryContainer.withValues(alpha: 0),
                    borderRadius: BorderRadius.circular(Corner.m),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(icon, size: 22, color: color),
                      if (tint != null)
                        Container(
                          width: 20,
                          height: 4,
                          decoration: BoxDecoration(
                            color: tint,
                            borderRadius: BorderRadius.circular(2),
                            // Black must show on a dark bar, and white on a light one.
                            border: Border.all(
                              color: context.colors.onSurface.withValues(alpha: context.isDark ? 0.7 : 0.25),
                              width: context.isDark ? 1 : 0.5,
                            ),
                          ),
                        ),
                      if (!compact) ...[
                        // The names line up, with or without a color above them.
                        SizedBox(height: tint == null ? 5 : 1),
                        Text(label, maxLines: 1, style: context.text.labelSmall!.copyWith(color: color)),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class DockDivider extends StatelessWidget {
  const DockDivider({super.key});

  @override
  Widget build(BuildContext context) => Container(
    width: 1,
    height: 28,
    margin: const EdgeInsets.symmetric(horizontal: 6),
    color: context.palette.hairline,
  );
}
