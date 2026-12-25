import 'dart:math';

import 'package:collection/collection.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';
import 'tokens.dart';

/// Shows something small over the current screen: a sheet from the bottom on phones, and where there is room a card beside
/// [from], the control that asked for it. Without [from] the card is in the middle.
///
/// It keeps the colors it opened with, unless it follows [look], which says what they are now.
Future<T?> showSheet<T>(
  BuildContext context, {
  Rect? from,
  double width = 420,
  SheetLook? look,
  required WidgetBuilder builder,
}) => context.isRoomy
    ? Navigator.of(context, rootNavigator: true).push(
        _CardRoute<T>(
          from: from,
          width: width,
          builder: builder,
          look: look,
          themes: InheritedTheme.capture(from: context, to: Navigator.of(context, rootNavigator: true).context),
        ),
      )
    : showModalBottomSheet<T>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: look == null ? null : Colors.transparent,
        showDragHandle: look == null,
        builder: look == null
            ? builder
            : (context) => _Following(look, (context) {
                final sheet = Theme.of(context).bottomSheetTheme;
                return Material(
                  color: sheet.backgroundColor,
                  shape: sheet.shape,
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // The same handle as on every other sheet.
                      SizedBox(
                        height: 48,
                        child: Center(
                          child: Container(
                            width: 32,
                            height: 4,
                            decoration: BoxDecoration(
                              color: sheet.dragHandleColor,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                      ),
                      Flexible(child: Builder(builder: builder)),
                    ],
                  ),
                );
              }),
      );

/// Colors that change while a sheet is open, and what to listen to for that.
typedef SheetLook = ({Listenable on, ThemeData Function() theme});

class _Following extends StatelessWidget {
  const _Following(this.look, this.builder);
  final SheetLook look;
  final WidgetBuilder builder;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: look.on,
    builder: (context, _) => Theme(
      data: look.theme(),
      child: Builder(builder: builder),
    ),
  );
}

extension OnScreen on BuildContext {
  /// Where this widget is on the screen, for [showSheet].
  Rect get place {
    final box = findRenderObject()! as RenderBox;
    return box.localToGlobal(Offset.zero) & box.size;
  }
}

/// Below this height, as on a phone on its side, a sheet puts its button beside what it is for.
const _low = 360.0;

/// What most sheets hold: a title, then a few things under each other. Scrolls if it must, and stays above the keyboard.
class SheetBody extends StatelessWidget {
  const SheetBody({
    super.key,
    this.title,
    this.note,
    this.trailing,
    this.footer,
    this.flush = false,
    required this.children,
  }) : count = null,
       item = null,
       above = null,
       scroll = null,
       extent = null;

  /// For lists that can get long.
  const SheetBody.list({
    super.key,
    this.title,
    this.trailing,
    this.above,
    this.scroll,
    this.extent,
    this.footer,
    required int this.count,
    required this.item,
  }) : note = null,
       flush = true,
       children = const [];

  final String? title;

  /// A quiet line under the title.
  final String? note;

  /// Beside the title.
  final Widget? trailing;

  /// Stays in sight below whatever scrolls. Where there is little height it goes beside it.
  final Widget? footer;

  /// Whether the children reach the edges, as rows that can be tapped should.
  final bool flush;
  final List<Widget> children;
  final int? count;
  final IndexedWidgetBuilder? item;

  /// Between the title and the list, such as a search box.
  final Widget? above;
  final ScrollController? scroll;

  /// How tall each item is, if they are all the same.
  final double? extent;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final keyboard = MediaQuery.viewInsetsOf(context).bottom, foot = MediaQuery.paddingOf(context).bottom;
      final height = box.maxHeight - keyboard;
      final isBeside = footer != null && height < _low && box.maxWidth >= 480;
      // What is being typed or drawn comes first. The button says what this is about.
      final showsTitle = title != null && (footer == null || height >= 300);
      return Padding(
        padding: EdgeInsets.only(bottom: keyboard),
        // The same for both, each part with a key, or a field would lose the keyboard as soon as it opens.
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (showsTitle) KeyedSubtree(key: const ValueKey('title'), child: _title(context)),
                  if (above != null) KeyedSubtree(key: const ValueKey('above'), child: above!),
                  Flexible(
                    key: const ValueKey('content'),
                    child: _content(EdgeInsets.only(bottom: footer == null || isBeside ? foot + Gap.l : 0)),
                  ),
                  if (footer != null && !isBeside)
                    Padding(padding: EdgeInsets.fromLTRB(Gap.xl, Gap.l, Gap.xl, foot + Gap.l), child: footer),
                ],
              ),
            ),
            if (isBeside)
              Padding(
                padding: const EdgeInsets.only(right: Gap.l),
                // Scrolls where a keyboard leaves room for one button only.
                child: SingleChildScrollView(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [footer!, if (!showsTitle) ?trailing]),
                ),
              ),
          ],
        ),
      );
    },
  );

  Widget _title(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(Gap.xl, 0, trailing == null ? Gap.xl : Gap.m, flush ? Gap.s : Gap.l),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text(title!, style: context.text.titleLarge, maxLines: 2, overflow: TextOverflow.ellipsis),
              ),
              if (note != null) Text(note!, style: context.text.bodySmall),
            ],
          ),
        ),
        ?trailing,
      ],
    ),
  );

  Widget _content(EdgeInsets end) => item != null
      ? ListView.builder(
          // Whoever goes through the list has done typing, and it needs the room.
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          controller: scroll,
          itemExtent: extent,
          shrinkWrap: true,
          padding: end,
          itemCount: count,
          itemBuilder: item!,
        )
      : SingleChildScrollView(
          padding: flush ? end : end + const EdgeInsets.symmetric(horizontal: Gap.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        );
}

