import 'package:flutter/widgets.dart';

import '../../ui/tokens.dart';
import 'viewer_model.dart';

/// What the top bar shows besides the menu, which offers the rest. Whatever stays keeps its place: a phone has undo and
/// redo while there is work going on, and undo and search while reading.
class BarRoom {
  BarRoom.of(BuildContext context, ViewerModel viewer)
    : this._(context.isRoomy, viewer, viewer.mode != ViewerMode.read || !viewer.markup.isIdle);

  BarRoom._(bool isRoomy, ViewerModel viewer, bool isWorking)
    // Stays when there is nothing left to undo, or something else would land under a finger tapping it twice.
    : undo = isWorking || viewer.canUndo || viewer.canRedo,
      redo = isWorking || isRoomy && (viewer.canUndo || viewer.canRedo),
      search = isRoomy || !isWorking,
      bookmark = viewer.canBookmark && (isRoomy || !isWorking && !viewer.canSave && !viewer.canUndo && !viewer.canRedo);

  final bool undo, redo, search, bookmark;
}
