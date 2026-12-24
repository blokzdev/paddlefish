import 'package:material_ui/material_ui.dart';

import '../../ui/scrolls_by_key.dart';
import '../../ui/sheet.dart';
import '../../ui/tokens.dart';

const _shortcuts = {
  'Documents': {
    'Open a PDF': 'Ctrl O',
    'Make a PDF': 'Ctrl N',
    'Save': 'Ctrl S',
    'Save a copy': 'Ctrl Shift S',
    'Print': 'Ctrl P',
    'Close the document': 'Ctrl W',
  },
  'Getting around': {
    'Next and previous screen': 'Space, Shift Space',
    'Next and previous page': 'Ctrl PgDn, Ctrl PgUp',
    'First and last page': 'Home, End',
    'Go to a page': 'Ctrl G',
    'Back to where you were': 'Alt ←',
    'Search': 'Ctrl F',
    'Next and previous match': 'F3, Shift F3',
    'Bookmark this page': 'Ctrl B',
    'What can be done here': 'Shift F10',
  },
  'Size': {
    'Zoom in and out': 'Ctrl +, Ctrl −',
    'Fit whole page': 'Ctrl 0',
    'Actual size': 'Ctrl 1',
    'Fit to width': 'Ctrl 2',
  },
  'Changes': {
    'Undo': 'Ctrl Z',
    'Redo': 'Ctrl Y',
    'Copy words or a mark': 'Ctrl C',
    'Paste a mark': 'Ctrl V',
    'Move a mark': 'Arrows',
    'Move it further': 'Shift and arrows',
    'Delete a mark': 'Delete',
  },
  'Edit text and pictures': {
    'Pick several': 'Shift click',
    'Next and previous text': 'Tab, Shift Tab',
    'Type into picked text': 'Enter',
    'Bold and italic': 'Ctrl B, Ctrl I',
    'Done typing': 'Esc',
    'Move what is picked': 'Arrows',
  },
  'Organize pages': {
    'Get around': 'Arrows, Home, End',
    'Pick a page': 'Space',
    'Pick a range': 'Shift and arrows, Shift click',
    'Pick all': 'Ctrl A',
    'Rotate right and left': 'Ctrl R, Ctrl Shift R',
    'Done': 'Ctrl S',
    'Delete': 'Delete',
  },
  'Forms': {'Next and previous field': 'Tab, Shift Tab', 'Check, choose or sign': 'Space', 'Done with a field': 'Esc'},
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
                child: Text(group, style: context.text.labelMedium!.copyWith(color: context.colors.primary)),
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
