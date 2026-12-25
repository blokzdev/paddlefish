import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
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
    title: l10n.tools,
    choices: [
      SheetChoice(
        () => Navigator.push(context, CropPage.route(viewer)),
        Icons.crop_rounded,
        l10n.crop,
        heading: l10n.changeThisDocument,
      ),
      SheetChoice(() => addPageNumbers(context, viewer), Icons.tag_rounded, l10n.pageNumbers),
      SheetChoice(() => addWatermark(context, viewer), Icons.branding_watermark_outlined, l10n.watermark),
      SheetChoice(
        () => makeSearchable(context, viewer),
        Icons.document_scanner_outlined,
        l10n.recognizeText,
        detail: l10n.makeScansSearchable,
      ),
      session.isLocked
          ? SheetChoice(() => _changeLock(context, viewer), Icons.lock_open_rounded, l10n.changeOrRemovePassword)
          : SheetChoice(() => _setPassword(context, viewer), Icons.lock_outline_rounded, l10n.setPassword),
      SheetChoice(
        () => removeHiddenDetails(context, viewer),
        Icons.cleaning_services_outlined,
        l10n.removeHiddenData,
        detail: l10n.authorDatesAttachments,
      ),
      SheetChoice(
        () => viewer.flatten(context),
        Icons.layers_outlined,
        l10n.flatten,
        detail: l10n.lockFormAnswersAnnotations,
      ),
      if (viewer.form.isFilled) SheetChoice(() => viewer.clearForm(context), Icons.restart_alt_rounded, l10n.clearForm),
      SheetChoice(
        () => makeSmaller(context, viewer),
        Icons.compress_rounded,
        l10n.compress,
        heading: l10n.createNewFile,
      ),
      if (session.pageCount > 1)
        SheetChoice(() => splitDocument(context, viewer), Icons.call_split_rounded, l10n.split),
      SheetChoice(() => exportPictures(context, viewer), Icons.image_outlined, l10n.saveAsPictures),
      SheetChoice(() => exportText(context, viewer), Icons.notes_rounded, l10n.saveAsText),
    ],
  );
  if (choice != null && context.mounted) await choice();
}

Future<void> _setPassword(BuildContext context, ViewerModel viewer) async {
  final password = await askNewPassword(context);
  if (password == null) return;
  await viewer.session.setPassword(password);
  if (context.mounted) say(context, l10n.passwordSetSaveApply);
}

Future<void> _changeLock(BuildContext context, ViewerModel viewer) async {
  final remove = await showChoices<bool>(
    context,
    title: l10n.password,
    choices: [
      SheetChoice(false, Icons.password_rounded, l10n.changePassword),
      SheetChoice(true, Icons.lock_open_rounded, l10n.removePassword, detail: l10n.anyoneCanThenOpenFile),
    ],
  );
  if (remove == null || !context.mounted) return;
  if (!remove) return _setPassword(context, viewer);
  await viewer.session.setPassword(null);
  if (context.mounted) say(context, l10n.passwordRemovedSaveApply);
}
