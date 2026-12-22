import 'package:material_ui/material_ui.dart';

import '../../ui/feedback.dart';

/// Asks for the password of a locked document called [name].
Future<String?> askPassword(BuildContext context, String name, {required bool wrong}) async => context.mounted
    ? askText(
        context,
        title: 'This PDF is locked',
        body: '"$name" needs a password to open.',
        error: wrong ? "That password didn't work" : null,
        hint: 'Password',
        action: 'Open',
        secret: true,
      )
    : null;

/// Asks for a new password, twice, since a slip would lock the owner out for good.
Future<String?> askNewPassword(BuildContext context) async {
  final first = await askText(
    context,
    title: 'Choose a password',
    body: "Anyone opening this PDF will need it. If it's forgotten, nobody can get the document back, not even us.",
    hint: 'Password',
    action: 'Next',
    secret: true,
  );
  String? error;
  while (first != null) {
    if (!context.mounted) return null;
    final again = await askText(
      context,
      title: 'Type it once more',
      error: error,
      hint: 'Password',
      action: 'Set password',
      secret: true,
    );
    if (again == null || again == first) return again;
    error = "That doesn't match";
  }
  return null;
}
