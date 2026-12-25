import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../ui/feedback.dart';

/// Asks for the password of a locked document called [name].
Future<String?> askPassword(BuildContext context, String name, {required bool wrong}) async => context.mounted
    ? askText(
        context,
        title: l10n.passwordRequired,
        body: l10n.protectedWith(name),
        error: wrong ? l10n.incorrectPassword : null,
        hint: l10n.password,
        action: l10n.open,
        secret: true,
      )
    : null;

/// Asks for a new password, twice, since a slip would lock the owner out for good.
Future<String?> askNewPassword(BuildContext context) => askText(
  context,
  title: l10n.setPassword,
  body: l10n.newPasswordNote,
  hint: l10n.password,
  again: l10n.repeatPassword,
  action: l10n.setPassword,
  secret: true,
);
