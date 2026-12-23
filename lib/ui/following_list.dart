import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'tokens.dart';

/// A list that brings the row at [follow] into sight, now and whenever it becomes another one.
class FollowingList extends StatefulWidget {
  const FollowingList({
    super.key,
    required this.count,
    required this.follow,
    required this.item,
    this.padding = EdgeInsets.zero,
  });
  final int count;
  final int? follow;
  final IndexedWidgetBuilder item;
  final EdgeInsets padding;

  @override
  State<FollowingList> createState() => _FollowingListState();
}

class _FollowingListState extends State<FollowingList> {
  final _scroll = ScrollController(), _row = GlobalKey();

  @override
  void initState() {
    super.initState();
    _bring(Duration.zero);
  }

  @override
  void didUpdateWidget(FollowingList old) {
    super.didUpdateWidget(old);
    if (old.follow != widget.follow) _bring(Motion.quick);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Rows far away aren't there yet, so go to about where this one will be and look again.
  void _bring(Duration duration, [int tries = 6]) => WidgetsBinding.instance.addPostFrameCallback((_) {
    final follow = widget.follow;
    if (!mounted || follow == null || !_scroll.hasClients || tries == 0) return;
    final position = _scroll.position, box = _row.currentContext?.findRenderObject();
    if (box == null) {
      final all = position.maxScrollExtent + position.viewportDimension;
      final about = all * follow / widget.count - position.viewportDimension / 2;
      _scroll.jumpTo(about.clamp(0, position.maxScrollExtent));
      setState(() {}); // So there is a next frame.
      return _bring(duration, tries - 1);
    }
    final view = RenderAbstractViewport.of(box);
    final low = view.getOffsetToReveal(box, 1).offset, high = view.getOffsetToReveal(box, 0).offset;
    if (position.pixels >= low && position.pixels <= high) return;
    // Not right at the edge, so what comes before and after shows too.
    final to = ((low + high) / 2).clamp(0.0, position.maxScrollExtent);
    duration == Duration.zero || MediaQuery.disableAnimationsOf(context)
        ? _scroll.jumpTo(to)
        : _scroll.animateTo(to, duration: duration, curve: Motion.curve);
  });

  @override
  Widget build(BuildContext context) => ListView.builder(
    controller: _scroll,
    padding: widget.padding,
    itemCount: widget.count,
    itemBuilder: (context, i) =>
        KeyedSubtree(key: i == widget.follow ? _row : ValueKey(i), child: widget.item(context, i)),
  );
}
