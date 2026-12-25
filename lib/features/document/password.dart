import 'package:material_ui/material_ui.dart';

import '../../ui/feedback.dart';

/// Asks for the password of a locked document called [name].
Future<String?> askPassword(BuildContext context, String name, {required bool wrong}) async => context.mounted
    ? askText(
        context,
        title: 'Password required',
        body: '"$name" is protected with a password.',
        error: wrong ? 'Incorrect password' : null,
        hint: 'Password',
        action: 'Open',
        secret: true,
      )
    : null;

/// Asks for a new password, twice, since a slip would lock the owner out for good.
Future<String?> askNewPassword(BuildContext context) => askText(
  context,
  title: 'Set password',
  body: 'Required to open this PDF. A forgotten password cannot be recovered.',
  hint: 'Password',
  again: 'Repeat password',
  action: 'Set password',
  secret: true,
);