/// A card that grows out of the control it belongs to.
class _CardRoute<T> extends PopupRoute<T> {
  _CardRoute({required this.from, required this.width, required this.builder, required this.themes, this.look});
  final Rect? from;
  final double width;
  final WidgetBuilder builder;
  final CapturedThemes themes;
  final SheetLook? look;

  @override
  Color? get barrierColor => from == null ? Colors.black38 : Colors.transparent;
  @override
  bool get barrierDismissible => true;
  @override
  String get barrierLabel => l10n.close;
  @override
  Duration get transitionDuration => Motion.quick;

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, _) => themes.wrap(
    look == null
        ? Builder(builder: (context) => _card(context, animation))
        : _Following(look!, (context) => _card(context, animation)),
  );

  Widget _card(BuildContext context, Animation<double> animation) {
    final media = MediaQuery.of(context), taken = media.padding + media.viewInsets;
    final isLow = media.size.height - taken.vertical - Gap.s * 2 - Gap.l < _low;
    // Room for the button, which goes beside what it is for then. What opens beside a control has none.
    final width = isLow && from == null ? this.width + 160 : this.width;
    return CustomSingleChildLayout(
      delegate: _Beside(from, taken + EdgeInsets.all(isLow ? Gap.xs : Gap.s), width),
      child: FadeTransition(
        opacity: CurvedAnimation(parent: animation, curve: Motion.curve),
        child: MediaQuery(
          data: media.removePadding(removeTop: true, removeBottom: true).removeViewInsets(removeBottom: true),
          child: Material(
            color: context.colors.surfaceContainerLow,
            elevation: 8,
            shadowColor: Colors.black.withValues(alpha: 0.45),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(Corner.l),
              side: BorderSide(color: context.palette.hairline),
            ),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: EdgeInsets.only(top: isLow ? Gap.s : Gap.l),
              child: Builder(builder: builder),
            ),
          ),
        ),
      ),
    );
  }
}

/// Below the control if there is room, else above it, and always on the screen.
class _Beside extends SingleChildLayoutDelegate {
  _Beside(this.from, this.margin, this.width);
  final Rect? from;
  final EdgeInsets margin;
  final double width;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints box) {
    final room = box.deflate(margin), from = this.from;
    // Long lists stay clear of the control, unless that would leave them too little. The menu of a right-click has no
    // control to stay clear of, and is moved until it fits.
    final beside = from == null || from.isEmpty
        ? 640.0
        : max(_low + Gap.l, max(from.top - margin.top, box.maxHeight - margin.bottom - from.bottom) - Gap.xs);
    return BoxConstraints(
      minWidth: min(width, room.maxWidth),
      maxWidth: min(width, room.maxWidth),
      maxHeight: min(room.maxHeight, beside),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size child) {
    final room = margin.deflateRect(Offset.zero & size);
    final from = this.from;
    if (from == null) return Alignment.center.inscribe(child, room).topLeft;
    final x = from.width > child.width
        ? from.center.dx - child.width / 2
        // Menus of a right-click go to the right of it if they fit, as everywhere else.
        : from.center.dx < size.width / 2 || from.isEmpty && from.left + child.width <= room.right
        ? from.left
        : from.right - child.width;
    final below = from.bottom + Gap.xs, above = from.top - Gap.xs - child.height;
    final y = below + child.height <= room.bottom || above < room.top && size.height - from.bottom > from.top
        ? below
        : above;
    return Offset(
      x.clamp(room.left, max(room.left, room.right - child.width)),
      y.clamp(room.top, max(room.top, room.bottom - child.height)),
    );
  }

  @override
  bool shouldRelayout(_Beside old) => old.from != from || old.margin != margin || old.width != width;
}

