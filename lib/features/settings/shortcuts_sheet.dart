import 'package:material_ui/material_ui.dart';

import '../../ui/tokens.dart';

const _shortcuts = {
  'Open a PDF': 'Ctrl O',
  'Make a PDF': 'Ctrl N',
  'Search': 'Ctrl F',
  'Next match': 'F3',
  'Save': 'Ctrl S',
  'Save a copy': 'Ctrl Shift S',
  'Print': 'Ctrl P',
  'Undo': 'Ctrl Z',
  'Redo': 'Ctrl Y',
  'Go to a page': 'Ctrl G',
  'Next screen': 'Space',
  'First and last page': 'Home, End',
  'Zoom': 'Ctrl +, Ctrl −',
  'Fit the page': 'Ctrl 0',
  'Bookmark this page': 'Ctrl B',
  'Close the document': 'Ctrl W',
};

Future<void> showShortcuts(BuildContext context) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (context) => SafeArea(
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Keyboard shortcuts', style: context.text.titleLarge),
          const SizedBox(height: Gap.m),
          for (final MapEntry(key: does, value: keys) in _shortcuts.entries)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: Gap.s),
              child: MergeSemantics(
                child: Row(
                  children: [
                    Expanded(child: Text(does, style: context.text.bodyLarge)),
                    Text(keys, style: context.text.labelLarge!.copyWith(color: context.palette.quiet)),
                  ],
                ),
              ),
            ),
        ],
      ),
    ),
  ),
);
