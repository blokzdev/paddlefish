import 'package:material_ui/material_ui.dart';

import '../../ui/scrolls_by_key.dart';
import '../../ui/sheet.dart';
import '../../ui/tokens.dart';

const _shortcuts = {
  'Documents': {
    'Open a PDF': 'Ctrl O',
    'Create PDF': 'Ctrl N',
    'Save': 'Ctrl S',
    'Save a copy': 'Ctrl Shift S',
    'Print': 'Ctrl P',
    'Close the document': 'Ctrl W',
  },
  'Navigation': {
    'Next and previous screen': 'Space, Shift Space',
    'Next and previous page': 'Ctrl PgDn, Ctrl PgUp',
    'First and last page': 'Home, End',
    'Go to page': 'Ctrl G',
    'Previous view': 'Alt ←',
    'Search': 'Ctrl F',
    'Next and previous match': 'F3, Shift F3',
    'Add bookmark': 'Ctrl B',
    'Open context menu': 'Shift F10',
    'Switch between page and toolbars': 'F6',
  },
  'Zoom': {'Zoom in and out': 'Ctrl +, Ctrl −', 'Fit page': 'Ctrl 0', 'Actual size': 'Ctrl 1', 'Fit width': 'Ctrl 2'},
  'Editing': {
    'Undo': 'Ctrl Z',
    'Redo': 'Ctrl Y',
    'Copy text or annotation': 'Ctrl C',
    'Paste annotation': 'Ctrl V',
    'Move annotation': 'Arrows',
    'Move further': 'Shift and arrows',
    'Delete annotation': 'Delete',
  },
  'Edit text and pictures': {
    'Select several': 'Shift click',
    'Next and previous text': 'Tab, Shift Tab',
    'Edit selected text': 'Enter',
    'Bold and italic': 'Ctrl B, Ctrl I',
    'Finish typing': 'Esc',
    'Move selection': 'Arrows',
  },
  'Organize pages': {
    'Move between pages': 'Arrows, Home, End',
    'Select a page': 'Space',
    'Select a range': 'Shift and arrows, Shift click',
    'Select all': 'Ctrl A',
    'Rotate right and left': 'Ctrl R, Ctrl Shift R',
    'Done': 'Ctrl S',
    'Delete': 'Delete',
  },
  'Forms': {'Next and previous field': 'Tab, Shift Tab', 'Check, choose or sign': 'Space', 'Leave a field': 'Esc'},
};

Future<void> showShortcuts(BuildContext context) => showSheet<void>(
  context,
  builder: (context) => SheetBody(
    title: 'Keyboard shortcuts',
    children: [
      ScrollsByKey(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final MapEntry(key: group, value: keys) in _shortcuts.entries) ...[
              Padding(
                padding: EdgeInsets.only(top: group == _shortcuts.keys.first ? 0 : Gap.l, bottom: Gap.xs),
                child: GroupTitle(group),
              ),
              for (final MapEntry(key: does, value: keys) in keys.entries)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: MergeSemantics(
                    child: Row(
                      children: [
                        Expanded(child: Text(does, style: context.text.bodyMedium)),
                        const SizedBox(width: Gap.m),
                        Text(keys, style: context.text.labelMedium!.copyWith(color: context.palette.quiet)),
                      ],
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    ],
  ),
);