/// Options for the thing the user just touched. Resolves to the chosen value.
Future<T?> showChoices<T>(
  BuildContext context, {
  String? title,
  String? note,
  Widget? header,
  Rect? from,
  double width = 340,
  required List<SheetChoice<T>> choices,
}) => showSheet<T>(
  context,
  from: from,
  width: width,
  builder: (context) => SheetBody(
    title: title,
    note: note,
    flush: true,
    children: [
      ?header,
      for (final c in choices) ...[
        if (c.heading != null)
          Padding(padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.m, Gap.xl, Gap.xs), child: GroupTitle(c.heading!)),
        ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: Gap.xl),
          minVerticalPadding: context.isRoomy ? Gap.s : null,
          leading: Icon(c.icon, color: c.danger ? context.colors.error : null),
          title: Text(c.label, style: c.danger ? TextStyle(color: context.colors.error) : null),
          subtitle: c.detail == null ? null : Text(c.detail!),
          onTap: () => Navigator.pop(context, c.value),
        ),
      ],
    ],
  ),
);

class SheetChoice<T> {
  const SheetChoice(this.value, this.icon, this.label, {this.detail, this.danger = false, this.heading});
  final T value;
  final IconData icon;
  final String label;
  final String? detail;
  final bool danger;

  /// Starts a group with this name.
  final String? heading;
}

/// Names a group of rows, the same way everywhere.
class GroupTitle extends StatelessWidget {
  const GroupTitle(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Text(text, style: context.text.labelMedium!.copyWith(color: context.palette.quiet)),
  );
}

/// Two to four options where exactly one is on. In a row if the labels fit, else in more rows.
class Segments<T> extends StatelessWidget {
  const Segments({super.key, required this.options, required this.value, required this.onChanged});
  final Map<T, String> options;
  final T value;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final style = context.text.labelLarge!, scaler = MediaQuery.textScalerOf(context);
    double wide(String label) {
      final text = TextPainter(
        text: TextSpan(text: label, style: style),
        textScaler: scaler,
        textDirection: TextDirection.ltr,
      )..layout();
      final width = text.width;
      text.dispose();
      return width + 2 * Gap.s;
    }

    final widths = [for (final label in options.values) wide(label)];
    final widest = widths.reduce(max), count = options.length;
    return Container(
      padding: const EdgeInsets.all(Gap.xs),
      decoration: BoxDecoration(
        color: context.colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(Corner.m + Gap.xs),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          // Equal parts if the labels fit into them, else as wide as each label needs.
          final isEven = widest * count <= box.maxWidth, spare = box.maxWidth - widths.sum;
          final columns = isEven || spare >= 0
              ? count
              : count == 4 && widest * 2 <= box.maxWidth
              ? 2
              : 1;
          if (columns == count && !isEven) {
            return Row(
              children: [
                for (final (i, MapEntry(:key, :value)) in options.entries.indexed)
                  SizedBox(width: widths[i] + spare / count, child: _option(context, key, value)),
              ],
            );
          }
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final row in options.entries.slices(columns))
                Row(
                  children: [for (final MapEntry(:key, :value) in row) Expanded(child: _option(context, key, value))],
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _option(BuildContext context, T key, String label) => Semantics(
    button: true,
    selected: key == value,
    inMutuallyExclusiveGroup: true,
    child: Material(
      color: key != value
          ? Colors.transparent
          : context.isDark
          ? context.colors.primaryContainer
          : context.palette.raised,
      elevation: key == value ? 1 : 0,
      borderRadius: BorderRadius.circular(Corner.m),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => onChanged(key),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Center(
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: context.text.labelLarge!.copyWith(
                color: key != value
                    ? context.palette.quiet
                    : context.isDark
                    ? context.colors.onPrimaryContainer
                    : context.colors.primary,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Around what a sheet shows only because there is no room beside the pages. Once there is, the sheet closes and [onWide]
/// shows it there.
class UntilWide extends StatefulWidget {
  const UntilWide({super.key, required this.onWide, required this.child});
  final VoidCallback onWide;
  final Widget child;

  @override
  State<UntilWide> createState() => _UntilWideState();
}

class _UntilWideState extends State<UntilWide> {
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Not while a question lies over the sheet.
    if (!context.isWide || !(ModalRoute.of(context)?.isCurrent ?? false)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !context.isWide || !(ModalRoute.of(context)?.isCurrent ?? false)) return;
      Navigator.pop(context);
      widget.onWide();
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// For the bottom of a sheet: what matters most fills the row, with something small [aside]. Where the sheet has its
/// footer at the side, one is above the other.
class FooterRow extends StatelessWidget {
  const FooterRow({super.key, required this.aside, required this.child});
  final Widget aside, child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => box.hasBoundedWidth
        ? Row(
            spacing: Gap.s,
            children: [
              aside,
              Expanded(child: child),
            ],
          )
        : Column(mainAxisSize: MainAxisSize.min, spacing: Gap.s, children: [child, aside]),
  );
}
