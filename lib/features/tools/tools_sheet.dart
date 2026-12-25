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
        heading: 'Change this document',
      ),
      SheetChoice(() => addPageNumbers(context, viewer), Icons.tag_rounded, 'Page numbers'),
      SheetChoice(() => addWatermark(context, viewer), Icons.branding_watermark_outlined, 'Watermark'),
      SheetChoice(
        () => makeSearchable(context, viewer),
        Icons.document_scanner_outlined,
        'Recognize text',
        detail: 'Make scans searchable',
      ),
      session.isLocked
          ? SheetChoice(() => _changeLock(context, viewer), Icons.lock_open_rounded, 'Change or remove password')
          : SheetChoice(() => _setPassword(context, viewer), Icons.lock_outline_rounded, 'Set password'),
      SheetChoice(
        () => removeHiddenDetails(context, viewer),
        Icons.cleaning_services_outlined,
        'Remove hidden data',
        detail: 'Author, dates, attachments',
      ),
      SheetChoice(
        () => viewer.flatten(context),
        Icons.layers_outlined,
        'Flatten',
        detail: 'Lock form answers and annotations',
      ),
      if (viewer.form.isFilled) SheetChoice(() => viewer.clearForm(context), Icons.restart_alt_rounded, 'Clear form'),
      SheetChoice(() => makeSmaller(context, viewer), Icons.compress_rounded, 'Compress', heading: 'Create new file'),
      if (session.pageCount > 1) SheetChoice(() => splitDocument(context, viewer), Icons.call_split_rounded, 'Split'),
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
  if (context.mounted) say(context, 'Password set. Save to apply it.');
}

Future<void> _changeLock(BuildContext context, ViewerModel viewer) async {
  final remove = await showChoices<bool>(
    context,
    title: 'Password',
    choices: const [
      SheetChoice(false, Icons.password_rounded, 'Change password'),
      SheetChoice(true, Icons.lock_open_rounded, 'Remove password', detail: 'Anyone can then open the file'),
    ],
  );
  if (remove == null || !context.mounted) return;
  if (!remove) return _setPassword(context, viewer);
  await viewer.session.setPassword(null);
  if (context.mounted) say(context, 'Password removed. Save to apply it.');
}
