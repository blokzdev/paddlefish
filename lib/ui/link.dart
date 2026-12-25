import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'feedback.dart';

/// Hands [url] to the browser or another app, after asking: it is the only way out of an app that never goes online.
Future<void> openLink(BuildContext context, Uri url) async {
  // Only kinds of link a document has a good reason to hold. Never file: or intent:.
  if (!const {'http', 'https', 'mailto', 'tel'}.contains(url.scheme)) {
    say(context, 'This type of link is not supported.');
    return;
  }
  final (title, body, action) = switch (url.scheme) {
    'mailto' => ('Send an email?', 'To ${Uri.decodeComponent(url.path)}', 'Open email app'),
    'tel' => ('Call this number?', Uri.decodeComponent(url.path), 'Call'),
    _ => ('Open ${url.host}?', '$url', 'Open'),
  };
  final go = await confirm(context, title: title, body: body, action: action, danger: false);
  if (!go) return;
  if (!await launchUrl(url, mode: LaunchMode.externalApplication) && context.mounted) {
    say(context, 'No app on this device can open this link.');
  }
}
