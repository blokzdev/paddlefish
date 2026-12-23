import 'package:material_ui/material_ui.dart';

import 'keys.dart';
import 'tokens.dart';

/// The one floating bar at the bottom of a document. Whatever the reader is doing, its tools are here.
class Dock extends StatelessWidget {
  const Dock({super.key, required this.children, this.above, required this.id});

  final List<Widget> children;

  /// Options for the active tool, shown over the bar.
  final Widget? above;

  /// Changes when the dock takes on another role, so it morphs instead of jumping.
  final Object id;

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    // Like the system's own bars, it doesn't grow without end: past this, tools would slide out of sight.
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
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
                    child: FloatingSurface(child: above!),
                  ),
          ),
          FloatingSurface(
            child: AnimatedSize(
              duration: still ? Duration.zero : Motion.morph,
              curve: Motion.curve,
              child: ConstrainedBox(
                key: ValueKey(id),
                constraints: const BoxConstraints(minHeight: kDockHeight),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Row(mainAxisSize: MainAxisSize.min, children: children),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A raised card that floats over the page.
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
    child: child,
  );
}

/// One item in the dock. Shows its label under the icon unless [compact].
class DockButton extends StatelessWidget {
  const DockButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.selected = false,
    this.compact = false,
    this.tint,
    this.keys,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool selected, compact;

  /// Colour the tool will draw with, shown as a small bar under its icon.
  final Color? tint;

  /// The keyboard shortcut, if there is one.
  final String? keys;

  @override
  Widget build(BuildContext context) {
    final color = onPressed == null
        ? context.palette.quiet.withValues(alpha: 0.45)
        : selected
        ? context.colors.onPrimaryContainer
        : context.colors.onSurface;
    // A tip that only repeats the label would be in the way.
    return TooltipVisibility(
      visible: compact || keys != null && hasKeyboard,
      child: Tooltip(
        message: keys == null ? label : withKeys(label, keys!),
        excludeFromSemantics: true,
        child: Semantics(
          button: true,
          selected: selected,
          enabled: onPressed != null,
          label: label,
          excludeSemantics: true,
          onTap: onPressed,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: InkWell(
              onTap: onPressed,
              borderRadius: BorderRadius.circular(Corner.m),
              child: AnimatedContainer(
                duration: Motion.quick,
                constraints: BoxConstraints(minWidth: compact ? 44 : 52, minHeight: 48),
                padding: const EdgeInsets.symmetric(horizontal: 3),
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
                          border: Border.all(color: context.palette.hairline, width: 0.5),
                        ),
                      ),
                    if (!compact) ...[
                      SizedBox(height: tint == null ? 2 : 1),
                      Text(label, maxLines: 1, style: context.text.labelSmall!.copyWith(color: color)),
                    ],
                  ],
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
