import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/l10n.dart';
import 'feedback.dart';

/// Hands [url] to the browser or another app, after asking: it is the only way out of an app that never goes online.
Future<void> openLink(BuildContext context, Uri url) async {
  // Only kinds of link a document has a good reason to hold. Never file: or intent:.
  if (!const {'http', 'https', 'mailto', 'tel'}.contains(url.scheme)) {
    say(context, l10n.thisTypeLinkNotSupported);
    return;
  }
  final (title, body, action) = switch (url.scheme) {
    'mailto' => (l10n.sendAnEmail, l10n.emailTo(Uri.decodeComponent(url.path)), l10n.openEmailApp),
    'tel' => (l10n.callThisNumber, Uri.decodeComponent(url.path), l10n.call),
    _ => (l10n.openSite(url.host), '$url', l10n.open),
  };
  final go = await confirm(context, title: title, body: body, action: action, danger: false);
  if (!go) return;
  if (!await launchUrl(url, mode: LaunchMode.externalApplication) && context.mounted) {
    say(context, l10n.noAppDeviceCanOpen);
  }
}
