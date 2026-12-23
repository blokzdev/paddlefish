import 'package:material_ui/material_ui.dart';

import '../../ui/feedback.dart';
import '../../ui/sheet.dart';
import '../document/password.dart';
import '../pages/crop_page.dart';
import '../redact/redact_dock.dart';
import '../scan/scan_reader.dart';
import '../viewer/viewer_model.dart';
import 'exports.dart';
import 'print_sheet.dart';

/// Jobs for the document as a whole.
Future<void> showTools(BuildContext context, ViewerModel viewer, {Rect? from}) async {
  final session = viewer.session;
  await viewer.finishTyping();
  if (!context.mounted) return;
  final choice = await showChoices<Future<void> Function()>(
    context,
    from: from,
    title: 'Tools',
    choices: [
      SheetChoice(
        () => Navigator.push(context, CropPage.route(viewer)),
        Icons.crop_rounded,
        'Crop',
        detail: 'Trim the margins of one page or all',
        heading: 'Change this document',
      ),
      SheetChoice(() => addPageNumbers(context, viewer), Icons.tag_rounded, 'Page numbers'),
      SheetChoice(
        () => addWatermark(context, viewer),
        Icons.branding_watermark_outlined,
        'Watermark',
        detail: 'A word across every page, like "Draft"',
      ),
      SheetChoice(
        () => makeSearchable(context, viewer),
        Icons.document_scanner_outlined,
        'Make scans searchable',
        detail: 'So you can search and copy their words',
      ),
      session.isLocked
          ? SheetChoice(() => _changeLock(context, viewer), Icons.lock_open_rounded, 'Change or remove password')
          : SheetChoice(() => _setPassword(context, viewer), Icons.lock_outline_rounded, 'Protect with a password'),
      SheetChoice(
        () => removeHiddenDetails(context, viewer),
        Icons.cleaning_services_outlined,
        'Remove hidden details',
        detail: 'Author, dates, attached files and more',
      ),
      SheetChoice(
        () => viewer.flatten(context),
        Icons.layers_outlined,
        'Make final',
        detail: 'So nobody can change answers and marks',
      ),
      if (viewer.form.isFilled)
        SheetChoice(
          () => viewer.clearForm(context),
          Icons.restart_alt_rounded,
          'Clear form',
          detail: 'Empty every field and start over',
        ),
      SheetChoice(
        () => makeSmaller(context, viewer),
        Icons.compress_rounded,
        'Make a smaller copy',
        heading: 'Make a new file',
      ),
      if (session.pageCount > 1)
        SheetChoice(() => splitDocument(context, viewer), Icons.call_split_rounded, 'Split into several PDFs'),
      SheetChoice(() => exportPictures(context, viewer), Icons.image_outlined, 'Save as pictures'),
      SheetChoice(() => exportText(context, viewer), Icons.notes_rounded, 'Save as text'),
    ],
  );
  if (choice != null && context.mounted) await choice();
}

Future<void> _setPassword(BuildContext context, ViewerModel viewer) async {
  final password = await askNewPassword(context);
  if (password == null) return;
  await viewer.session.setPassword(password);
  if (context.mounted) say(context, 'Password set. Save to lock the file.');
}

Future<void> _changeLock(BuildContext context, ViewerModel viewer) async {
  final remove = await showChoices<bool>(
    context,
    title: 'Password',
    choices: const [
      SheetChoice(false, Icons.password_rounded, 'Change password'),
      SheetChoice(
        true,
        Icons.lock_open_rounded,
        'Remove password',
        detail: 'Anyone with the file will be able to open it',
      ),
    ],
  );
  if (remove == null || !context.mounted) return;
  if (!remove) return _setPassword(context, viewer);
  await viewer.session.setPassword(null);
  if (context.mounted) say(context, 'Password removed. Save to unlock the file.');
}
