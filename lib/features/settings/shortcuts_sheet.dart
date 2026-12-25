import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../ui/keys.dart';
import '../../ui/scrolls_by_key.dart';
import '../../ui/sheet.dart';
import '../../ui/tokens.dart';

/// By group: what each does, and the keys.
Map<String, Map<String, String>> get _shortcuts => {
  l10n.documents: {
    l10n.openAPdf: 'Ctrl O',
    l10n.createPdf: 'Ctrl N',
    l10n.save: 'Ctrl S',
    l10n.saveACopy: 'Ctrl Shift S',
    l10n.print: 'Ctrl P',
    l10n.closeTheDocument: 'Ctrl W',
  },
  l10n.navigation: {
    l10n.nextAndPreviousScreen: 'Space, Shift Space',
    l10n.nextAndPreviousPage: 'Ctrl PgDn, Ctrl PgUp',
    l10n.firstAndLastPage: 'Home, End',
    l10n.goToPage: 'Ctrl G',
    l10n.previousView: 'Alt ←',
    l10n.search: 'Ctrl F',
    l10n.nextAndPreviousMatch: 'F3, Shift F3',
    l10n.addBookmark: 'Ctrl B',
    l10n.openContextMenu: 'Shift F10',
    l10n.switchBetweenPageToolbars: 'F6',
  },
  l10n.zoom: {
    l10n.zoomInAndOut: 'Ctrl +, Ctrl −',
    l10n.fitPage: 'Ctrl 0',
    l10n.actualSize: 'Ctrl 1',
    l10n.fitWidth: 'Ctrl 2',
  },
  l10n.editing: {
    l10n.undo: 'Ctrl Z',
    l10n.redo: 'Ctrl Y',
    l10n.copyTextOrAnnotation: 'Ctrl C',
    l10n.pasteAnnotation: 'Ctrl V',
    l10n.moveAnnotation: 'Arrows',
    l10n.moveFurther: 'Shift Arrows',
    l10n.deleteAnnotation: 'Delete',
  },
  l10n.editTextAndPictures: {
    l10n.selectSeveral: 'Shift Click',
    l10n.nextAndPreviousText: 'Tab, Shift Tab',
    l10n.editSelectedText: 'Enter',
    l10n.boldAndItalic: 'Ctrl B, Ctrl I',
    l10n.finishTyping: 'Esc',
    l10n.moveSelection: 'Arrows',
  },
  l10n.organizePages: {
    l10n.moveBetweenPages: 'Arrows, Home, End',
    l10n.selectAPage: 'Space',
    l10n.selectARange: 'Shift Arrows, Shift Click',
    l10n.selectAll: 'Ctrl A',
    l10n.rotateRightAndLeft: 'Ctrl R, Ctrl Shift R',
    l10n.done: 'Ctrl S',
    l10n.delete: 'Delete',
  },
  l10n.forms: {l10n.nextAndPreviousField: 'Tab, Shift Tab', l10n.checkChooseOrSign: 'Space', l10n.leaveAField: 'Esc'},
};

Future<void> showShortcuts(BuildContext context) => showSheet<void>(
  context,
  builder: (context) => SheetBody(
    title: l10n.keyboardShortcuts,
    children: [
      ScrollsByKey(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, MapEntry(key: group, value: keys)) in _shortcuts.entries.indexed) ...[
              Padding(
                padding: EdgeInsets.only(top: i == 0 ? 0 : Gap.l, bottom: Gap.xs),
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
                        Text(keyNames(keys), style: context.text.labelMedium!.copyWith(color: context.palette.quiet)),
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
